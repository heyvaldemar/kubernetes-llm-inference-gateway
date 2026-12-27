# 5. The same comparison on one L4, shared by four vLLM replicas

Accepted, 2026-10-30.

## Context

ADR 1 put the routing comparison on simulated model servers first and promised a weekly run on a real GPU second: what the simulator shows as a ratio, the GPU shows in seconds and dollars. The simulator charges prefill by a formula. A GPU charges it in compute, shared with every other request in flight, and its time to first token also holds the work a cache hit does not save: each step reads the model's weights whatever was cached.

Routing needs more than one model server, and the comparison the kind run makes uses four: with two, round-robin would find a conversation's replica half the time, and the test would ask less of the router. The validation account's quota for G and VT instances is 8 vCPUs in us-east-1, and the flagship's weekly GPU run takes 4 of them while it runs, on Thursdays. The budget is the tighter limit: about $1.50 a run, and about $20 a month together with the flagship's AKS leg. One g6.xlarge, one NVIDIA L4 and four vCPUs at $0.80 an hour on demand, fits it; two would cost $1.61 an hour before the control plane and the CPU node, for a run that lasts most of an hour.

## Decision

- **The same comparison.** `tests/e2e.sh` with its thresholds, the load from `loadgen/loadgen.py` through `scripts/run-load.sh`, the router from `deploy/router-values.yaml` through `scripts/up.sh`, and the round-robin Service: the files the kind run uses, unchanged except that the load names the model the servers serve. Only the model servers differ (`deploy/gpu/model-server.yaml`).
- **Four vLLM replicas on one L4, by time-slicing.** NVIDIA's device plugin v0.20.1 offers the L4 as four `nvidia.com/gpu` (`deploy/gpu/device-plugin.yaml`), and each replica asks for one. Time-slicing shares the GPU's time, not its memory, so each vLLM is told to take a fifth of it (`--gpu-memory-utilization=0.2`), and the four start one at a time, a StatefulSet with ordered start-up, because vLLM sizes its KV cache from the memory it finds free when it starts. The L4 has no MIG. MPS would run the four replicas' kernels at once, and needs a control daemon beside the device plugin; four L4s would need four times the quota and the price.
- **A small open model, pinned file by file.** Qwen2.5-1.5B-Instruct, Apache-2.0, at commit `989aa7980e4cf806f80c7fef2b1adb7bc71aa306` of its Hugging Face repository, every file the server reads checked against its sha256 in each pod before vLLM starts. Dense attention, and a chat template that renders earlier turns as they were sent, so a conversation's history is a prefix of its next turn, as the load assumes. Models with linear-attention layers, and templates that rewrite earlier turns (the thinking models'), change what a prefix cache can hold, and are not what this measures.
- **vLLM v0.32.0, by digest.** Its linux/amd64 build with zstd layers, 7.3 GB against 9.2 GB for the gzip one, which the GPU node pulls while it bills. It runs CUDA 13.0, which needs driver 580 or later; EKS's AL2023 NVIDIA image carries 580.178.04 (v20261026). The server runs as a user with no privileges and a read-only root filesystem.
- **On EKS, the GPU node for the model servers alone.** The g6.xlarge is tainted so only the four replicas land on it; the router, its Endpoint Picker, the load generator and CoreDNS run on one m7i.large, so the router's path does not compete with vLLM for the GPU node's four vCPUs. Two public subnets and no NAT gateway: the nodes pull about 10 GB a run, which a NAT gateway bills by the gigabyte, and nothing reaches the nodes from outside. The cluster's API answers the runner's address alone (`eks/`, its plan checked against a mocked provider on every push, `eks/tests/`).
- **Capacity first.** The run's first apply makes the cluster and the CPU node. Then `scripts/eks.sh reserve` asks for an On-Demand Capacity Reservation of one g6.xlarge in each of the run's zones in turn (every zone that offers both instance types, up to four), and the second apply makes the GPU node in the zone that gave one, into that reservation. A zone with no L4 refuses a reservation at once and for nothing; a node group's launches are refused one by one until it gives up. The reservation is targeted, so nothing else takes it, and limited: AWS ends it by itself two and a half hours after the run starts if no destroy has. If no zone has an L4, the run stops there, having paid for a quarter of an hour of the control plane and the CPU node.
- **An A10G when no zone has an L4, and named as one.** Each round of the reservation asks every zone for a g6.xlarge first, and only when none has one, every zone for a g5.xlarge: one NVIDIA A10G, the same 24 GB and four vCPUs, the same image and settings, under the same quota, from its own capacity pool, at $1.006 an hour against the L4's $0.8048. The check after start-up reads the GPU's name with `nvidia-smi` inside the model servers and the instance type from the node, and refuses a pairing it does not know; the results, the run's summary and the README name the card as `NVIDIA L4 (g6.xlarge)` or `NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone`, and an A10G's numbers never share a row with an L4's. `tests/gpu-card.sh` shows that check its breaks on every push (`tests/gpu-card-plants.tsv`), a run on an A10G that reports an L4 among them.
- **What an output token costs.** The model servers' own count of the tokens they generated (`vllm:generation_tokens_total`), over the wall time of each route's runs, at the on-demand price the run reads from the AWS Price List API: the GPU node alone, and with the CPU node and the control plane. This is the price at this load, 16 conversations at a time with answers of up to 24 tokens, not the L4's capacity.
- **Inside the budget before anything is billed.** A preflight job asks AWS whether the creation role's trust names this repository, whether the GPU quota is free (the flagship's run uses it too), and what the instances cost an hour, and refuses to start a run that could cost more than $1.50 if every billed job ran to its timeout, on the dearer of the two GPUs: 45 minutes for the up job and 25 for the down job, $1.43 on the A10G and $1.20 on the L4. Each apply is interrupted before its step's timeout, so Terraform writes its state and releases its lock. Teardown runs whatever happened: it removes a lock a stopped Terraform left, and a destroy that fails is followed by the node groups deleted, any instance of the run terminated and its reservation cancelled through the AWS CLI, and a second destroy; then nothing may be left with the run's tags or of any earlier run. The next run's sweep destroys any state an earlier run left. The cost is computed from each instance's own launch and termination and the reservation's start, and a run above $1.50 fails.
- **Weekly, on Sunday,** behind the repository variable `AWS_VALIDATION_ENABLED`: no other weekly run in the account takes Sunday (aws-eks-reference-platform runs on Wednesday, the flagship on AWS, with its GPU, on Thursday), and the preflight still refuses to start while the GPU quota is taken. By hand on main when the dispatch says SPEND; a dispatch without it runs the free preflight alone.

