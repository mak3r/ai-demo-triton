# shellcheck shell=bash
# Common setup for ai-demo-triton scripts.
DEMO_DIR="${DEMO_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
PLATFORM_DIR="${PLATFORM_DIR:-$DEMO_DIR/.platform}"
[[ -f "$PLATFORM_DIR/lib/common.sh" ]] || { echo "platform not found at $PLATFORM_DIR: run 'make platform'" >&2; exit 1; }
export DEMO_DIR PLATFORM_DIR
# shellcheck source=/dev/null
source "$PLATFORM_DIR/lib/common.sh"
load_config

export GPU_NS=gpu-operator NS=triton
: "${TRITON_VERSION:=26.11}" "${MAX_BATCH_SIZE:=8}" "${ACT2_CLIENTS:=4}" "${ACT2_MEASURE_MS:=10000}"
: "${MODEL_URL:=https://huggingface.co/onnxmodelzoo/resnet50-v1-12/resolve/main/resnet50-v1-12.onnx}"
export TRITON_VERSION MAX_BATCH_SIZE MODEL_URL
SERVER="triton.$NS.svc:8001"   # gRPC, used by the clients inside the cluster

# Render a manifest with ${VARS} substituted (envsubst without the dependency)
render() { perl -pe 's/\$\{(\w+)\}/exists $ENV{$1} ? $ENV{$1} : $&/ge' "$DEMO_DIR/manifests/$1"; }

say() { printf '%s\n' "$*" | fold -s -w 100; }
title() { printf '\n%s━━━ %s ━━━%s\n' "$C_BLU" "$*" "$C_RST"; }

physical_gpus() {
  kubectl get nodes -o json | jq '[.items[].metadata.labels["nvidia.com/gpu.count"] // "0" | tonumber] | add'
}
allocatable_gpus() {
  kubectl get nodes -o json | jq '[.items[].status.allocatable["nvidia.com/gpu"] // "0" | tonumber] | add'
}
gpu_product() {
  kubectl get nodes -o jsonpath='{.items[0].metadata.labels.nvidia\.com/gpu\.product}' 2>/dev/null | sed 's/-SHARED$//'
}

# ---- port-forwards (Prometheus 19091, Triton HTTP 18000) ---------------------------
# bash 3.2 (macOS) has no associative arrays: one variable per forward, PF_<name>
pf_start() { # name ns target local:remote
  kubectl port-forward -n "$2" "$3" "$4" >/dev/null 2>&1 &
  printf -v "PF_$1" '%s' "$!"
  local port="${4%%:*}" _i
  for _i in $(seq 1 20); do curl -s -o /dev/null "http://localhost:$port/" && return 0; sleep 0.5; done
  return 0
}
pf_stop() { # name
  local var="PF_$1" pid
  pid="${!var:-}"
  if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null || true; fi
  printf -v "$var" '%s' ""
}
trap 'pf_stop prom; pf_stop triton; pf_stop metrics' EXIT

prom_start() {
  local svc; svc="$(kubectl get svc -n monitoring -l app=kube-prometheus-stack-prometheus,self-monitor=true -o name 2>/dev/null | head -1)"
  [[ -n "$svc" ]] || return 1
  pf_start prom monitoring "$svc" 19091:9090
}
prom() { # promql -> one number (1 decimal) or n/a
  curl -fsS --get 'http://localhost:19091/api/v1/query' --data-urlencode "query=$1" 2>/dev/null |
    jq -r '.data.result[0].value[1] // "n/a" | if . == "n/a" then . else (tonumber * 10 | round / 10 | tostring) end' 2>/dev/null || echo n/a
}

triton_start() { pf_start triton "$NS" svc/triton 18000:8000; }
triton_api() { # METHOD path [json-body]
  if [[ $# -ge 3 ]]; then
    curl -fsS -X "$1" "http://localhost:18000$2" -H 'Content-Type: application/json' -d "$3"
  else
    curl -fsS -X "$1" "http://localhost:18000$2"
  fi
}

# Build a model config (JSON form of config.pbtxt). Inputs/outputs are auto-completed
# by the ONNX Runtime backend from the model file.
#   model_config off                              max_batch_size 1: nothing can be batched
#   model_config on <max_queue_delay_us> <preferred,sizes>
# ACCEL=tensorrt (default) runs the model through ONNX Runtime's TensorRT execution provider.
# ACCEL=cuda uses ONNX Runtime's CUDA provider (as in Act 1). It re-tunes cuDNN every time
# the batch size changes (~60 ms on an L4), which defeats dynamic batching: see lesson 2.
model_config() {
  local mbs="$MAX_BATCH_SIZE" base
  [[ "$1" == off ]] && mbs=1
  base=$(jq -cn --argjson mbs "$mbs" \
    '{name:"resnet50", backend:"onnxruntime", max_batch_size:$mbs, instance_group:[{kind:"KIND_GPU", count:1}]}')
  if [[ "${ACCEL:-tensorrt}" == tensorrt ]]; then
    base=$(jq -c --arg max "$MAX_BATCH_SIZE" '. + {optimization:{execution_accelerators:{gpu_execution_accelerator:[{
      name:"tensorrt", parameters:{precision_mode:"FP32", max_workspace_size_bytes:"1073741824",
        trt_engine_cache_enable:"true", trt_engine_cache_path:"/models/trt-cache",
        trt_profile_min_shapes:"data:1x3x224x224", trt_profile_opt_shapes:"data:4x3x224x224",
        trt_profile_max_shapes:("data:" + $max + "x3x224x224")}}]}}}' <<<"$base")
  fi
  if [[ "$1" == off ]]; then
    echo "$base"
  else
    jq -c --argjson d "$2" --arg p "$3" \
      '. + {dynamic_batching:{max_queue_delay_microseconds:$d, preferred_batch_size:($p|split(",")|map(tonumber))}}' <<<"$base"
  fi
}

