# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- **The sixth scheduled pass is a saved run, the first on an L4 since 2026-11-08**: `tests/fixtures/gpu/52095372213`, its `results-gpu` artifact unchanged, the per-request lines and the pin's first `kv-cache.json` on an L4 included, with an `expect` file, so `tests/gpu-judge.sh` replays eleven GPU runs, where it replayed ten.
- **The fifth scheduled pass is a saved run**: `tests/fixtures/gpu/50608308983`, its `results-gpu` artifact unchanged, the per-request lines and the pin's first `kv-cache.json` included, with an `expect` file, so `tests/gpu-judge.sh` replays ten GPU runs, where it replayed nine.
- **The vLLM v0.34.0 candidate's run is a saved run**: `tests/fixtures/gpu/49160635509`, its `results-gpu` artifact unchanged, the per-request lines and each replica's KV cache included, with an `expect` file, so `tests/gpu-judge.sh` replays nine GPU runs, where it replayed eight.
- **A vLLM candidate, for one GPU run by hand**: vLLM v0.34.0's x86_64 zstd build as `VLLM_CANDIDATE_IMAGE` in `images.lock`, and `gpu.yml`'s `vllm` input, which puts it in the vllm container of a dispatched run through `scripts/vllm-candidate.py`; the weights container and the schedule keep the v0.32.0 pin. `tests/vllm-candidate.sh` and its four plants run in the lint job. Proved as far as the lint job goes; the run is started by hand (ADR 5, 2026-12-13).
- **Each replica's KV cache, in tokens, from every GPU run**: `scripts/eks.sh kv` reads the size vLLM's log gives and its `cache_config_info` metric (block size, blocks) and the image each replica runs, into `kv-cache.json` in `results-gpu`. `gpu.yml` runs it with `continue-on-error`, so it cannot fail the comparison. Not yet run on a GPU; the first is the next run.
- **The fourth scheduled pass is a saved run**: `tests/fixtures/gpu/49144412100`, its `results-gpu` artifact unchanged, the four loads' per-request `.jsonl` files included, with an `expect` file, so `tests/gpu-judge.sh` replays eight GPU runs, where it replayed seven.
- **The third scheduled pass is a saved run**: `tests/fixtures/gpu/45018569314`, its `results-gpu` artifact unchanged, the four loads' per-request `.jsonl` files included, with an `expect` file, so `tests/gpu-judge.sh` replays seven GPU runs, where it replayed six.

### Changed

- **The weekly GPU result holds, now named on two cards**: the scheduled run 52095372213 of 2026-12-27 passed on an NVIDIA L4 (g6.xlarge), the third scheduled pass in a row, so the claim now names 50608308983 (2026-12-20, NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone) and 52095372213. Its first round put a working router at 0.53 of round-robin's 90th percentile, the highest yet, because round-robin's tail, 433 ms, was the lowest an L4 has given; the router's own, 229 and 232 ms, sat inside the pin's November range. `AGENTS.md` and `gpu.yml`'s comment now give 0.53 as the highest working ratio, 0.07 under the 0.6 threshold, which stays. On the same card the pin's KV cache held 28,688 tokens a replica in blocks of 16, 16 more than vLLM v0.34.0's 28,672 in blocks of 64.
- **vLLM v0.34.0, read once, and the pin stays at v0.32.0**: run 49160635509 of 2026-12-13, by hand, on an NVIDIA L4 (g6.xlarge), passed with the router at 0.40 and 0.40 of round-robin's 90th percentile, 79% of prompt tokens in cache, 28,672 tokens of KV cache a replica in blocks of 64. Beside the pin's working runs on the L4 its router was slower at the 90th percentile and two points lower in hits, its price per token within two cents, and its Up step 5 minutes longer. README and ADR 5 record it.
- **Who starts a GPU run by hand**: `AGENTS.md` and ADR 5 now say a run with `SPEND` is dispatched by the agent that coordinates the maintainer's portfolio, on his approval, within `max_usd` and the account's budgets, and not before that day's scheduled run; before, only the maintainer started one. No agent changes the repository's variables or environments or reaches the account by CLI. The maintainer's decision of 2026-12-13.
- **The health filter runs on a release**: llm-d v1.1.0 (2026-12-04) is the first release with the `endpoint-health-filter`, so the failure scenarios run its EPP (`EPP_HEALTH_FILTER_IMAGE` in `images.lock`, `deploy/router-health-filter.yaml`) where they ran llm-d's main build of 2026-10-30, on the same chart. The filter is still Alpha in v1.1.0, so `allow-experimental-plugins` stays. The comparison and the GPU run keep v1.0.0. The README's failure table now comes from run 47601886733 (2026-12-06, commit 6e0b3d7): on v1.1.0 the filter cost the router what it cost on the main build before each ejection, and its prose no longer says no release has the filter.
- **Each request kept, now on a GPU**: the scheduled run 45018569314 of 2026-11-22, on an NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone, was the first GPU run with 1.4.0's per-request records. Each load wrote 192 lines and the four pods' `replica_counters`, and the percentiles, hit rates and output tokens computed from them equal the summaries'.
- **The weekly GPU result is back since 2026-12-20**: after three scheduled passes in a row (2026-11-08 to 2026-11-22), the scheduled runs 46261171862 (2026-11-29) and 47648195246 (2026-12-06) found no GPU in any zone and made nothing, and the README, `AGENTS.md` and ADR 5 dropped "weekly". The scheduled runs 49144412100 (2026-12-13) and 50608308983 (2026-12-20), both on an NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone, passed in a row, and the claim now names them. 50608308983 is the first run on the pin to record each replica's KV cache: 30,176 tokens in blocks of 16.