## Consequences

- The four replicas take turns on one GPU. A request on one waits while another's kernels run, and each replica reads its own copy of the weights at every step, so the latencies are those of a shared L4, not of one vLLM with the whole GPU. Both routes run on the same four.
- Each replica's KV cache is what is left of its fifth after the weights, about a gigabyte. Round-robin spreads every conversation over every replica and fills each cache with all of them; the router keeps each conversation on one. What that does to evictions is part of what is measured.
- vLLM's processes share the GPU node's four vCPUs: each replica's engine loop and API server.
- The planted breaks run on kind, where each costs nothing. The GPU run runs the same checks, which kind shows their breaks every day, and its own checks of the GPU and the weights without plants of their own.
- A new vLLM, model or driver changes the weekly numbers. A number in the README is copied from the run it names.

## On AWS, 2026-10-30: no L4 to be had

By then no run had reached the comparison. Every billed run was torn down, and the residue check of the last one found nothing of it or of any earlier run. The runs, and what each changed:

| Run | What happened | Cost, on-demand estimate |
|---|---|---|
| [41067783938](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/41067783938) | The cluster and the CPU node came up; the GPU node group was still creating 19.5 minutes later, with no g6.xlarge launched, when the step's timeout killed Terraform. Its S3 lock stayed and refused both destroys; the fallback deleted the node groups through the CLI. | about $0.12 |
| [41075374482](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/41075374482) | The sweep removed that lock and destroyed the 23 resources left. The reservation, asked through Terraform after the cluster, had no answer after five minutes; it turned out `failed`, which bills nothing. | about $0.05 |
| [41080156587](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/41080156587) | Reserved through the CLI after the cluster: us-east-1a, b, c and d refused, InsufficientInstanceCapacity. | about $0.04 |
| [41083558573](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/41083558573) | Reserved before anything else: all five zones that offer both instance types (a, b, c, d, f) refused. Nothing was made. | $0.00 |
| [41084495170](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/41084495170) | Seven rounds over the five zones, 15:52 to 16:06 UTC: no g6.xlarge in any. Nothing was made; residue clean. | $0.00 |

CloudTrail in the account holds 14 refused g6.xlarge launches in us-east-1a and 18 in us-east-1b on that day, all `Server.InsufficientInstanceCapacity`. The flagship's GPU run got its g6.xlarge in its two zones, us-east-1a and b, between 03:09 and 05:14 UTC that day (its run 40995734934). L4 capacity in the region comes and goes, and on that afternoon there was none.

What the runs changed, all of it in the Decision above: the L4 is reserved before anything is made, through the CLI and imported into the state; each apply is interrupted before its step's timeout; the down job removes a stale lock and deletes node groups through the CLI when a destroy fails; the sweep destroys any earlier run's state and stops any earlier cluster's instance or reservation that no state holds; the residue check counts only an instance state EC2 names.

## When there is no L4

The run asks for one g6.xlarge for fifteen minutes and stops when none comes, at no cost. A week without an L4 is a week without a GPU number; nothing here hides it. If that keeps happening, the GPU types under the same quota are, at on-demand prices from the AWS Price List API in preflight run [41087587141](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/41087587141):

| Instance | GPU | vCPUs (of the 8) | An hour | Fits the comparison |
|---|---|---|---|---|
| g6.xlarge | L4, 24 GB | 4 | $0.8048 | yes: the run as decided |
| g6.2xlarge | L4, 24 GB | 8 | $0.9776 | the same L4 from the same hosts, so no help when L4s are gone; all of the quota, so never beside the flagship's run |
| g5.xlarge | A10G, 24 GB | 4 | $1.006 | yes: the same memory, the same vLLM image (CUDA 13 runs on Ampere), its own capacity pool. The most a run could cost is $1.74 at today's timeouts, so the up job's 55 minutes would come down to 45 for $1.50 |
| g4dn.xlarge | T4, 16 GB | 4 | $0.526 | no: 16 GB holds four copies of the model with almost no KV cache, and the T4 has no bfloat16 |