# Reload resnet50 with a new config through the model repository API (no restart).
set_batching() { # off | on <delay_us> <preferred>
  local cfg desc
  cfg="$(model_config "$@")"
  if [[ "$1" == off ]]; then desc="batching OFF (max_batch_size 1)"; else desc="dynamic batching ON (max_queue_delay ${2} µs, preferred_batch_size [$3])"; fi
  log "reloading resnet50: $desc, backend ${ACCEL:-tensorrt}"
  curl -fsS -m 900 -X POST http://localhost:18000/v2/repository/models/resnet50/load -H 'Content-Type: application/json' -d "$(jq -cn --arg c "$cfg" '{parameters:{config:$c}}')" >/dev/null ||
    die "model load failed (see: kubectl logs -n $NS sts/triton)"
  wait_for 120 "resnet50 READY" bash -c "curl -fsS -o /dev/null http://localhost:18000/v2/models/resnet50/ready"
  dim "  live config: $(triton_api GET /v2/models/resnet50/config | jq -c '{max_batch_size, accelerator: ([.optimization.execution_accelerators.gpu_execution_accelerator[]?.name] | first // "cuda"), dynamic_batching: (.dynamic_batching // "off" | if type=="object" then {max_queue_delay_microseconds, preferred_batch_size} else . end)}')"
}

# Remove other demos that hold the GPU and make sure time-slicing is off: Act 2 uses ONE
# server on ONE whole GPU.
claim_whole_gpu() {
  if kubectl get ns act1 >/dev/null 2>&1; then
    log "removing Act 1's servers (namespace act1, from ai-demo-gpu-operator); its results stay on disk"
    kubectl delete ns act1 --wait=true >/dev/null
  fi
  local phys; phys="$(physical_gpus)"
  if [[ "$(allocatable_gpus)" != "$phys" ]]; then
    log "turning GPU time-slicing off"
    kubectl patch clusterpolicies.nvidia.com/cluster-policy --type json \
      -p '[{"op":"remove","path":"/spec/devicePlugin/config"}]' >/dev/null 2>&1 || true
    kubectl delete configmap time-slicing-config -n "$GPU_NS" --ignore-not-found >/dev/null
    wait_for 300 "allocatable nvidia.com/gpu = $phys" bash -c \
      "source '$DEMO_DIR/scripts/lib.sh'; [[ \$(allocatable_gpus) == $phys ]]"
  fi
}

deploy_server() {
  claim_whole_gpu
  kubectl apply -f "$DEMO_DIR/manifests/namespace.yaml" >/dev/null
  render model-config.yaml | kubectl apply -f - >/dev/null
  render triton.yaml | kubectl apply -f - >/dev/null
  if kubectl get crd servicemonitors.monitoring.coreos.com >/dev/null 2>&1; then
    kubectl apply -f "$DEMO_DIR/manifests/servicemonitor.yaml" >/dev/null
  fi
  log "waiting for the Triton server (first run pulls a ~10 GB image and downloads the model)"
  wait_for 1800 "Triton server Ready" bash -c \
    "[[ \$(kubectl get sts triton -n $NS -o jsonpath='{.status.readyReplicas}') == 1 ]]"
}

# run_clients <name> <n> <concurrency-range> <measure-ms> -> prints the Job's log
run_clients() {
  local job="clients-$1"
  kubectl delete job "$job" -n "$NS" --ignore-not-found >/dev/null
  JOB="$job" CLIENTS="$2" CONCURRENCY="$3" MEASURE_MS="$4" SERVER="$SERVER" \
    render clients.yaml | kubectl apply -f - >/dev/null
  wait_for 1800 "$job running (first run pulls the perf_analyzer SDK image)" bash -c \
    "kubectl get pods -n $NS -l job-name=$job -o jsonpath='{.items[0].status.phase}' | grep -Eq 'Running|Succeeded'" >&2
  kubectl wait -n "$NS" --for=condition=complete "job/$job" --timeout=1800s >/dev/null ||
    { kubectl logs -n "$NS" "job/$job" | tail -30 >&2; die "$job failed"; }
  kubectl logs -n "$NS" "job/$job"
}
