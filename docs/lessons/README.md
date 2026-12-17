# Triton: short trainings

Each lesson stands alone and has the same parts:

- **Video (2–4 min):** an architecture diagram and a talk track, recorded once.
- **Lab (5–15 min):** one command with narrated pauses: `make lesson L=<n>`.
- **What to observe**, a **knowledge check** (answers folded), and **reset** steps.

Run `make install` first. Lesson 2 compares against Act 1, so run `make act1` in
[ai-demo-gpu-operator](https://github.com/mak3r/ai-demo-gpu-operator) on the same target beforehand.

| # | Lesson | Video | Lab | Command |
|---|--------|-------|-----|---------|
| ← | **Act 1: four clients, one GPU**, in [ai-demo-gpu-operator](https://github.com/mak3r/ai-demo-gpu-operator/blob/main/docs/lessons/06-act1-four-clients-one-gpu.md) | 3 min | 15 min | `make act1` (there) |
| 1 | [Triton in three minutes](01-triton-in-three-minutes.md) | 3 min | 5 min | `make lesson L=1` |
| 2 | [Act 2: four clients, one Triton server](02-act2-dynamic-batching.md) | 3 min | 10 min | `make act2` |
| 3 | [Finding the knee: a concurrency sweep](03-finding-the-knee.md) | 3 min | 10 min | `make sweep` |
| → | **LLMs batch differently: continuous batching**, in ai-demo-vllm | | | *(planned)* |

**Acts 1 and 2** are a pair: the same 4 clients, the same model, the same measurements. Record the
Act 2 video as "what changed since Act 1".

## Recording tips
- Every diagram is Mermaid. GitHub renders it, or paste it into https://mermaid.live to export a PNG
  or SVG for slides.
- Keep a terminal and Grafana (`make grafana`) side by side. In Explore, try
  `rate(nv_inference_count[30s]) / rate(nv_inference_exec_count[30s])` to watch the batch size live.
- Run each lab once before recording (`DEMO_AUTO=1`) so the images are cached and nothing waits.
- Both targets work. The laptop (RTX 4060, 8 GB) shows the same behavior as AWS (L4, 24 GB) at
  different scale.
