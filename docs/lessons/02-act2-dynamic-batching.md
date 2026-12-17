# Lesson 2, Act 2: four clients, one Triton server (dynamic batching)

> **Status: verified on AWS (L4, RKE2 v1.37.3, driver 595) and on the laptop (RTX 4060 8 GB, k3s v1.37.3, driver 580), with Triton 26.11, on 2026-12-17.**

**Video** ~3 min · **Lab** ~10 min · `make act2`

## Story
Act 1 gave each of four clients its own server and its own copy of the model on a time-sliced GPU.
It used about 4× the memory and gained little throughput. Act 2 keeps **the same four clients and the
same model**, and serves them from **one** server with **one** copy. That server **batches** requests.
Record this video as "what changed since Act 1".

## Learning objectives
- Explain how dynamic batching trades a small, deliberate wait for fuller GPU work
- Read the two batching knobs: `max_queue_delay_microseconds` and `preferred_batch_size`
- Show why batch size is limited by how many requests are in flight
- Recognize that the **backend** has to handle changing batch sizes well

## Video

### What changed since Act 1
| | Act 1 | Act 2 |
|---|---|---|
| Servers | 4 Triton pods, one per client | **1** Triton pod |
| Model copies in GPU memory | 4 | **1** |
| GPU sharing | time-slicing ×4 | none (1 pod, the whole GPU) |
| Batching | none (each server only ever saw one request) | **dynamic batching** |
| Backend | ONNX Runtime, CUDA provider | ONNX Runtime, **TensorRT** provider (see "The surprise") |
| Clients, model, measurements | 4 × perf_analyzer, ResNet-50, DCGM | **the same** |

### Architecture
```mermaid
flowchart LR
  subgraph clients["The same 4 clients as Act 1"]
    c1["client 1"]; c2["client 2"]; c3["client 3"]; c4["client 4"]
  end
  c1 & c2 & c3 & c4 --> q["Triton request queue"]
  subgraph triton["1 Triton server, 1 whole GPU"]
    q -- "dynamic batcher<br/>waits ≤ max_queue_delay<br/>to form a batch" --> m["ResNet-50<br/>ONE copy (TensorRT)"]
  end
  triton --> g["Grafana: GPU util + memory (DCGM)<br/>+ Triton queue time, batch size"]
```

### Talk track
1. **(0:00)** Recap Act 1 in one sentence: "Four copies, four times the memory, about one GPU's worth of work."
2. **(0:20)** Show what changed in the diagram: one server, one model copy, a queue, and the dynamic batcher.
3. **(0:50)** The intuition: "A GPU handles 4 images at once in about the time of 1." Running
   fixed batches on the L4 shows this: batch 1 takes 1.8 ms and batch 4 takes 2.2 ms.
4. **(1:20)** Reveal the table. Throughput is up 1.7× over Act 1, memory is down to a quarter, and
   latency is **lower**.
5. **(1:50) The ceiling:** the average batch is only about 2. Each client waits for its answer, so no more
   than 4 requests are ever in the queue. "Batching needs concurrency." Tease lesson 3.
6. **(2:20) The trade-off:** a batcher that waits 20 ms for one client makes every request 20 ms slower.
   The delay is latency you add on purpose.
7. **(2:45)** "LLMs batch differently: *continuous* batching." → vLLM.

## Lab
```bash
make act2              # DEMO_AUTO=1 skips the pauses
make grafana           # (optional, 2nd terminal) Explore: rate(nv_inference_count[30s]) / rate(nv_inference_exec_count[30s])
make act2-report       # print the tables again
ACCEL=cuda make act2   # optional: the same phases on Act 1's backend, to show the surprise
```
Starting Act 2 removes Act 1's servers and turns time-slicing off. Act 1's results stay in
ai-demo-gpu-operator's `results/`. Between phases, the model is reloaded with a new config through
Triton's API (`POST /v2/repository/models/resnet50/load`), which takes about a second and needs no pod restart.

| Phase | Clients | Config | Question |
|-------|---------|--------|----------|
| off | 4 | `max_batch_size: 1` | What does consolidating alone do? |
| on | 4 | delay 500 µs, preferred [4, 8] | What does batching add? |
| small | 4 | delay 0, preferred [1, 2] | Does a batcher that never waits help? |
| on1 | 1 | delay 500 µs, preferred [4, 8] | What does the delay cost when nobody shares a batch? |
| wait1 | 1 | delay 20 ms, preferred [8] | What does waiting too long cost? |

## Reference results (AWS L4, ResNet-50 ONNX FP32, TensorRT provider)
| Phase | img/s | p50 ms | p95 ms | avg batch | queue µs | GPU memory MiB |
|-------|------:|-------:|-------:|----------:|---------:|---------------:|
| off: 4 clients, no batching | 514.0 | 7.75 | 7.94 | 1.00 | 5206 | 546 |
| **on: 4 clients, batching** | **865.1** | **4.50** | **5.19** | **1.99** | 1546 | 546 |
| small: never waits | 507.0 | 7.87 | 8.07 | 1.00 | 5264 | 546 |
| on1: 1 client, waits ≤ 0.5 ms | 325.3 | 3.03 | 3.20 | 1.00 | 591 | 546 |
| wait1: 1 client, waits ≤ 20 ms | 43.9 | 22.76 | 22.99 | 1.00 | 20126 | 546 |

**Act 1 vs Act 2** (the same 4 clients):