The g5.xlarge is the fallback, built as the Decision above says (2026-10-30, after these runs): the same rounds for it when no zone has an L4, the card named, its numbers apart.

## On AWS, 2026-10-30: the first run that passed, on the A10G

[41089439304](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/41089439304), by hand, on the fallback: the first round of the reservation found no g6.xlarge and no g5.xlarge in any of the five zones; the second found no g6.xlarge again and a g5.xlarge in us-east-1f, 3.5 minutes after it began. The apply took 11 minutes, the four vLLM replicas 12.5 (the image pulled once, then each started after the one before it), and the check found them all on one `NVIDIA A10G`, driver 580.178.04, holding 17,495 of its 23,028 MiB, each with its weights matching their digests. Every request of the four loads was answered.

| NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone | Round 1 | Round 2 |
|---|---|---|
| After the first turn, median: round-robin, router | 254 ms, 126 ms (0.50x) | 325 ms, 136 ms (0.42x) |
| After the first turn, 90th percentile | 645 ms, 152 ms | 771 ms, 159 ms |
| Prompt tokens found in a replica's prefix cache | 44%, 81% | 42%, 81% |
| Time for the load | 20.1 s, 13.9 s | 20.1 s, 13.5 s |

Over both rounds the replicas generated 9,176 output tokens in 40.2 s through round-robin and 9,153 in 27.4 s through the router: at the g5.xlarge's $1.006 an hour, $1.23 and $0.84 a million, and $1.47 and $1.01 with the CPU node and the control plane. The run cost about $0.80, nothing of it was left, and nothing of any earlier run.

Against kind, the ratio is smaller, as the Context expected: a third there, about a half here. The hit rates are the same, 42 to 44% against 81%, so the routing did on vLLM what it does on the simulator; what a hit is worth in time is the GPU's.

## 2026-11-01: the time threshold on a GPU

The first scheduled run, [41298441298](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/41298441298), got an L4 and failed on the time check: the router's median after the first turn was 0.61 and 0.67 of round-robin's (206 and 211 ms against 340 and 314 ms), and the test asked for 0.6 at most. Every other check passed: every request answered, 81% of prompt tokens found in cache against 44% and 41%, every image pinned. The routing worked; the threshold was the simulator's.

That 0.6 was set for kind (ADR 1), where a cache hit saves a millisecond of prefill a token and the router's median is about a third of round-robin's, so a failure meant the routing broke. On a GPU a hit saves only the prefill, every step also reads the weights, and the four replicas take turns on the card. The share a hit saves is the card's: 0.42 and 0.50 on the A10G (41089439304), 0.61 and 0.67 on the L4. At the 90th percentile the router is far ahead on both (0.20 to 0.25 on the A10G, 0.37 and 0.41 on the L4), but the median is the test's measure on kind and stays so here.

Decision: the GPU run asks the router's median after the first turn to be at most 0.8 of round-robin's (`RATIO_MAX` in `gpu.yml`); kind keeps 0.6. The hit-rate check, at least 20 points above round-robin's, is kind's and unchanged, and it is the check that does not depend on the card. A router that picks a replica at random measures about 1.0 of round-robin's time and the same hits; to show the GPU threshold that break rather than argue it, a dispatch with `plant: random-picker` layers `tests/gpu-plants/random-picker-values.yaml` over the router's values, the same break `tests/plants.tsv` plants on kind, and that run must fail both checks. "Weekly" waits for a scheduled run that passes.

Then, the same day, the two runs that decision asked for, both on an L4. The planted one, [41319020421](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/41319020421), failed both checks: the random-picking router's median was 0.87 and 1.21 of round-robin's, and its hits 42% and 39% against 42% and 44%. The unplanted one, [41322927420](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/41322927420), passed: 0.73 and 0.70, 81% against 43% and 45%. So at the median a working router on the L4 measured 0.61 to 0.73 and a broken one 0.87 to 1.21, and 0.8 sat 0.07 from each: a weekly run would turn red by chance, and the time check would let a broken router through by chance. At the 90th percentile the same rounds part far wider:

| Run | Card | Router | Median | 90th percentile | Hits, round-robin and router |
|---|---|---|---|---|---|
| 41089439304 | A10G | working | 0.50, 0.42 | 0.24, 0.21 | 44/81%, 42/81% |
| 41298441298 | L4 | working | 0.60, 0.67 | 0.37, 0.41 | 44/81%, 41/81% |
| 41322927420 | L4 | working | 0.73, 0.70 | 0.40, 0.45 | 43/81%, 45/81% |
| 41319020421 | L4 | picks at random | 0.87, 1.21 | 0.99, 0.99 | 42/42%, 44/39% |

The router's median on the L4 sat at 205 to 213 ms in every working round, whatever round-robin did: on a card four replicas share, the median is set by the card's step. The tail is where a request that missed the cache lands, and that is what routing removes. The GPU run's time check is therefore at the 90th percentile, at most 0.6 of round-robin's (`RATIO_PERCENTILE` and `RATIO_MAX` in `gpu.yml`), 0.15 above the slowest working round and 0.39 below the broken ones; kind keeps its median and its 0.6. This replaces the 0.8 above, which never ruled a scheduled run. The saved results of these four runs are in `tests/fixtures/gpu/`, and `tests/gpu-judge.sh` replays them through `tests/e2e.sh`'s judgement with the values it reads from `gpu.yml` on every push: the three working runs must pass, the planted one must fail, and fail on time alone with the hit-rate check switched off. Its own breaks (`tests/gpu-judge-plants.tsv`) are the median back, a threshold the random picker passes, and a judgement that ignores the percentile.

