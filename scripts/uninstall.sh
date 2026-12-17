#!/usr/bin/env bash
# Remove the Triton server and clients. The GPU Operator and monitoring stay (other demos use
# them); remove those with 'make uninstall' in ai-demo-gpu-operator.
source "$(dirname "$0")/lib.sh"
use_kubeconfig
kubectl delete ns "$NS" --ignore-not-found --wait=true >/dev/null
ok "namespace $NS removed (GPU Operator and monitoring left in place)"