| | Act 1: 4 servers | Act 2: 1 server | Act 2 / Act 1 |
|---|---:|---:|---:|
| Model copies | 4 | 1 | |
| Total throughput (img/s) | 499.5 | 865.1 | **1.73×** |
| p50 latency (ms) | 7.72 | 4.50 | 0.58× |
| p95 latency (ms) | 10.76 | 5.19 | 0.48× |
| GPU memory (MiB) | 2135 | 546 | **0.26×** |

**Laptop, RTX 4060 Laptop GPU (8 GB)**, same workload and backend:

| Phase | img/s | p50 ms | p95 ms | avg batch | GPU memory MiB |
|-------|------:|-------:|-------:|----------:|---------------:|
| off | 522.8 | 7.64 | 7.75 | 1.00 | 471 |
| **on** | **652.2** | **6.21** | **6.32** | **2.00** | 471 |
| small | 515.1 | 7.77 | 7.87 | 1.00 | 471 |
| on1 | 309.9 | 3.18 | 3.72 | 1.00 | 471 |
| wait1 | 42.4 | 23.55 | 24.16 | 1.00 | 471 |

| Laptop | Act 1: 4 servers | Act 2: 1 server | Act 2 / Act 1 |
|---|---:|---:|---:|
| Total throughput (img/s) | 344.3 | 652.2 | **1.89×** |
| p50 latency (ms) | 11.97 | 6.21 | 0.52× |
| GPU memory (MiB) | 1783 | 471 | **0.26×** |

Both GPUs show the same shape: about 1.7–1.9× Act 1's throughput, about half the latency, and a quarter of the memory.
On the laptop, batching adds less on top of "off" (1.25× vs 1.68× on the L4): a batch of 2 costs the smaller
GPU more compute time (2.9 ms vs 1.9 ms).

**Headlines for the video:**
- **Consolidation alone matches Act 1.** One server with batching off (514 img/s) does as well as four
  servers (499.5), with a quarter of the memory.
- **Batching adds 1.7× on top of that,** and every client gets *faster*.
- **"Too small" is the same as off.** A batcher that never waits (delay 0) rarely finds a second request
  in the queue: average batch 1.00.
- **Waiting costs latency.** With one client, a 20 ms delay turns 3 ms requests into 23 ms requests,
  and throughput falls to 44 img/s.

## The surprise: the backend matters (record this as its own short video)
The first run used Act 1's backend, ONNX Runtime with its CUDA provider. Turning batching on **cut**
throughput instead of raising it. In the first measurement it dropped to 32 img/s. With
`ACCEL=cuda make act2` on the same L4:

| CUDA provider | L4 img/s | L4 p95 ms | RTX 4060 img/s | RTX 4060 p95 ms |
|---|---:|---:|---:|---:|
| off | 461.9 | 9.65 | 339.3 | 11.78 |
| on (batching) | **182.8** | **123.13** | **44.4** | **91.97** |

Triton's per-batch-size statistics (`GET /v2/models/resnet50/stats`, `batch_stats`) showed why. Runs at
the same batch size as the one before took about 3.6 ms. **Every change of batch size cost about 60 ms.**
The CUDA provider runs an exhaustive cuDNN algorithm search for each new input shape, and only
remembers the last shape. A dynamic batcher changes the batch size constantly. Act 1 never hit this,
because each of its servers only ever saw batches of 1. Warming up every batch size at load time did
not help.

**The fix:** ONNX Runtime's **TensorRT** provider builds an engine once at load time (about 15 s on the L4,
then cached) for a *range* of batch sizes (`trt_profile_min/opt/max_shapes`, 1 to 8). With the same four
clients and mixed batch sizes it served 869 img/s instead of 32. The teaching point: an optimization in one
layer (the server's batcher) can collide with a default in another (the backend's autotuner). Measure
everything.

## A hidden default: "batching off" wasn't off
With `max_batch_size: 8` and no `dynamic_batching` block, Triton's ONNX auto-complete **adds** a dynamic
batcher (`max_queue_delay_microseconds: 0`, `preferred_batch_size: [8]`). Read the live config with
`GET /v2/models/resnet50/config`, not the file you wrote. To really turn batching off, set
`max_batch_size: 1`, which is what phase **off** does. Act 1 is unaffected, because each of its servers
had a single client with one request in flight.

## What to observe
- **Avg batch** (inference count ÷ execution count) goes from 1.00 to about 2 with batching on. It never
  approaches the preferred 4 or 8, because 4 clients waiting for answers can't fill a queue.
- **Queue time** goes *down* with batching on (5.2 ms → 1.5 ms). Requests stop queuing behind each other
  one at a time.
- **GPU memory** stays at one model copy (about 546 MiB) in every phase.

## Knowledge check
1. Why did one server with batching **off** match Act 1's four servers?
2. Four clients each send one request and wait. What is the largest batch the server can ever form?
3. When does a longer `max_queue_delay_microseconds` hurt instead of help?
4. Why did dynamic batching make the CUDA provider slower?

<details><summary>Answers</summary>

1. The four time-sliced servers were taking turns on the GPU anyway. One server running requests
   back to back does the same work without context switches or extra model copies.
2. Four. In practice it averaged about 2, because the clients drift out of step.
3. When traffic is light: no other requests arrive during the wait, so every request just gets slower
   (1 client: 3 ms → 23 ms).
4. It re-runs cuDNN's algorithm search (about 60 ms) every time the batch size changes, and a dynamic
   batcher changes it constantly.
</details>

## Reset
`make act2-clean` removes the client jobs. The server stays for lesson 3. The server is left with the
"good" batching config.