The rule's first live run, [41328394855](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/41328394855) the same afternoon, found no L4 in any zone again and passed on the A10G: 0.26 and 0.19 of round-robin's at the 90th percentile, 81% of prompt tokens in cache against 44% and 39%, about $0.77, nothing left.

## 2026-11-03: corrections

- **The zones.** The Decision says the reservation asks "every zone that offers both instance types, up to four". There is no limit: `zones()` in `scripts/eks.sh` lists every zone of the region that offers both the GPU's type and the CPU node's type and is not `use1-az3`, which takes no EKS control plane (`eks/network.tf`), and the runs above tried five, us-east-1a, b, c, d and f.
- **"On every push".** Above, `tests/gpu-card.sh`, `tests/gpu-judge.sh` and the Terraform tests run in the E2E workflow's lint and Terraform jobs: on every push to main, every pull request to main, and every day, not on a push to another branch.

## 2026-11-08: the first scheduled pass, and what "weekly" waits for

The second scheduled run, [42472122098](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/42472122098), the first under the 90th-percentile rule, started at 10:36 UTC, seven hours after its cron time, and reserved an **NVIDIA L4 (g6.xlarge)** in us-east-1b in the first round, after none in us-east-1a. It passed every check:

| Round | 90th percentile after the first turn, round-robin and router | Median after the first turn | Hits, round-robin and router |
|---|---|---|---|
| 1 | 565 and 220 ms, 0.39 | 276 and 194 ms, 0.71 | 45% and 81% |
| 2 | 615 and 231 ms, 0.38 | 344 and 212 ms, 0.62 | 39% and 81% |

A million output tokens cost $1.03 through the router against $1.29 through round-robin on the g6.xlarge alone, $1.28 against $1.61 with the CPU node and the control plane. The run cost about $0.67, $0.56 of it the reservation for 0.70 h, and two reservations EC2 took and could not fill cost nothing. The residue check found nothing of it and nothing of any earlier run; the tagging API still listed 11 resources that the direct checks found gone.

Held to kind's median check, this run would have failed again, as the first scheduled run did: 0.71 and 0.62 against 0.6. At the 90th percentile it sat 0.21 and 0.22 under the threshold, inside the 0.21 to 0.45 the working routers measured on 2026-11-01. The router's median on the L4 was 194 and 212 ms, near the card's step that day, while round-robin's moved between 276 and 344 ms.

Decision: one scheduled pass is not a weekly result. "Weekly" is claimed when two scheduled runs in a row pass, each named with its card. A scheduled run that finds no GPU in any zone fails, and the count starts again. Until then the README, the release notes and anything that quotes them say "first scheduled pass on 2026-11-08, run 42472122098, on an NVIDIA L4 (g6.xlarge)". The next scheduled run is Sunday 2026-11-15.

## 2026-11-11: the interrupt, without coreutils' timeout