### Fixed

- **A GPU run that finds no GPU no longer fails a second time pricing tokens**: `gpu.yml` skips the step that prices an output token when no card was reserved. On 2026-11-29 the scheduled run 46261171862 found no GPU and that step then stopped on the empty card name (`GPU_TYPE: parameter null or not set`). Proved as far as the lint job goes; the path it changes runs only on a Sunday that finds no GPU.

### Security

- **A run by hand never replaces a signature a release already carries.** `.github/workflows/release-assets.yml`, started by hand, now refuses a release that already has its signature, or one it cannot read. Replacing the files would have made the signature name `main` instead of the tag, and a check pinned to the tag's identity would then refuse the release. To replace them on purpose, delete the three files first.
- **A release's signature is checked against its exact signer**: `release-assets.yml` verifies the cosign bundle against `.github/workflows/release-assets.yml@<the ref the run ran on>`, where it accepted any workflow of this repository on any branch, and the verify commands in its header name that identity. Its check that a changed archive is refused now needs each tool to refuse it for being changed, in its own words, so Sigstore out of reach or a missing tool fails the job where it passed it. A run started by hand runs from main only. Not yet run on a release; v1.4.0's archive verifies under the exact identity with `cosign verify-blob` and `slsa-verifier verify-artifact --source-tag v1.4.0`.

## [1.4.0] - 2026-11-15

### Added

