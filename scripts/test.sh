#!/usr/bin/env bash
# Assert that ai-demo-triton works. Exits non-zero on the first failure.
source "$(dirname "$0")/lib.sh"
require_cmds kubectl jq curl
use_kubeconfig
log "testing ai-demo-triton on $CLUSTER_NAME-$TARGET"
pass=0
check() { local name="$1"; shift; if "$@"; then ok "$name"; pass=$((pass+1)); else die "FAILED: $name"; fi; }

check "Triton server Ready" bash -c "[[ \$(kubectl get sts triton -n $NS -o jsonpath='{.status.readyReplicas}') == 1 ]]"
triton_start
check "server live and ready (HTTP API)" bash -c "curl -fsS -o /dev/null http://localhost:18000/v2/health/ready"
check "resnet50 is READY" bash -c "curl -fsS -o /dev/null http://localhost:18000/v2/models/resnet50/ready"
set_batching on "${GOOD_DELAY_US:-500}" "${GOOD_PREFERRED:-4,8}" >/dev/null
check "live reload: config now has dynamic_batching" bash -c \
  "curl -fsS http://localhost:18000/v2/models/resnet50/config | jq -e '.dynamic_batching.max_queue_delay_microseconds > 0' >/dev/null"
logs="$(run_clients test 1 4 3000)"
check "perf_analyzer completes against the server" grep -q 'Inferences/Second' <<<"$logs"
batch="$(awk -F: '/Inference count:/{i=$2+0} /Execution count:/{e=$2+0} END{if(e>0) printf "%.2f", i/e}' <<<"$logs")"
check "dynamic batching forms batches > 1 at concurrency 4 (avg $batch)" awk -v b="$batch" 'BEGIN{exit !(b>1.0)}'
pf_start metrics "$NS" svc/triton 18002:8002
check "Triton metrics endpoint serves nv_inference_count" bash -c "curl -fsS localhost:18002/metrics | grep -q '^nv_inference_count'"
pf_stop metrics
if prom_start; then
  check "Prometheus scrapes Triton" bash -c "for i in \$(seq 1 12); do curl -fsS --get http://localhost:19091/api/v1/query --data-urlencode 'query=nv_inference_count' | jq -e '.data.result | length > 0' >/dev/null && exit 0; sleep 5; done; exit 1"
fi
kubectl delete job clients-test -n "$NS" --ignore-not-found >/dev/null
ok "all $pass checks passed"