The Decision says each apply is interrupted before its step's timeout, so Terraform writes its state and releases its lock. Since ubuntu-latest became ubuntu-26.04 that held for the interrupt but not for the time after it. The step ran `timeout -s INT -k 3m 30m terraform -chdir=eks apply`, and that image's `timeout` is uutils coreutils 0.10.0, which sends the SIGKILL a fraction of a second after the SIGINT, whatever `-k` says (uutils/coreutils#15843 and #15768). Run [43073469566](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/43073469566), on runner image ubuntu26 20261101.186.1, gave a command that takes 3 seconds to clean up after a SIGINT two seconds in:

| Under | Status | Ended after | Its cleanup |
|---|---|---|---|
| `timeout -s INT -k 3m 2s` (uutils 0.10.0) | 137 | 2006 ms | cut off |
| `timeout -s INT -k 20s 2s` (uutils 0.10.0) | 137 | 2018 ms | cut off |
| `timeout -s INT 2s` (uutils 0.10.0, no `-k`) | 124 | 5009 ms | done |
| `gnutimeout -s INT -k 20s 2s` (GNU coreutils 9.7, on the same image) | 124 | 5008 ms | done |
| `scripts/interrupt-after.py 2s 20s` | 124 | 5029 ms | done |

No apply has reached its 30 minutes since the interrupt was added: the six that served the model took 11 to 13 minutes. The one that ran out of time, 41067783938's, came before it.

The apply now runs under `scripts/interrupt-after.py 30m 3m`: SIGINT to Terraform's process group at 30 minutes, SIGKILL only if Terraform has not ended 3 minutes later, and GNU timeout's statuses, 124 and 137. It is Python from the runner image and does not depend on which `timeout` an image ships. `tests/interrupt-after.sh` holds it to that on small numbers in the E2E workflow's lint job, shown nine breaks (`tests/interrupt-after-plants.tsv`), one of them uutils' SIGKILL a moment after the SIGINT, and fails if a workflow or a script gives `timeout` a signal or a kill after one again. The step's own timeout stays 34 minutes, and the down job runs whatever the apply did. Not yet run on a GPU: the first is the scheduled run of 2026-11-15.

## 2026-11-15: the second scheduled pass, on the A10G, and a weekly result

The third scheduled run, [43708005487](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/43708005487), started at 11:15 UTC, its cron time 03:23. In the first round it found no g6.xlarge in us-east-1a, 1b, 1c, 1d or 1f, and reserved a g5.xlarge in us-east-1d, after none in us-east-1a, 1b and 1c: **NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone**. The four replicas held 17,495 of its 23,028 MiB, on driver 580.178.04. It passed every check:

| Round | 90th percentile after the first turn, round-robin and router | Median after the first turn | Hits, round-robin and router |
|---|---|---|---|
| 1 | 558 and 155 ms, 0.28 | 252 and 142 ms, 0.56 | 47% and 81% |
| 2 | 688 and 155 ms, 0.23 | 263 and 138 ms, 0.53 | 44% and 81% |

A million output tokens cost $0.83 through the router against $1.21 through round-robin on the g5.xlarge alone, $0.99 against $1.45 with the CPU node and the control plane. The run cost about $0.77, $0.67 of it the reservation for 0.66 h, and 16 reservations EC2 took and could not fill cost nothing. The residue check found nothing of it and nothing of any earlier run; the tagging API still listed 23 resources that the direct checks found gone.

On the A10G the router's median sat under 0.6 of round-robin's, as it did by hand on 2026-10-30 (0.50 and 0.42), where the L4's has not in a scheduled run. The two cards' numbers are not one series and are not put in one row.

The apply ran under `scripts/interrupt-after.py 30m 3m` on a GPU for the first time and took 12 minutes, so nothing was interrupted: the interrupt itself is still shown only by `tests/interrupt-after.sh` and the runner's probe, 43073469566.

Decision: the condition of 2026-11-08 is met. Two scheduled runs in a row passed, [42472122098](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/42472122098) on 2026-11-08 on an NVIDIA L4 (g6.xlarge) and 43708005487 on 2026-11-15 on an NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone, so the README, the release notes and anything that quotes them may call the GPU run weekly, naming both runs and their cards. The claim follows the schedule: a scheduled run that fails, or finds no GPU in any zone, is written in the README as that, and "weekly" is claimed again only after two scheduled runs in a row pass. Both runs are saved under `tests/fixtures/gpu/`, their `results-gpu` artifacts unchanged, so `tests/gpu-judge.sh` replays six runs.

## 2026-11-22: the third scheduled pass, the first with each request kept

The fourth scheduled run, [45018569314](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/45018569314), started at 11:41 UTC, its cron time 03:23. In the first round it found no g6.xlarge in us-east-1a, 1b, 1c, 1d or 1f, and reserved a g5.xlarge in us-east-1f, after none in us-east-1a, 1b, 1c and 1d: **NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone**. The four replicas held 17,495 of its 23,028 MiB, on driver 580.178.04. It passed every check:

| Round | 90th percentile after the first turn, round-robin and router | Median after the first turn | Hits, round-robin and router |
|---|---|---|---|
| 1 | 537 and 164 ms, 0.31 | 297 and 140 ms, 0.47 | 44% and 81% |
| 2 | 649 and 154 ms, 0.24 | 288 and 135 ms, 0.47 | 46% and 81% |

A million output tokens cost $0.83 through the router against $1.21 through round-robin on the g5.xlarge alone, $0.99 against $1.45 with the CPU node and the control plane. The run cost about $0.79, $0.68 of it the reservation for 0.68 h, and 18 reservations EC2 took and could not fill cost nothing. The residue check found nothing of it and nothing of any earlier run; the tagging API still listed 25 resources that the direct checks found gone. The apply took 13 minutes under `scripts/interrupt-after.py 30m 3m`, so again nothing was interrupted.

It is the first GPU run that kept each request (1.4.0). Each load's `.jsonl` holds 192 lines, 32 sessions of six turns, every one answered with status 200, and each load's `replica_counters` cover the four pods. The 90th percentile and the median after the first turn computed from the lines, and the hit rate and the output tokens computed from the counters, equal the summaries' to the last digit, so a round's tail can now be read request by request instead of taken from its percentile.

No zone had an L4 for the second Sunday running. In the A10G's two scheduled runs the router's median sat at 0.47 to 0.56 of round-robin's and its 90th percentile at 0.23 to 0.31.

Decision: "weekly" holds. Three scheduled runs in a row have passed, and the claim now names the last two, 43708005487 on 2026-11-15 and 45018569314 on 2026-11-22, both on an NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone. 45018569314 is saved under `tests/fixtures/gpu/` with its per-request lines, its `results-gpu` artifact unchanged, so `tests/gpu-judge.sh` replays seven runs.

## 2026-11-29: the fifth scheduled run found no GPU

The fifth scheduled run, [46261171862](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/46261171862), started at 12:13 UTC. From 12:15 to 12:24 it went round the five zones four times and began a fifth, asking for a g6.xlarge and then a g5.xlarge in each, and EC2 filled neither anywhere: **no GPU in any zone**. At the end of its 10 minutes it stopped, as it is built to, having made nothing. The 82 reservations EC2 took and could not fill cost nothing, the run cost about $0.00, and the residue check found nothing of it and nothing of any earlier run. The step that prices an output token ran after the failed reservation and stopped on the empty card name (`GPU_TYPE: parameter null or not set`); it had nothing to price, and its error adds nothing to the first.

No L4 was found on 2026-11-15, 2026-11-22 or 2026-11-29, and on 2026-11-29 no A10G either.

An NVIDIA T4 (g4dn.xlarge) as a third card was considered on 2026-11-29 and rejected: four replicas of Qwen2.5-1.5B in fp16 (the T4 has no bf16) leave next to no KV cache in its 15 GiB, about 2.9 GiB of weights and the CUDA context per replica out of 3.8, and three replicas would be a different experiment from the one the claim counts.

Decision: by the rule of 2026-11-08, "weekly" is not claimed from 2026-11-29. The three passes before it, 42472122098, 43708005487 and 45018569314, stand as they were measured, each with its card. The claim returns after two scheduled runs in a row pass.

## 2026-12-06: the sixth scheduled run found no GPU either

The sixth scheduled run, [47648195246](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/47648195246), started at 12:15 UTC. From 12:16 to 12:24 it went round the five zones four times, asking for a g6.xlarge and then a g5.xlarge in each, and EC2 filled neither anywhere: **no GPU in any zone**. At the end of its 10 minutes it stopped having made nothing. The 80 reservations EC2 took and could not fill cost nothing, the run cost about $0.00, and the residue check found nothing of it and nothing of any earlier run. The step that prices an output token was skipped, as `gpu.yml` has done since 2026-11-29 when no card was reserved, so the reservation is the run's only failure.

No L4 was found on any of the four Sundays from 2026-11-15 to 2026-12-06, and no A10G on the last two. The schedule names 03:23 UTC, and GitHub started the six scheduled runs between 10:36 and 12:15 UTC; the two that found nothing are the two that started after 12:00.

Decision: "weekly" stays unclaimed, and the count starts again. The T4 stays rejected for the reasons of 2026-11-29. The claim returns after two scheduled runs in a row pass, the earliest of them on 2026-12-13.

## 2026-12-13: the seventh scheduled run passed, the first of a new count

The seventh scheduled run, [49144412100](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/49144412100), started at 18:04 UTC, its cron time 03:23, later than any of the six before it (10:36 to 12:15 UTC). In the first round it found no g6.xlarge in us-east-1a, 1b, 1c, 1d or 1f, and reserved a g5.xlarge in us-east-1a, the first zone it asked: **NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone**. The four replicas held 17,495 of its 23,028 MiB, on driver 580.196.11, where the run of 2026-11-22 had 580.178.04. It passed every check:

| Round | 90th percentile after the first turn, round-robin and router | Median after the first turn | Hits, round-robin and router |
|---|---|---|---|
| 1 | 606 and 151 ms, 0.25 | 297 and 140 ms, 0.47 | 42% and 81% |
| 2 | 715 and 160 ms, 0.22 | 302 and 134 ms, 0.44 | 44% and 81% |

A million output tokens cost $0.83 through the router against $1.23 through round-robin on the g5.xlarge alone, $0.99 against $1.48 with the CPU node and the control plane. The run cost about $0.78, $0.67 of it the reservation for 0.67 h, and 10 reservations EC2 took and could not fill cost nothing. The residue check found nothing of it and nothing of any earlier run; the tagging API still listed 17 resources that the direct checks found gone. The apply took 12 minutes under `scripts/interrupt-after.py 30m 3m`, so nothing was interrupted. Each load's `.jsonl` holds 192 lines, 32 sessions of six turns, every one answered with status 200. The hit rates and the output and prompt tokens computed from the counters equal the summaries'; the percentiles computed from the lines are within 0.1 ms of the summaries', the precision a line is written at, where the summary works from the unrounded times.

It started later than any scheduled run before it and still found a card in its first round, so the late start noted on 2026-12-06 does not by itself explain the two Sundays without one. No zone had an L4 for the fifth Sunday running. In the A10G's three scheduled passes the router's median sat at 0.44 to 0.56 of round-robin's and its 90th percentile at 0.22 to 0.31.

Decision: "weekly" stays unclaimed. 49144412100 is the first scheduled pass of the new count; the claim returns if the scheduled run of 2026-12-20 passes too, and will then name both runs with their cards. 49144412100 is saved under `tests/fixtures/gpu/` with its per-request lines, its `results-gpu` artifact unchanged, so `tests/gpu-judge.sh` replays eight runs.

## 2026-12-13: vLLM v0.34.0, prepared for one run by hand

vLLM v0.34.0 (2026-11-16) sizes the KV cache from the memory actually free after warmup, on by default, and moves the default block size from 16 to 64. Both bear on this comparison: the cache is where the router's hits live, and a hit is counted in whole blocks. Its release notes keep `gpu_memory_utilization` as the cap for sharing a GPU, so the four replicas keep `--gpu-memory-utilization=0.2` each.

Decision: the pin stays at v0.32.0, and the schedule keeps running it. v0.34.0's x86_64 zstd build is `VLLM_CANDIDATE_IMAGE` in `images.lock`, its digest read from Docker Hub's registry, and gpu.yml's `vllm` input (`candidate`) puts it in the vllm container of a run started by hand; the weights init container keeps the pin, so `fetch.py` runs where it was proved (v0.34.0 requires `huggingface_hub` 2.0). `scripts/vllm-candidate.py` changes that one line and refuses anything else, and `tests/vllm-candidate.sh` shows it its breaks on every push. Every run, the schedule's included, now writes each replica's KV cache in tokens, its block size and blocks, and the image it ran (`kv-cache.json`, `scripts/eks.sh kv`), in a step that cannot fail the run, so the pin's side of the comparison comes from a scheduled run. One run on the candidate is set beside the scheduled run on the same card: the KV cache in tokens, the 90th percentile after the first turn, the hits and a million output tokens' price. It is not started before that day's scheduled run, which counts toward "weekly", nor on a Wednesday or Thursday, when the account's other runs take its GPU quota. Nothing moves the pin until that run is read.

The same day the maintainer moved who starts such a run: a run by hand with `SPEND` is dispatched by the agent that coordinates his portfolio, on his approval, within `max_usd` and the account's budgets, where before only he started one. No agent changes the repository's variables or environments or reaches the account by CLI. The candidate's run, [49160635509](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/49160635509), started at 20:36 UTC, after the scheduled run of that Sunday had passed, is the first.

## 2026-12-13: the candidate's run, on an L4

The run on vLLM v0.34.0, [49160635509](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/49160635509), found an L4 in the first round, in us-east-1d after none in us-east-1a, 1b and 1c: **NVIDIA L4 (g6.xlarge)**, so it is read beside the pin's working runs on the L4, not beside 49144412100 on the A10G. Every replica ran `docker.io/vllm/vllm-openai:v0.34.0-x86_64-zstd`, the weights fetched by the pin, and it passed every check:

| Round | 90th percentile after the first turn, round-robin and router | Median after the first turn | Hits, round-robin and router |
|---|---|---|---|
| 1 | 617 and 244 ms, 0.40 | 345 and 224 ms, 0.65 | 42% and 79% |
| 2 | 606 and 240 ms, 0.40 | 294 and 214 ms, 0.73 | 45% and 79% |

Each replica's KV cache held 28,672 tokens, 448 blocks of 64, 3.50 times the 8,192-token context, at `--gpu-memory-utilization=0.2`; the four held 17,112 of the card's 23,034 MiB, on driver 580.196.11. A million output tokens cost $1.04 through the router against $1.27 through round-robin on the g6.xlarge alone, $1.30 against $1.59 with the CPU node and the control plane. The run cost about $0.81, $0.67 of it the reservation for 0.84 h, and its residue check found nothing of it and nothing of any earlier run.

The pin on the same card, in its three working runs (41298441298 and 41322927420 on 2026-11-01, 42472122098 on 2026-11-08): the router's 90th percentile after the first turn 220 to 232 ms, its median 194 to 213 ms, its hits 81% in every round; on 2026-11-08 a million output tokens cost $1.02 against $1.29, and the four held 17,032 MiB on driver 580.178.04. On v0.34.0 the router's 90th percentile sat above every working round of the pin and its hits two points under, while its ratio to round-robin, 0.40 and 0.40, stayed beside the pin's 0.37 to 0.45 and the price per token moved by two cents. A hit is counted in whole blocks, and a block of 64 leaves more of each prompt's tail uncached than a block of 16; the release notes also name a slower step as the extensible cache's trade-off. One run cannot tell those two apart, nor either from five weeks and a new driver. The pin's own KV cache was never recorded: `kv-cache.json` begins with this run, so the scheduled runs give it from 2026-12-20, on whichever card they find.

Start-up is where v0.34.0 cost most: the Up step took 17 minutes against 12 on 2026-11-08, the four replicas starting one at a time. The apply took 16 minutes against 13, which the vLLM version has no part in, and the two together left the up job at 37 of its 45 minutes against 28.

Decision: the pin stays at v0.32.0. v0.34.0 gave the router nothing here and took two points of its hits and five minutes of start-up. 49160635509 is saved under `tests/fixtures/gpu/` with its per-request lines and its KV cache, so `tests/gpu-judge.sh` replays nine runs. The candidate stays in `images.lock` until it is read again or replaced; a run with `--block-size 16` would separate the block size from the cache's sizing, and is not planned.

## 2026-12-20: the eighth scheduled run passed, and "weekly" holds again

The eighth scheduled run, [50608308983](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/50608308983), started at 09:35 UTC, its cron time 03:23. In the first round it found no g6.xlarge in us-east-1a, 1b, 1c, 1d or 1f, and reserved a g5.xlarge in us-east-1f, after none in 1a, 1b, 1c and 1d: **NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone**. The four replicas held 17,495 of its 23,028 MiB, on driver 580.196.11. It passed every check:

| Round | 90th percentile after the first turn, round-robin and router | Median after the first turn | Hits, round-robin and router |
|---|---|---|---|
| 1 | 703 and 156 ms, 0.22 | 327 and 142 ms, 0.44 | 41% and 81% |
| 2 | 671 and 150 ms, 0.22 | 309 and 130 ms, 0.42 | 41% and 81% |

A million output tokens cost $0.82 through the router against $1.26 through round-robin on the g5.xlarge alone, $0.99 against $1.51 with the CPU node and the control plane. The run cost about $0.86, $0.75 of it the reservation for 0.74 h, and 18 reservations EC2 took and could not fill cost nothing. The residue check found nothing of it and nothing of any earlier run; the tagging API still listed 26 resources that the direct checks found gone. The apply took 14 minutes under `scripts/interrupt-after.py 30m 3m`. Each load's `.jsonl` holds 192 lines, 32 sessions of six turns, every one answered with status 200; the counters give back the summaries' hits and tokens exactly, and the lines their percentiles within 0.1 ms.

It is the first run on the pin to record its KV cache (`kv-cache.json`, 2026-12-13): each replica held 30,176 tokens, 1,886 blocks of 16, 3.68 times the 8,192-token context, at `--gpu-memory-utilization=0.2`. The candidate's 28,672 tokens in blocks of 64 were measured on an L4, so the two stay in separate rows.

No zone had an L4 when a scheduled run asked, on any Sunday from 2026-11-15 to 2026-12-20, though the run by hand on the evening of 2026-12-13 found one in us-east-1d. In the A10G's four scheduled passes the router's median sat at 0.42 to 0.56 of round-robin's and its 90th percentile at 0.22 to 0.31.

Decision: "weekly" holds again. Two scheduled runs in a row have passed, 49144412100 on 2026-12-13 and 50608308983 on 2026-12-20, both on an NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone, and the claim names both. 50608308983 is saved under `tests/fixtures/gpu/` with its per-request lines and its KV cache, so `tests/gpu-judge.sh` replays ten runs.

## 2026-12-27: the ninth scheduled run passed, on an L4

The ninth scheduled run, [52095372213](https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/actions/runs/52095372213), started at 10:31 UTC, its cron time 03:23. In the first round it found no g6.xlarge in us-east-1a and 1b and reserved one in us-east-1c: **NVIDIA L4 (g6.xlarge)**, the first L4 a scheduled run has found since 42472122098 on 2026-11-08. The four replicas held 17,032 of its 23,034 MiB, on driver 580.196.11. It passed every check:

| Round | 90th percentile after the first turn, round-robin and router | Median after the first turn | Hits, round-robin and router |
|---|---|---|---|
| 1 | 433 and 229 ms, 0.53 | 237 and 211 ms, 0.89 | 42% and 81% |
| 2 | 543 and 232 ms, 0.43 | 257 and 210 ms, 0.82 | 43% and 81% |

A million output tokens cost $1.02 through the router against $1.25 through round-robin on the g6.xlarge alone, $1.27 against $1.57 with the CPU node and the control plane. The run cost about $0.69, $0.58 of it the reservation for 0.72 h, and 4 reservations EC2 took and could not fill cost nothing. The residue check found nothing of it and nothing of any earlier run; the tagging API still listed 10 resources that the direct checks found gone. The apply took 12 minutes under `scripts/interrupt-after.py 30m 3m`, and the Up step 12. Each load's `.jsonl` holds 192 lines, 32 sessions of six turns, every one answered with status 200; the counters give back the summaries' hits and tokens exactly, and the lines their percentiles within 0.1 ms.

The router's numbers did not move. Its 90th percentile, 229 and 232 ms, sat inside the 220 to 232 of the pin's three working runs on the L4 in November (41298441298, 41322927420, 42472122098), its median, 211 and 210, inside their 194 to 213, and its hits were 81% as in every round of theirs. Round-robin's moved, most in the first round: its 90th percentile there, 433 ms, is the lowest an L4 has given (514 to 618 in the pin's working runs, 606 and 617 on the candidate), against 543 in the second, and its medians, 237 and 257 ms, sat under every earlier round on the L4 (276 to 344 on the pin). Its hits, 42% and 43%, were inside the pin's 39% to 45%. So the first round's 0.53 is the highest ratio a working router has measured, and 0.6 now sits 0.07 above the slowest working round, where on 2026-11-01 it sat 0.15 above. One run cannot say why round-robin ran faster that Sunday. The threshold stays at 0.6: it stands between working routers and one that picks at random (0.99), and what came nearer to it here is round-robin, not the router.

