# kubernetes-llm-inference-gateway

[![E2E](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/workflows/e2e.yml/badge.svg?branch=main)](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/workflows/e2e.yml)
[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/heyvaldemar/kubernetes-llm-inference-gateway/badge)](https://scorecard.dev/viewer/?uri=github.com/heyvaldemar/kubernetes-llm-inference-gateway)
[![OpenSSF Best Practices](https://www.bestpractices.dev/projects/16091/badge)](https://www.bestpractices.dev/projects/16091)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![e2e, last 30 days](https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2Fheyvaldemar%2Fkubernetes-llm-inference-gateway%2Fstatus%2Fbadge-days.json)](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/blob/status/status.json)
[![checks](https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2Fheyvaldemar%2Fkubernetes-llm-inference-gateway%2Fstatus%2Fbadge-checks.json)](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/blob/status/status.json)
[![router TTFT after the first turn](https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2Fheyvaldemar%2Fkubernetes-llm-inference-gateway%2Fstatus%2Fbadge-router-ttft-after-the-first-turn.json)](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/blob/status/status.json)
[![prefix cache hits](https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2Fheyvaldemar%2Fkubernetes-llm-inference-gateway%2Fstatus%2Fbadge-prefix-cache-hits.json)](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/blob/status/status.json)

The second row of badges is not typed by hand: it is the e2e workflow's last 30 days on main, rewritten after every run by [`.github/workflows/status.yml`](.github/workflows/status.yml) into the [`status`](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/tree/status) branch.

LLM requests are not ordinary HTTP requests. A chat or an agent resends its whole conversation on every turn, so most of each prompt is a prefix some model server has already processed and may still hold in its KV cache. A load balancer that spreads requests evenly sends most turns to a replica that has not seen the conversation, and that replica processes the whole prefix again.

This repository measures what routing by cache is worth on Kubernetes, with the llm-d router (llm-d 1.0) and the Gateway API Inference Extension, against a plain round-robin Service in front of the same model servers, under the same load, on every push to main, every pull request to main, and every day.

## What it measured

The same 32 conversations of 6 turns, 16 at a time, each with a system prompt of its own, through each route to the same four model servers. Local run on kind, 2026-10-30, three rounds; the CI run on a fresh runner re-measures every day.

| | Round-robin Service | llm-d router |
|---|---|---|
| Time to first token, median | 675–677 ms | 94–96 ms |
| After the first turn, median | 267–275 ms | 92–94 ms |
| After the first turn, 90th percentile | 889–917 ms | 105–107 ms |
| Prompt tokens found in a replica's prefix cache | 40–43% | 79% |
| Time for the whole load | 8.3–9.0 s | 4.2–4.3 s |

The first turn of a conversation has nothing cached anywhere, so it costs the same on both routes; every later turn is where the routes differ. The router sends each conversation back to the replica that holds its prefix, so 79% of prompt tokens are found in cache, close to the most this load allows (about 82%, since the first turn of each conversation has nothing to find), against 40–43% when the replica is picked at random.

**Most of the gain came from going back, not from reading the prompt.** With llm-d's prefix-cache affinity filter removed and only its token-load scorer left, the router still found 74–76% of prompt tokens in cache, at 0.35–0.41 of round-robin's time to first token. The turns of a conversation arrive one at a time, and the replica that has just answered one is, at that moment, the least loaded, so load-based picking sends the next turn back to it. Picking a replica at random takes the router back to round-robin's numbers (41–42% of tokens in cache, 1.12–1.27 of its time). The affinity filter is what keeps a conversation on its replica when that replica is not the least loaded; under this load it adds 3 to 5 points of cache hits (79% against 74–76%).

**What these numbers are about.** The model servers are simulated (below), so the numbers measure the routing, not a model. The simulator charges 1 ms of prefill per uncached token and 10 ms per output token; a GPU with faster prefill gains less time from each cache hit, a longer shared prefix gains more. The ratio is what transfers; the GPU run below gives the milliseconds and the dollars, and a GPU's ratio is smaller than the simulator's.

## How it works

```mermaid
flowchart LR
  L["load generator Job<br/>32 conversations x 6 turns"] -->|"route A"| S["Service<br/>model-server-roundrobin"]
  L -->|"route B"| E["Envoy :8081"]
  E <-->|"ext_proc: which replica?"| P["Endpoint Picker<br/>prefix affinity, then token load"]
  P -.->|"watches"| IP["InferencePool router"]
  S --> M1["sim 1"] & M2["sim 2"] & M3["sim 3"] & M4["sim 4"]
  E --> M1 & M2 & M3 & M4
  IP -.->|"selects app=model-server"| M1
```

- **Model servers**: four replicas of [`llm-d-inference-sim`](https://github.com/llm-d/llm-d-inference-sim) v1.0.0. It speaks vLLM's OpenAI API and metrics, keeps a prefix KV cache per replica, and charges prefill time only for the prompt tokens that cache does not hold, so a request on the right replica answers sooner for the same reason it would on a GPU. Its latency parameters are fixed, with no jitter: 20 ms of prefill overhead, 1 ms for each prompt token its cache does not hold, 10 ms for each output token. Its answers are random (`--mode=random`, and no `--seed`, so it seeds itself from the clock): each answer's text is drawn from the simulator's own sentences and its length from 1 to 24 tokens, the load's `max_tokens`. The system prompts and user turns are seeded and the same on both routes; the answers each conversation carries into its later turns are not, so from the second turn on the prompts differ by those answers' lengths, from route to route and from run to run.
- **Round-robin**: a Kubernetes Service in front of the same four; kube-proxy picks a replica at random for each connection.
- **The llm-d router**: [`llm-d-router-standalone`](https://github.com/llm-d/llm-d-router) v1.0.0, an Envoy proxy that asks the Endpoint Picker over ext_proc which replica of the `InferencePool` gets each request. Its plugins are llm-d's optimized-baseline: prefix-cache affinity, then the replica with the least prefill work queued. Requests for CPU and memory are cut from the chart's production defaults to fit a kind node; the scheduling is unchanged.
- **The load**: [`loadgen/loadgen.py`](loadgen/loadgen.py), standard-library Python, run as a Job inside the cluster. Each conversation resends its full history on every turn, every request streams, and the time to the first content token is measured where a user waits for it. A stream that ends without its `[DONE]` counts as a failure.
- **The cache hits** are the model servers' own counters, `vllm:prefix_cache_hits_total` over `vllm:prefix_cache_queries_total`, read before and after each run.

The reasoning is in decision records: why the simulator before the GPU ([ADR 1](docs/decisions/0001-measure-routing-on-simulated-model-servers.md)), why a plain Service is the baseline ([ADR 2](docs/decisions/0002-the-baseline-is-a-plain-service.md)), why the load resends its history and is measured at the first token ([ADR 3](docs/decisions/0003-a-load-that-resends-its-history.md)), why failure modes are recorded and not gated ([ADR 4](docs/decisions/0004-failure-modes-are-recorded-not-gated.md)), and how the same comparison runs on one L4 ([ADR 5](docs/decisions/0005-one-l4-shared-by-four-vllm-replicas.md)).

## How it is proven

`tests/e2e.sh` runs the load four times, round-robin and router alternating, each with conversations no cache has seen, and requires:

- every image a pod runs, in every namespace, named in `images.lock`: this repository's with their digests, and kind's own (the control plane, CoreDNS, kube-proxy, kindnet, the storage provisioner) as its pods name them, inside the node image that `cluster/kind.yaml` pins by digest;
- every request answered, on both routes;
- through the router, a median time to first token after the first turn of at most 0.6 of round-robin's, in every round;
- through the router, a cache hit rate at least 20 points above round-robin's, in every round.

Each check is shown the break it exists for (`tests/plants.tsv`, run in CI): the router picking a replica at random, model servers with no prefix cache, an `InferencePool` that selects no model server, a "baseline" that is the router itself, a threshold no honest run can meet, the chart's own Envoy, a tag with no digest, a pod in `kube-system` running an image `images.lock` does not name, and a `cluster/kind.yaml` whose node is not the one `images.lock` pins. Each must fail the test.

## When a replica fails

A router that picks the least loaded replica also decides where traffic goes when one of them breaks, and the way it breaks decides which way that goes. A replica that cannot be reached holds on to every request it is given, so it looks busy. A replica that answers every request with an instant error holds none, so it looks idle.

`tests/failure-modes.sh` fails one replica of four in three ways and sends the same open-loop probe through both routes: new single-turn requests on a fixed schedule, as from independent users, whatever happened to the ones before ([ADR 4](docs/decisions/0004-failure-modes-are-recorded-not-gated.md)). On a fresh GitHub runner, [run 47601886733](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/47601886733), 2026-12-06, started by hand on commit 6e0b3d7; it runs again every week.

| One replica of four | Requests a second | llm-d router v1.0.0 | llm-d v1.1.0's EPP, `endpoint-health-filter` first | Round-robin Service |
|---|---|---|---|---|
| Sick: an instant error for every completion, `/health` fine | 10 | 17 of 80 failed (21%) | 5 of 80 (6%) | 30 of 80 (38%) |
| | 50 | 185 of 400 (46%) | 5 of 400 (1%) | 109 of 400 (27%) |
| | 150 | 903 of 1200 (75%) | 0 of 1200 | 331 of 1200 (28%) |
| Unreachable for 6 s, still Ready | 50 | 1 of 303 stalled or failed | 1 of 303 | 74 of 303, up to 3.2 s |
| Crashed (SIGKILL), restarted by the kubelet in about a second | 50 | 6 of 400 failed | 5 of 400 | 9 of 400 |

Each router column is its own job in that run, on its own cluster; round-robin's numbers are from the v1.0.0 job, and the other job's were 22 of 80, 103 of 400 and 293 of 1200. A crash costs a handful of requests on either route and the count moves from run to run.

**Fast errors look like spare capacity.** At 10 requests a second the router loses no more than round-robin, 17 of 80 against 30 of 80. At 50 it loses 46%, and at 150 three quarters, 75%. The healthy replicas are busy, the sick one answers in a millisecond and never is, and token-load scoring ranks it least loaded for nearly every new request. Round-robin stays near a quarter at 50 and 150, because it ignores load in both directions; at 10, 80 requests are too few to hold it there.

**The fix is in a release since v1.1.0.** llm-d's `endpoint-health-filter` (asked for in [llm-d/llm-d-router#3326](https://github.com/llm-d/llm-d-router/issues/3326), merged in [#3328](https://github.com/llm-d/llm-d-router/pull/3328) on 2026-10-23, a week after v1.0.0, and released in [v1.1.0](https://github.com/llm-d/llm-d-router/releases/tag/v1.1.0) on 2026-12-04) watches the status of every response: after 5 consecutive 502 or 503 responses it ejects the replica for 30 s, longer each time, up to 5 m. On v1.1.0's EPP, first in the profile ([`deploy/router-health-filter.yaml`](deploy/router-health-filter.yaml)), the sick replica cost the router 5 failed requests before each ejection, whatever the rate, as it did on llm-d's main build in [run 41012248244](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/41012248244) on 2026-10-30. The probe at 10 requests a second ran first and paid for the first ejection, the one at 50 for the second, and at 150 the replica was still out. It is still Alpha in v1.1.0, so the EPP refuses it without `allow-experimental-plugins`, and the optimized-baseline plugins this repository runs (`deploy/router-values.yaml`, from v1.0.0) do not list it: a router installed from v1.0.0 with these plugins has the first column's numbers. v1.1.0 without the filter is not measured here.

The unreachable replica is the opposite case. Through the router, 1 of the 303 requests sent while its packets were dropped stalled; that request is in-flight work on the replica, so the ones after it went elsewhere. Round-robin went on handing it its share of new requests, 74 of 303, each stalled until the packets flowed again.

Without the filter, what ends the sick case is the readiness probe. Both the `InferencePool` and the Service follow the pods' readiness, which turns false after `failureThreshold` failed probes, `periodSeconds` apart, and in the v1.0.0 runs nothing else took the sick replica out. A probe that proves only that the HTTP server answers keeps a replica that fails every completion in the pool, and under load-aware routing the price of that grows with the load.

## On a GPU

[`gpu.yml`](.github/workflows/gpu.yml) runs the same comparison on Amazon EKS: the same router and values, the same round-robin Service, the same load and the same checks in `tests/e2e.sh`, in front of four vLLM v0.32.0 replicas of Qwen2.5-1.5B-Instruct that share one GPU by the device plugin's time-slicing ([`deploy/gpu/`](deploy/gpu/)), and then what a million output tokens cost on each route at the on-demand price. The GPU is one NVIDIA L4 (g6.xlarge), or, when no zone has an L4, one NVIDIA A10G (g5.xlarge), named beside every number; the two cards' numbers are never compared in one row. The model's weights are pinned to a commit of their repository and every file to its sha256, checked in each pod before vLLM starts ([ADR 5](docs/decisions/0005-one-l4-shared-by-four-vllm-replicas.md)). On EKS the image check reads the default namespace only, where the router, the model servers and the load Jobs run: EKS's own pods in `kube-system`, and the device plugin this repository deploys there, are not compared with `images.lock`.

By hand, on 2026-10-30, [run 41089439304](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/41089439304), on **NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone**: the first round found neither card in any of us-east-1's five zones, and the second found no L4 again and a g5.xlarge in us-east-1f. The four replicas held 17,495 of the A10G's 23,028 MiB. Two rounds, each route once per round, the same load as on kind:

| NVIDIA A10G (g5.xlarge), fallback | Round-robin Service | llm-d router |
|---|---|---|
| Time to first token, median | 308–333 ms | 135–144 ms |
| After the first turn, median | 254–325 ms | 126–136 ms |
| After the first turn, 90th percentile | 645–771 ms | 152–159 ms |
| Prompt tokens found in a replica's prefix cache | 42–44% | 81% |
| Time for the whole load | 20.1 s | 13.5–13.9 s |
| Output tokens a second, both runs | 228 | 333 |
| A million output tokens, the g5.xlarge alone ($1.006 an hour) | $1.23 | $0.84 |
| The same, with the CPU node and the control plane ($1.2068 an hour) | $1.47 | $1.01 |

The router's median after the first turn was 0.50 and 0.42 of round-robin's, against about a third on kind (the first table); its hit rate was 37 and 39 points higher, about what kind shows. On the GPU a cache hit saves only the prefill, which the simulator charges by the token; every step also reads the model's weights, and the four replicas take turns on one GPU, so each waits for the others' kernels whatever was cached. The cost is the price at this load, 16 conversations at a time with answers of up to 24 tokens, on a GPU four servers share: the router answered the same work in two thirds of the time, so each token cost two thirds as much. It is not what the card costs at its capacity.

The run cost about $0.80 at on-demand prices, $0.69 of it the A10G's reservation for 0.69 h, and its residue check found nothing of it and nothing of any earlier run.

**On an L4 the saving is smaller.** The first scheduled run, [41298441298](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/41298441298) on 2026-11-01, got an NVIDIA L4 (g6.xlarge): the router's median after the first turn was 206 and 211 ms against round-robin's 340 and 314 (0.61 and 0.67), its 90th percentile 227 and 232 ms against 618 and 566, with 81% of prompt tokens in cache against 44% and 41%, and a million output tokens cost $1.02 against $1.27 on the g6.xlarge alone. That run failed: it was held to kind's time check, the median at 0.6 of round-robin's, which was set for the simulator. On a GPU four replicas share, the router's median is the card's step, 205 to 213 ms on the L4 that day whatever was cached; a miss shows in the tail. The GPU run's time check is now the 90th percentile at 0.6: working routers measured 0.21 to 0.45 there, and a router planted to pick at random measured 0.99 and failed both checks ([run 41319020421](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/41319020421)). By hand the same day the L4 passed it ([run 41322927420](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/41322927420): 90th percentile 0.40 and 0.45, median 0.73 and 0.70, 81% of prompt tokens in cache against 43% and 45%, $1.03 against $1.25 a million output tokens). `tests/gpu-judge.sh` replays these runs against `gpu.yml`'s thresholds on every push to main, every pull request to main, and every day ([ADR 5](docs/decisions/0005-one-l4-shared-by-four-vllm-replicas.md), 2026-11-01). The rule's first live run, [41328394855](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/41328394855), found no L4 and passed on the A10G at 0.26 and 0.19. The schedule (Sunday, behind `AWS_VALIDATION_ENABLED`) tries the L4 first every time.

**The first scheduled pass.** On 2026-11-08 the scheduled run [42472122098](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/42472122098) got an **NVIDIA L4 (g6.xlarge)** in us-east-1b, in the first round, and passed: the router's 90th percentile after the first turn was 220 and 231 ms against round-robin's 565 and 615 (0.39 and 0.38), its median 194 and 212 ms against 276 and 344 (0.71 and 0.62, which kind's median check would have failed again), with 81% of prompt tokens in cache against 45% and 39%, and a million output tokens cost $1.03 against $1.29 on the g6.xlarge alone ($1.28 against $1.61 with the CPU node and the control plane). The run cost about $0.67, and its residue check found nothing of it and nothing of any earlier run.

**The second scheduled pass, and a weekly result.** On 2026-11-15 the scheduled run [43708005487](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/43708005487) found no L4 in any of the five zones and got an **NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone**, in us-east-1d, in the first round, and passed: the router's 90th percentile after the first turn was 155 and 155 ms against round-robin's 558 and 688 (0.28 and 0.23), its median 142 and 138 ms against 252 and 263 (0.56 and 0.53), with 81% of prompt tokens in cache against 47% and 44%, and a million output tokens cost $0.83 against $1.21 on the g5.xlarge alone ($0.99 against $1.45 with the CPU node and the control plane). The run cost about $0.77, and its residue check found nothing of it and nothing of any earlier run. With 42472122098 on the L4 a week before, two scheduled runs in a row have passed, so the GPU run is weekly, on whichever of the two cards a Sunday finds; each run is named with its card, and the cards' numbers stay in separate rows. A scheduled run that fails or finds no GPU will be written here as that, and "weekly" will wait again for two passes in a row ([ADR 5](docs/decisions/0005-one-l4-shared-by-four-vllm-replicas.md), 2026-11-15).

**The third scheduled pass, the first with each request kept.** On 2026-11-22 the scheduled run [45018569314](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/45018569314) again found no L4 in any of the five zones and got an **NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone**, in us-east-1f, in the first round, and passed: the router's 90th percentile after the first turn was 164 and 154 ms against round-robin's 537 and 649 (0.31 and 0.24), its median 140 and 135 ms against 297 and 288 (0.47 and 0.47), with 81% of prompt tokens in cache against 44% and 46%, and a million output tokens cost $0.83 against $1.21 on the g5.xlarge alone ($0.99 against $1.45 with the CPU node and the control plane). The run cost about $0.79, and its residue check found nothing of it and nothing of any earlier run. It is the first GPU run that kept each request: its `results-gpu` artifact holds 192 lines a load, one per request, and each pod's counters before and after, and the percentiles, hit rates and output tokens computed from them equal the summaries'. Three scheduled runs in a row have passed, so the GPU run stays weekly; the two behind the claim are now 43708005487 and 45018569314, both on the A10G ([ADR 5](docs/decisions/0005-one-l4-shared-by-four-vllm-replicas.md), 2026-11-22).

**The fifth scheduled run found no GPU, and "weekly" waits again.** On 2026-11-29 the scheduled run [46261171862](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/46261171862) asked for a g6.xlarge and then a g5.xlarge in each of the five zones, round after round for its 10 minutes, and EC2 filled neither anywhere. It made nothing, cost nothing, and its residue check found nothing of it and nothing of any earlier run. So the GPU run is not called weekly from that date until two scheduled runs in a row pass again ([ADR 5](docs/decisions/0005-one-l4-shared-by-four-vllm-replicas.md), 2026-11-29). The three passes before it stand as they were measured, each with its card.

**The sixth scheduled run found no GPU either.** On 2026-12-06 the scheduled run [47648195246](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/47648195246) went round the five zones four times in its 10 minutes, asking for a g6.xlarge and then a g5.xlarge in each, and EC2 filled neither anywhere. It made nothing, cost nothing, skipped the token prices it had nothing for, and its residue check found nothing of it and nothing of any earlier run. The count starts again: "weekly" returns after two scheduled runs in a row pass, the earliest of them on 2026-12-13 ([ADR 5](docs/decisions/0005-one-l4-shared-by-four-vllm-replicas.md), 2026-12-06).

**The seventh scheduled run passed, the first of a new count.** On 2026-12-13 the scheduled run [49144412100](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/49144412100) found no L4 in any of the five zones and got an **NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone**, in us-east-1a, in the first round, and passed: the router's 90th percentile after the first turn was 151 and 160 ms against round-robin's 606 and 715 (0.25 and 0.22), its median 140 and 134 ms against 297 and 302 (0.47 and 0.44), with 81% of prompt tokens in cache against 42% and 44%, and a million output tokens cost $0.83 against $1.23 on the g5.xlarge alone ($0.99 against $1.48 with the CPU node and the control plane). The run cost about $0.78, and its residue check found nothing of it and nothing of any earlier run. It is one pass after two Sundays without a GPU, so the GPU run is not called weekly yet: that returns if the scheduled run of 2026-12-20 passes too ([ADR 5](docs/decisions/0005-one-l4-shared-by-four-vllm-replicas.md), 2026-12-13).

**vLLM v0.34.0, once, by hand.** v0.34.0 sizes the KV cache from the memory free after warmup and moves the default block size from 16 to 64, so on 2026-12-13 the run [49160635509](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/49160635509) served the model on it in place of the pin, the weights still fetched by v0.32.0. It got an **NVIDIA L4 (g6.xlarge)** in us-east-1d and passed: the router's 90th percentile after the first turn was 244 and 240 ms against round-robin's 617 and 606 (0.40 and 0.40), with 79% of prompt tokens in cache against 42% and 45%, and a million output tokens cost $1.04 against $1.27 on the g6.xlarge alone. Each replica's KV cache held 28,672 tokens, 448 blocks of 64. On the same card with the pin, in the three working runs from 2026-11-01 to 2026-11-08, the router's 90th percentile was 220 to 232 ms and its hits 81% in every round, and on 2026-11-08 a million output tokens cost $1.02 against $1.29. One run, five weeks later and on another driver, so the pin stays at v0.32.0 ([ADR 5](docs/decisions/0005-one-l4-shared-by-four-vllm-replicas.md), 2026-12-13).

**The eighth scheduled run passed, and the GPU run is weekly again.** On 2026-12-20 the scheduled run [50608308983](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/50608308983) found no L4 in any of the five zones and got an **NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone**, in us-east-1f, in the first round, and passed: the router's 90th percentile after the first turn was 156 and 150 ms against round-robin's 703 and 671 (0.22 and 0.22), its median 142 and 130 ms against 327 and 309 (0.44 and 0.42), with 81% of prompt tokens in cache against 41% in both rounds, and a million output tokens cost $0.82 against $1.26 on the g5.xlarge alone ($0.99 against $1.51 with the CPU node and the control plane). Each replica's KV cache held 30,176 tokens, 1,886 blocks of 16, the first time a run on the pin recorded it. The run cost about $0.86, and its residue check found nothing of it and nothing of any earlier run. With 49144412100 a week before, two scheduled runs in a row have passed, both on the A10G, so the GPU run is weekly again; the two behind the claim are 49144412100 and 50608308983 ([ADR 5](docs/decisions/0005-one-l4-shared-by-four-vllm-replicas.md), 2026-12-20).

**The ninth scheduled run passed, on an L4, and the GPU run stays weekly.** On 2026-12-27 the scheduled run [52095372213](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/52095372213) got an **NVIDIA L4 (g6.xlarge)** in us-east-1c, in the first round, after none in us-east-1a and 1b, the first L4 a scheduled run has found since 2026-11-08, and passed: the router's 90th percentile after the first turn was 229 and 232 ms against round-robin's 433 and 543 (0.53 and 0.43), its median 211 and 210 ms against 237 and 257 (0.89 and 0.82), with 81% of prompt tokens in cache against 42% and 43%, and a million output tokens cost $1.02 against $1.25 on the g6.xlarge alone ($1.27 against $1.57 with the CPU node and the control plane). The router's tail sat where the pin's working runs on the L4 put it in November, 220 to 232 ms; round-robin's, 433 ms in the first round, was the lowest an L4 has given, so 0.53 is the highest ratio a working router has measured, 0.07 under the 0.6 the run is held to. Each replica's KV cache held 28,688 tokens, 1,793 blocks of 16, the pin's first record on the L4, 16 more than vLLM v0.34.0 held on the same card. The run cost about $0.69, and its residue check found nothing of it and nothing of any earlier run. Three scheduled runs in a row have passed, so the GPU run stays weekly; the two behind the claim are now 50608308983, on an NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone, and 52095372213, on an NVIDIA L4 (g6.xlarge) ([ADR 5](docs/decisions/0005-one-l4-shared-by-four-vllm-replicas.md), 2026-12-27).

## Quickstart

```bash
./scripts/up.sh       # kind, the InferencePool CRD, four model servers, the router
./tests/e2e.sh        # the comparison; RESULTS=<dir> keeps each run's JSON and its requests
./tests/failure-modes.sh   # one replica fails three ways, both routes
./scripts/run-load.sh router http://router-epp:80 any-seed --sessions 64 --turns 8
kind delete cluster --name ilg    # teardown
```

Needs Docker, kind, helm, kubectl and python3. Every image this repository deploys is pinned by digest in [`images.lock`](images.lock), and kind's node image by digest in [`cluster/kind.yaml`](cluster/kind.yaml). On kind the test fails if a pod in any namespace runs an image `images.lock` does not name, the ones a chart brings by default included.

## What it costs

Nothing beyond a machine with Docker: the cluster is kind, the model servers are simulated, and nothing reaches a cloud account. One test run, cluster included, takes about three minutes on a GitHub runner; the eight planted breaks take about fifteen more (run 41579374652).

The GPU run is billed to an AWS validation account, at on-demand prices: about $1.03 an hour for the control plane, the g6.xlarge, a CPU node, their addresses and disks ($1.23 with the A10G fallback), and at most $1.43 a run if every job ran to its timeout on the dearer card, which the preflight checks against a $1.50 cap. The twelve runs that served the model cost about $0.67 to $0.86 each. A run that finds no GPU costs nothing; the ones on 2026-10-30 before the first pass cost $0.00 to about $0.12 each.

## What it does not do

- **Twelve GPU runs, seven of them scheduled, the last three passed in a row.** Twelve runs have served the model, from 2026-10-30 to 2026-12-27. On the L4: the scheduled runs 41298441298 (2026-11-01), which failed the median check it was then held to, and 42472122098 (2026-11-08) and 52095372213 (2026-12-27), which passed; by hand, 41322927420 passed, 41319020421, planted to pick at random, failed as it must, and 49160635509 (2026-12-13), on vLLM v0.34.0 in place of the pin, passed. On the A10G, when no zone had an L4: the scheduled runs 43708005487 (2026-11-15), 45018569314 (2026-11-22), 49144412100 (2026-12-13) and 50608308983 (2026-12-20) passed, and by hand 41089439304 and 41328394855 passed. Runs that found no GPU made nothing and are not counted. Weekly means the last two scheduled runs passed, on whichever card each found. Three passed in a row from 2026-11-08 to 2026-11-22; the next two, 46261171862 on 2026-11-29 and 47648195246 on 2026-12-06, found no GPU in any zone, and 49144412100 on 2026-12-13, 50608308983 on 2026-12-20 and 52095372213 on 2026-12-27 passed, so the run is weekly again; a scheduled run that fails or finds no GPU will be written here and start the count again. The numbers are four replicas sharing one GPU under this load, not the card's capacity.
- **Failure handling is measured, not fixed.** The table above is one failing replica of four, on one node. The comparison runs the v1.0.0 router without the health filter; the filter runs only in the failure scenarios, on v1.1.0's EPP.
- **One router configuration.** llm-d's other paths (precise prefix-cache routing over KV events, prefill/decode disaggregation, predicted-latency routing) are not exercised.
- **Not production.** It is a reference: it runs on kind, on a laptop or a CI runner, at no cloud cost, and its GPU run's cluster lives for one run in a validation account and is destroyed by it.

## Questions, bugs and changes

Open an [issue](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/issues). Security reports go privately, as [SECURITY.md](SECURITY.md) describes.

## License

[MIT](LICENSE).
