# Lesson 3: Finding the knee (a concurrency sweep)

> **Status: verified on AWS (L4) and the laptop (RTX 4060) on 2026-12-17.**

**Video** ~3 min · **Lab** ~10 min · `make sweep`

## Story
In Act 2, batching was capped at about 2 per batch, because four clients each waited for their answer.
Real services don't have exactly four polite clients. How does the same server behave as more and more
requests are in flight? Where does adding load stop adding throughput?

## Learning objectives
- Draw the throughput–latency curve with `perf_analyzer --concurrency-range`
- Find the "knee": the point where throughput levels off and latency keeps climbing
- Explain why batching moves the knee higher

## Video

### Architecture
```mermaid
flowchart LR
  pa["perf_analyzer<br/>concurrency 1 → 16"] -- "N requests in flight" --> q["queue"]
  subgraph triton["1 Triton server, 1 GPU"]
    q -- "batching off: 1 at a time<br/>batching on: up to 8 at once" --> m["ResNet-50 (TensorRT)"]
  end
```

### Talk track
1. **(0:00)** "Batch size is limited by concurrency. So let's turn concurrency up."
2. **(0:30)** Batching **off**: throughput is flat at about 505 img/s from concurrency 4 upward, and p95
   grows in a straight line (8 → 33 ms). Every extra request just waits its turn.
3. **(1:20)** Batching **on**: throughput keeps climbing to about 1,260 img/s, 2.5× the off curve, and
   p95 at concurrency 16 is half of what it is with batching off.
4. **(2:00)** The knee is around concurrency 10–13. Past it, throughput barely moves (1,261 → 1,263)
   while p95 keeps rising. "Pick your settings at the knee for your latency budget."
5. **(2:40)** Tease: "With LLMs, every token is a step, and requests join and leave the batch between
   steps. That's continuous batching." → vLLM.

## Lab
```bash
make sweep          # batching off, then on; prints the table, writes results/sweep-<target>.csv
```
`SWEEP_RANGE` (default `1:16:3`) and `SWEEP_MEASURE_MS` are in `config.env`.

## Reference results (AWS L4, ResNet-50, TensorRT)
| In flight | off: img/s | off: p95 ms | on: img/s | on: p95 ms |
|----------:|-----------:|------------:|----------:|-----------:|
| 1 | 400.2 | 2.62 | 325.9 | 3.20 |
| 4 | 510.5 | 8.11 | 874.2 | 5.22 |
| 7 | 506.1 | 14.48 | 1071.5 | 8.82 |
| 10 | 507.7 | 20.39 | 1190.8 | 11.47 |
| 13 | 506.9 | 26.28 | 1260.9 | 13.73 |
| 16 | 505.0 | 32.80 | **1263.0** | 16.41 |

Laptop, RTX 4060 Laptop GPU (8 GB):

| In flight | off: img/s | off: p95 ms | on: img/s | on: p95 ms |
|----------:|-----------:|------------:|----------:|-----------:|
| 1 | 380.7 | 3.08 | 333.0 | 3.29 |
| 4 | 516.8 | 7.87 | 644.2 | 6.42 |
| 7 | 514.7 | 13.72 | 745.7 | 12.99 |
| 10 | 511.1 | 19.75 | 775.5 | 16.80 |
| 13 | 508.1 | 26.00 | 779.1 | 23.30 |
| 16 | 506.2 | 31.94 | **779.3** | 22.13 |

The smaller GPU fills sooner. Its knee is around 7–10 in flight, at about 1.5× the off curve, against
2.5× on the L4. **Batching's payoff depends on how much idle width the GPU has.**

## What to observe
- **At concurrency 1, batching costs a little** (400 vs 326 img/s): the 500 µs wait buys nothing when
  there's nobody to batch with.
- **Batching off saturates at concurrency 4.** After that, more load only adds latency.
- **Batching on raises the ceiling 2.5×,** and lowers tail latency at the same load.

## Knowledge check
1. Why is the batching-off curve flat after concurrency 4?
2. Where would you set the load (and an autoscaler's target) for a p95 budget of 12 ms?

<details><summary>Answers</summary>

1. The GPU is already running one image at a time back to back. More requests can only queue.
2. Around concurrency 10 with batching on: about 1,190 img/s at p95 11.5 ms. With batching off you
   would get about 505 img/s at that load, with p95 above 20 ms.
</details>

## Reset
Nothing to reset. The server is left with the "good" batching config.
