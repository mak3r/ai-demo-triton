# Lesson 1: Triton in three minutes

> **Status: verified on AWS (L4) and the laptop (RTX 4060) on 2026-12-17.** One client, no batching: ≈ 397 img/s (L4), ≈ 386 img/s (RTX 4060). Inference count = execution count on both.

**Video** ~3 min · **Lab** ~5 min · `make lesson L=1`

## Story
Act 1 used Triton without explaining it: four servers, batching off. Before Act 2 changes how it
serves, look inside one server. What does Triton need to serve a model, and what can you ask it?

## Learning objectives
- Describe a Triton **model repository** and the role of `config.pbtxt`
- Name Triton's three endpoints and what each is for
- Read Triton's per-model statistics and tell whether requests are being batched

## Video

### Architecture
```mermaid
flowchart LR
  subgraph repo["Model repository (/models)"]
    cfg["resnet50/config.pbtxt<br/>name, backend, max_batch_size,<br/>instance_group, (dynamic_batching)"]
    v1["resnet50/1/model.onnx"]
  end
  repo --> core
  subgraph server["tritonserver"]
    core["scheduler + batcher"] --> be["backend:<br/>ONNX Runtime (CUDA)"]
  end
  be --> gpu["GPU"]
  cl["clients"] -- "HTTP :8000 / gRPC :8001<br/>KServe v2 protocol" --> core
  server -- ":8002 Prometheus metrics" --> mon["Prometheus"]
  op["operator / CI"] -- "model repository API<br/>load / unload with a new config" --> core
```

### Talk track
1. **(0:00)** "Triton is a model server. It does not train anything. It loads models and answers
   inference requests for many frameworks: ONNX, TensorRT, PyTorch, Python, and LLM backends."
2. **(0:30) The model repository:** a folder per model and a numbered folder per version. Put the model
   file in the version folder, and describe it in `config.pbtxt`.
3. **(1:00) The config:** we wrote the name, the backend, `max_batch_size`, `instance_group`, and an
   `optimization` block that runs the model through TensorRT (lesson 2 explains why). Triton filled in the
   inputs and outputs from the ONNX file. `instance_group` says how many copies of the model run, and where.
4. **(1:40) Three ports:** HTTP and gRPC for inference (the same KServe v2 protocol that KServe and
   other servers use), and a metrics port for Prometheus.
5. **(2:10) Statistics:** `inference_count` counts images and `execution_count` counts model runs.
   "Right now they are equal: every image runs alone. Act 2 makes them differ."

## Lab
```bash
make lesson L=1          # DEMO_AUTO=1 skips the pauses
```
The steps:
1. List the model repository inside the pod.
2. Get the live config: `GET /v2/models/resnet50/config`.
3. Get server and model metadata: `GET /v2` and `GET /v2/models/resnet50`.
4. Run `perf_analyzer` for a few seconds, then read `GET /v2/models/resnet50/stats`.

To explore by hand:
```bash
kubectl port-forward -n triton svc/triton 8000 8002 &
curl -s localhost:8000/v2/models/resnet50/config | jq
curl -s localhost:8002/metrics | grep ^nv_inference
```

## What to observe
- The config you wrote is shorter than the config Triton uses. Auto-complete fills in the rest.
- With batching off (`max_batch_size: 1`), `inference_count == execution_count`.
- The metrics port exposes the same counters for Prometheus (`nv_inference_count`,
  `nv_inference_exec_count`, `nv_inference_queue_duration_us`, ...).

## Knowledge check
1. Where does Triton look for version 1 of a model named `resnet50`?
2. Which endpoint would a Prometheus server scrape?
3. `inference_count` is 1000 and `execution_count` is 250. What was the average batch size?

<details><summary>Answers</summary>

1. `<model-repository>/resnet50/1/` (for ONNX, `model.onnx` in that folder).
2. The metrics port, 8002 (`/metrics`).
3. 4 images per execution.
</details>

## Reset
Nothing to reset. The server stays running for lessons 2 and 3.
