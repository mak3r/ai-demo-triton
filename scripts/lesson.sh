#!/usr/bin/env bash
# make lesson L=n. Lesson 1 is a guided tour of a running Triton server; 2 and 3 run Act 2
# and the sweep. DEMO_AUTO=1 skips the pauses.
source "$(dirname "$0")/lib.sh"
require_cmds kubectl jq curl
use_kubeconfig

tour() {
  title "Lesson 1: Triton in three minutes"
  [[ "$(kubectl get sts triton -n "$NS" -o jsonpath='{.status.readyReplicas}' 2>/dev/null)" == 1 ]] || deploy_server
  triton_start
  set_batching off >/dev/null   # start from the file's config: batching off

  title "1. The model repository: a folder per model, a folder per version"
  kubectl exec -n "$NS" triton-0 -c triton -- find /models -maxdepth 3 | sort
  say "models/<name>/config.pbtxt describes the model; models/<name>/<version>/model.onnx is the model itself. Triton picks the backend (here ONNX Runtime) from the config. trt-cache holds the TensorRT engine built from the ONNX file at load time."
  pause

  title "2. The config Triton is actually using"
  triton_api GET /v2/models/resnet50/config | jq '{name, backend, max_batch_size, input: [.input[] | {name, data_type, dims}], output: [.output[] | {name, data_type, dims}], instance_group: [.instance_group[] | {count, kind, gpus}], accelerator: [.optimization.execution_accelerators.gpu_execution_accelerator[]?.name], dynamic_batching}'
  say "We wrote name, backend, max_batch_size, instance_group and the TensorRT accelerator. Triton auto-completed the inputs and outputs from the ONNX file. instance_group = how many copies of the model run, on which device. max_batch_size 1 means no batching: lesson 2 turns it on."
  pause

  title "3. Three ports, one server"
  say "8000 HTTP and 8001 gRPC speak the same KServe v2 inference protocol; 8002 serves Prometheus metrics."
  triton_api GET /v2 | jq -c '{name, version, extensions}'
  triton_api GET /v2/models/resnet50 | jq -c '{name, versions, platform, inputs: [.inputs[].name], outputs: [.outputs[].name]}'
  pause

  title "4. Send it work, then read its statistics"
  log "running perf_analyzer for a few seconds (1 client, concurrency 1)"
  run_clients tour 1 1 3000 | grep -E 'Throughput|Avg latency|Inference count|Execution count|Avg request latency' | sed 's/^ */  /'
  triton_api GET /v2/models/resnet50/stats | jq -c '.model_stats[0] | {inference_count, execution_count, queue_ns: .inference_stats.queue.ns, compute_infer_ns: .inference_stats.compute_infer.ns}'
  say "inference_count = images served; execution_count = times the model ran. Equal numbers mean every image ran on its own: no batching. Act 2 (make lesson L=2) changes that."
  kubectl delete job clients-tour -n "$NS" --ignore-not-found >/dev/null
}

case "${LESSON:-}" in
  1) tour ;;
  2) exec "$DEMO_DIR/scripts/act2.sh" run ;;
  3) exec "$DEMO_DIR/scripts/sweep.sh" ;;
  *) die "usage: make lesson L=1|2|3 (see docs/lessons/)" ;;
esac
