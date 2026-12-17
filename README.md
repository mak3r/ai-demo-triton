# ai-demo-triton

Learn and teach **NVIDIA Triton Inference Server**: how one server serves many clients, and how
**dynamic batching** turns many small requests into work that fills a GPU. It runs on **SUSE RKE2 +
SLES 16** (AWS g6.xlarge, NVIDIA L4) or **k3s on openSUSE Tumbleweed** (RTX 4060 laptop).

Part of the [ai-demo-platform](https://github.com/mak3r/ai-demo-platform) series. It continues
from [ai-demo-gpu-operator](https://github.com/mak3r/ai-demo-gpu-operator)'s **Act 1** (four clients,
four servers, one time-sliced GPU). This repo is **Act 2**: the same four clients and the same model,
served by **one** Triton server.

## What you'll learn
- Triton's model repository, `config.pbtxt`, and its HTTP / gRPC / metrics endpoints
- Changing a model's config live through the model repository API (`--model-control-mode=explicit`)
- **Dynamic batching:** `max_queue_delay_microseconds`, `preferred_batch_size`, and what they cost
- Measuring with `perf_analyzer`: throughput, p50/p95 latency, server queue vs compute time, and
  average batch size (inference count ÷ execution count)
- Finding the throughput–latency "knee" with a concurrency sweep

## Short trainings
| # | Lesson | Video | Lab | Command |
|---|--------|-------|-----|---------|
| 1 | [Triton in three minutes](docs/lessons/01-triton-in-three-minutes.md) | 3 min | 5 min | `make lesson L=1` |
| 2 | [Act 2: four clients, one Triton server](docs/lessons/02-act2-dynamic-batching.md) | 3 min | 10 min | `make act2` |
| 3 | [Finding the knee: a concurrency sweep](docs/lessons/03-finding-the-knee.md) | 3 min | 10 min | `make sweep` |

See [docs/lessons/](docs/lessons/README.md) for the format and recording tips.

## Time and cost
| Target | Setup | Labs | Cost |
|--------|-------|------|------|
| AWS g6.xlarge | ~15 min cluster + ~8 min operator + ~15 min first image pull | ~30 min | ~$0.85/h while running (auto-poweroff after `TTL_HOURS`) |
| Laptop | ~3 min k3s + ~5 min operator + ~20 min first image pull | ~30 min | free |

## Prerequisites
See the platform's [Prerequisites](https://github.com/mak3r/ai-demo-platform#prerequisites). Check
them with `make prereqs` (add `TARGET=laptop` for the laptop).

## Run it
```bash
git clone git@github.com:mak3r/ai-demo-triton.git && cd ai-demo-triton
make platform                    # fetches ai-demo-platform at PLATFORM_REF into .platform/
cp .platform/.env.example .env   # fill in SCC_REGCODE, AWS_PROFILE, ...
make all                         # prereqs, cluster, monitoring + GPU Operator (if missing), Triton, tests
make lesson L=1                  # the tour
make act2                        # Act 2 (DEMO_AUTO=1 for no pauses)
make sweep                       # lesson 3
make clean                       # remove Triton and destroy the cluster
```
Laptop: add `TARGET=laptop` to each command, or put it in `.env`.

**For the Act 1 vs Act 2 table**, run `make act1` in ai-demo-gpu-operator first, on the same target. Act 2
reads `../ai-demo-gpu-operator/results/act1-<target>.csv` (`ACT1_RESULTS_DIR` in `config.env`).
Starting Act 2 removes Act 1's servers and turns time-slicing off, because Act 2 uses one whole GPU.

The cluster is shared with the other demos (`CLUSTER_NAME=aidemo`). `make uninstall` removes only the
Triton namespace. The GPU Operator and monitoring stay for the next demo.

| Target | Does |
|--------|------|
| `make install` | kube-prometheus-stack and the GPU Operator if they are missing, then one Triton server (StatefulSet `triton` in namespace `triton`) |
| `make test` | server and model ready, live config reload, perf_analyzer run, batches > 1 under load, metrics served and scraped by Prometheus |
| `make act2` / `act2-report` | the four Act 2 phases, then the results tables |
| `make sweep` | concurrency sweep with batching off and on |

## Architecture
```mermaid
flowchart LR
  subgraph clients["Job: N perf_analyzer clients"]
    c1["client 1"]; c2["client 2"]; c3["client 3"]; c4["client 4"]
  end
  subgraph triton["StatefulSet triton (1 pod, 1 whole GPU)"]
    q["request queue"] -- "dynamic batcher" --> m["ResNet-50 (ONNX Runtime)<br/>one copy"]
  end
  c1 & c2 & c3 & c4 -- "gRPC :8001" --> q
  me["make act2 / lesson / test<br/>(your machine)"] -- "HTTP :8000<br/>load model with new config" --> triton
  triton -- ":8002 metrics" --> p["Prometheus"] --> g["Grafana"]
  dcgm["DCGM exporter<br/>(GPU Operator)"] --> p
```

- **Model:** ResNet-50 v1 ONNX from the ONNX Model Zoo, downloaded by an init container
  (`MODEL_URL`). FP32, batch dimension up to `MAX_BATCH_SIZE` (8).
- **Server:** `nvcr.io/nvidia/tritonserver:<TRITON_VERSION>-py3` with `--model-control-mode=explicit`.
  It starts with batching off (`manifests/model-config.yaml`). Each phase reloads the model with a
  new config through `POST /v2/repository/models/resnet50/load`.
- **Clients:** `perf_analyzer` from the `-py3-sdk` image, in a Kubernetes Job (`manifests/clients.yaml`).
- **Results:** `results/act2-<target>.csv` and `results/sweep-<target>.csv`, plus raw logs (gitignored).

## Configuration
Settings live in `config.env` (committed) and can be overridden in `.env` or the environment:
`TRITON_VERSION`, `MAX_BATCH_SIZE`, `ACT2_CLIENTS`, `ACT2_MEASURE_MS`, `GOOD_DELAY_US`,
`GOOD_PREFERRED`, `SLOW_DELAY_US`, `SLOW_PREFERRED`, `ACT1_RESULTS_DIR`, `SWEEP_RANGE`,
`SWEEP_MEASURE_MS`.

## License
Apache-2.0