Each replica's KV cache held 28,688 tokens, 1,793 blocks of 16, 3.50 times the 8,192-token context, at `--gpu-memory-utilization=0.2`: the pin's first record on the L4. On the same card the candidate, 49160635509, held 28,672 tokens in blocks of 64, 16 fewer, so the two points of hits it gave up were not lost to a smaller cache. The pin ran on the candidate's driver, 580.196.11, two weeks after it, where its run of 2026-11-08 had 580.178.04, and its router's tail stayed inside November's range, which the candidate's 240 and 244 ms sat above. One run each, but the new driver and the weeks no longer account for that. The pin's 30,176 tokens on the A10G (50608308983) stay in their own row.

Decision: "weekly" holds. Three scheduled runs in a row have passed; the two behind the claim are now 50608308983 on 2026-12-20, on an NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone, and 52095372213 on 2026-12-27, on an NVIDIA L4 (g6.xlarge), and the claim names both with their cards. 52095372213 is saved under `tests/fixtures/gpu/` with its per-request lines and its KV cache, so `tests/gpu-judge.sh` replays eleven runs. `AGENTS.md` and `gpu.yml` now give the highest working ratio as 0.53.

## How to explain this to a customer

The router's claim is that sending a conversation back to the server that already holds it costs less than spreading conversations evenly. On a laptop that is a ratio from a simulator. Here the same test is scheduled on a real GPU with a real model each week, when AWS has one to give, and each answer has a price: what a million generated tokens cost on each route, at AWS's on-demand price, on a GPU four servers share, as a small deployment would share one.