- **Each request of a load, kept**: `loadgen/loadgen.py --records` prints one JSON line per request before its summary (session, turn, when it was sent, time to first token, time to the end, status, the answer's length in characters), `scripts/run-load.sh` passes it and writes those lines to `RECORDS` when it is set, and `tests/e2e.sh` sets it, so `RESULTS` holds `<label>-<seed>.jsonl` beside each load's JSON. The JSON gains `replica_counters`, each model-server pod's prefix cache hits and queries, prompt and output tokens, before and after the load, as read. The requests sent and the checks are unchanged. Shared with the GPU run, so not yet run on a GPU; the first is the scheduled run of 2026-11-22.
- **`IMAGE_CHECK=default-namespace`** in `tests/e2e.sh`: on a kind cluster with a GPU node, whose node image is not the one `cluster/kind.yaml` pins, the image check reads the default namespace, as on EKS, and its `OK` line names the setting. The default, `auto`, is unchanged, and no workflow sets it; any other value stops the test.
- **The two scheduled passes are saved runs**: `tests/fixtures/gpu/42472122098` and `tests/fixtures/gpu/43708005487`, each its run's `results-gpu` artifact unchanged with an `expect` file, so `tests/gpu-judge.sh` replays six GPU runs against `gpu.yml`'s thresholds, where it replayed four.
- **A live record of the e2e runs**, as kubernetes-postgres-recovery and cypress-cloud-triage-agent keep: `.github/workflows/status.yml` runs `scripts/status.py` after every E2E run on main and daily, and rewrites the one-commit branch `status` with `status.json` (green days of the last 30, the streak, the runs, and the latest run's checks and measurements) and the shields.io badge files the README's second row of badges reads. Only the kind e2e feeds it; the failure-modes and GPU runs do not.
- `tests/e2e.sh` writes what it printed to `E2E_RESULTS` when that is set: every `OK` and `FAIL` line a check, and two `MEASURED` lines, the router's time to first token after the first turn as a share of round-robin's and both routes' prefix cache hits, low to high over the rounds. The e2e job sets it on the comparison step only, so the plants do not overwrite it, adds the plants' verdict as one more check, and uploads it as `e2e-results`. Each round now also prints an `OK` line when every request was answered; before, only a failure printed one.
- **`AGENTS.md`**, the rules an agent works under here, read from the code and the decision records: which check backs each README claim, which run writes which numbers, the gates and why they sit where they do, where each pin lives, how a change is proved on a branch, that the GPU run is billed and started only by its schedule or the maintainer, releases, and what is never done. `CLAUDE.md` imports it.

### Changed

- **The image check reads every namespace on kind.** `tests/e2e.sh` compares the image of every container, init and ephemeral ones included, of every pod in every namespace with `images.lock` when the cluster is kind (a node whose provider ID starts `kind://`), and names the pod beside each image it does not find. kind's own images (the control plane, CoreDNS, kube-proxy, kindnet, the storage provisioner) are in `images.lock` as kind's pods name them, by tag; they come inside kind's node image, now pinned by digest in `cluster/kind.yaml` and named `KIND_NODE_IMAGE` in `images.lock`, and `scripts/up.sh` refuses a `cluster/kind.yaml` that names another node. Two plants: a pod in `kube-system` running an image `images.lock` does not name, and another kind node in `cluster/kind.yaml`. On EKS the check still reads the default namespace only.
- **The first scheduled GPU run to pass, and what "weekly" waits for** (README, ADR 5, `AGENTS.md`): run 42472122098 on 2026-11-08 got an NVIDIA L4 (g6.xlarge) and passed, the router's 90th percentile after the first turn 0.39 and 0.38 of round-robin's, 81% of prompt tokens in cache against 45% and 39%, $1.03 against $1.29 a million output tokens on the g6.xlarge alone, about $0.67, nothing left. Its median, 0.71 and 0.62, would have failed kind's check again. A weekly GPU result is claimed after two scheduled runs in a row pass, not one; the next is 2026-11-15.
- **A weekly GPU result** (README, ADR 5, `AGENTS.md`): the scheduled run 43708005487 on 2026-11-15 found no L4 in any zone and passed on an NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone, the router's 90th percentile after the first turn 0.28 and 0.23 of round-robin's, its median 0.56 and 0.53, 81% of prompt tokens in cache against 47% and 44%, $0.83 against $1.21 a million output tokens on the g5.xlarge alone, about $0.77, nothing left. With 42472122098 on the L4 on 2026-11-08, two scheduled runs in a row have passed, so the README calls the GPU run weekly and names both runs with their cards. A scheduled run that fails or finds no GPU will be written as that, and the claim waits again for two passes in a row.
- **README**: "What it does not do" counts the five GPU runs that served the model, by card and outcome, and says no weekly GPU result is claimed until a scheduled run passes (next 2026-11-08); it still said one run, on the A10G, with no L4 run passed. "What it costs" gives the 2026-11-01 runs' cost too.

### Fixed

- **The GPU run's apply had no time to stop on ubuntu-26.04** (`gpu.yml`, ADR 5). Its `timeout -s INT -k 3m 30m` is uutils coreutils 0.10.0 on that image, which sends the SIGKILL a fraction of a second after the SIGINT, so an apply that reached 30 minutes would have been killed before Terraform wrote its state and released the lock; run 43073469566 measured it on the runner. The apply now runs under the new `scripts/interrupt-after.py 30m 3m`, which waits the 3 minutes, and the new `tests/interrupt-after.sh`, in the lint job with nine plants in `tests/interrupt-after-plants.tsv`, holds it to that and fails on any `timeout` given `-s` or `-k` in a workflow or a script. No apply has reached 30 minutes since the interrupt was added: 11 to 13 minutes in the six runs that served the model. Its first run on a GPU, the scheduled 43708005487 on 2026-11-15, applied in 12 minutes, so the interrupt was not reached there.
- **The README, `SECURITY.md` and `AGENTS.md` claimed more than the image check showed**: they said the test fails if the cluster runs any image `images.lock` does not name, while it read the default namespace alone. They now say what is compared on kind (every namespace) and on EKS (the default namespace; EKS's own pods in `kube-system` and the device plugin are not).
- **When the E2E workflow runs**: the README, `e2e.yml`, a comment in `gpu.yml`, the Terraform tests and `AGENTS.md` said "every push"; they now say every push to main, every pull request to main, and every day, which is what `e2e.yml` runs on. ADR 5 has a dated correction; released CHANGELOG entries stay as written.
- **"What it costs" times the planted breaks again**: eight now, about fifteen minutes on a runner (run 41579374652), where it said thirteen for six.
- **The Quickstart names python3**, which `tests/e2e.sh`, `scripts/run-load.sh` and `tests/failure-modes.sh` run on the host.
- **"With nothing random in it"**: the simulator's latency parameters are fixed and carry no jitter, but it runs in `random` mode with no seed, so each answer's text and its length, 1 to 24 tokens, are drawn at random, and the prompts of later turns differ by those answers from route to route and run to run. The README says which is which; ADR 1 and ADR 3 have dated corrections, and `loadgen/loadgen.py`'s docstring no longer calls the conversations the same. The mode is unchanged.
- **The README called an issue merged**: llm-d/llm-d-router#3326 is the issue that asked for the endpoint health filter; the change is pull request #3328, merged on 2026-10-23. The sentence now links both, as `deploy/router-health-filter.yaml` already did.
- **ADR 5's zones**: a dated correction. The reservation has no limit of four zones; `zones()` in `scripts/eks.sh` takes every zone that offers both instance types except `use1-az3`, and the runs tried five.

## [1.3.0] - 2026-11-01

### Changed

- **The GPU run judges its time at the 90th percentile, at most 0.6 of round-robin's** (ADR 5, 2026-11-01); kind keeps the median at 0.6. The first scheduled run, 41298441298, got an L4 and failed only kind's median check, 0.61 and 0.67, with every request answered and 81% of prompt tokens in cache against 44% and 41%. On a GPU four replicas share, the router's median is the card's step (205 to 213 ms on the L4); the tail is where a miss lands. Working routers measured 0.21 to 0.45 at the 90th percentile, a router planted to pick at random 0.99 (41319020421, which failed both checks). An interim threshold of 0.8 on the median, set the same morning, sat 0.07 from both and was replaced before any scheduled run used it. The hit-rate check is unchanged. First live run under the rule: 41328394855, on the A10G fallback, 0.26 and 0.19.
- `tests/e2e.sh` takes `RATIO_PERCENTILE` (50 by default) and `JUDGE_ONLY=1`, which judges results already saved and runs nothing.

### Added

- **The GPU run's thresholds tested on every push**: `tests/gpu-judge.sh` replays four GPU runs' saved results (`tests/fixtures/gpu/`) through the judgement with the values it reads from `gpu.yml`; the three working routers must pass, the random-picking one must fail, on time alone too. Three plants (`tests/gpu-judge-plants.tsv`).
- **A planted break for the GPU run itself**: a dispatch with `plant: random-picker` layers `tests/gpu-plants/random-picker-values.yaml` over the router's values, kind's random-picker plant; run 41319020421 failed as it must.

## [1.2.0] - 2026-10-30

### Added

- **The comparison on a GPU** (`.github/workflows/gpu.yml`, ADR 5): the same router, values, load, round-robin Service and thresholds as the kind run, on Amazon EKS, in front of four vLLM v0.32.0 replicas of Qwen2.5-1.5B-Instruct that share one NVIDIA L4 (g6.xlarge) by the device plugin's time-slicing, and what a million output tokens cost on each route at the on-demand price. Weekly on Sunday behind `AWS_VALIDATION_ENABLED`, and by hand. First passed by hand on 2026-10-30, run 41089439304, on the A10G fallback (no L4 in any zone): the router's median time to first token after the first turn 0.50 and 0.42 of round-robin's, 81% of prompt tokens in cache against 42 to 44%, $0.84 a million output tokens against $1.23.
- **A preflight before anything is billed**: the creation role's trust, the account's GPU quota against what already runs, the prices from the AWS Price List API, refused launches from CloudTrail, any reservation or instance of the project still alive, and the most the run could cost if every billed job ran to its timeout, refused above $1.50 (`scripts/eks.sh`).
- **Capacity first**: one L4 reserved (a targeted On-Demand Capacity Reservation that ends by itself) before anything else is made, tried in every zone that offers both instance types, round after round for fifteen minutes; with none, the run makes nothing and stops. The cluster and both node groups come from one apply, the GPU node into the reservation.
- **A teardown that holds when a run breaks**: each apply interrupted before its step's timeout, a stale state lock removed, node groups deleted through the CLI when a destroy fails, the reservation cancelled, a residue check over this run and every earlier one, a sweep of earlier runs' states and orphans, and the cost from each instance's launch and termination and the reservation's start, failed above $1.50.
- **An A10G when no zone has an L4**: the reservation's rounds ask every zone for a g6.xlarge first and then for a g5.xlarge, and the run names the card it ran on, `NVIDIA L4 (g6.xlarge)` or `NVIDIA A10G (g5.xlarge), fallback: no L4 in any zone`, from `nvidia-smi` and the node's instance type, never mixing the two in one row. `tests/gpu-card.sh` and its three plants (`tests/gpu-card-plants.tsv`) run on every push.
- **The model's weights pinned file by file**: a commit of its Hugging Face repository and the sha256 of every file the server reads, checked in each pod before vLLM starts (`deploy/gpu/model-server.yaml`).
- **The GPU run's Terraform** (`eks/`), checked on a plan against a mocked AWS provider on every push, its tests shown five breaks (`eks/tests/plants.tsv`).
- **ADR 5**: the same comparison on one L4, shared by four vLLM replicas.

### Changed

- `scripts/run-load.sh` adds the prompt and output tokens the model servers counted, and reads every metric by its exact name (vLLM also exports `vllm:prompt_tokens_cached_total`).
- `scripts/up.sh` takes `USE_KIND=0` for a cluster it did not make, `MODEL_SERVERS` and `MODEL_SERVER_WORKLOAD` for other model servers, and `ROLLOUT_TIMEOUT`; it restarts the model servers only when they existed before, since new ones have served nothing.
- `tests/e2e.sh` takes `MODEL`, the model the servers serve.

### Fixed

- **A test piped into `tee` now fails its step.** GitHub runs a step with no `shell` as `bash -e`, without `pipefail`, so `./tests/e2e.sh | tee -a "$GITHUB_STEP_SUMMARY"` took `tee`'s exit status: a failed comparison, a failed scenario or a missed plant would have left the job green. Every workflow now runs its steps as `bash` with `pipefail`. No run on main had hidden a failure: none of the last eight E2E and Failure modes runs on main printed a FAIL, MISSED or STALE line.

## [1.1.0] - 2026-10-30

### Added

- **What a failing replica does to each route**: `tests/failure-modes.sh` fails one replica of four three ways (a sick replica that answers every completion with an instant error while its health endpoint is fine, an unreachable one that stays Ready, a crashed one) and sends an open-loop probe through the router and through round-robin. It records the numbers and fails only when a scenario did not happen as designed, which round-robin witnesses; its checks are shown their breaks in `tests/failure-plants.tsv`. Weekly, in its own workflow.
- **The open-loop probe** `loadgen/probe.py`: new single-turn requests on a fixed schedule, so a fast failure cannot speed up the arrivals.
- **The router with llm-d's endpoint-health-filter**, from llm-d's main build pinned by digest (`deploy/router-health-filter.yaml`, `EPP_MAIN_IMAGE` in `images.lock`), beside the release in the failure scenarios: no release carries the filter yet. `scripts/up.sh` takes `ROUTER_EXTRA_VALUES` for a values file layered over the router's.
- **ADR 4**: failure modes are recorded, not gated.
- `tests/plant-violations.py` takes `PLANTS` for a table other than `tests/plants.tsv`.

## [1.0.0] - 2026-10-30

### Added

- **The comparison**: the llm-d router (llm-d-router-standalone v1.0.0, optimized-baseline plugins) against a plain round-robin Service, in front of the same four simulated model servers (llm-d-inference-sim v1.0.0, prefix KV cache on), under the same multi-turn load, on kind, every push and every day.
- **The load generator**: conversations that resend their history, streamed, timed at the first content token; a stream cut before `[DONE]` is a failure.
- **The checks** in `tests/e2e.sh`, each shown the break it exists for in `tests/plants.tsv`.
- **What runs is what is pinned**: the test fails if any image in the cluster is not one `images.lock` names by digest, the Envoy the router chart brings by default included, which `deploy/router-values.yaml` pins.
- **Three decision records**: the simulator before the GPU, the plain Service as baseline, the load and how it is measured.

[1.4.0]: https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/releases/tag/v1.4.0
[1.3.0]: https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/releases/tag/v1.3.0
[1.2.0]: https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/releases/tag/v1.2.0
[1.1.0]: https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/releases/tag/v1.1.0
[1.0.0]: https://github.com/heyvaldemar/kubernetes-llm-inference-gateway/releases/tag/v1.0.0
