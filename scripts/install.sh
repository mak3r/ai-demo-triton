#!/usr/bin/env bash
# Install what ai-demo-triton needs: monitoring (optional), the GPU Operator, and one Triton server.
# Re-runnable; anything already installed (e.g. by ai-demo-gpu-operator) is kept as it is.
source "$(dirname "$0")/lib.sh"
require_cmds helm kubectl jq curl
use_kubeconfig

deployed() { [[ "$(helm status "$1" -n "$2" -o json 2>/dev/null | jq -r '.info.status // empty' || true)" == deployed ]]; }

if [[ "${MONITORING:-1}" == 1 ]]; then
  if deployed kps monitoring; then
    ok "monitoring already installed (kube-prometheus-stack)"
  else
    log "installing kube-prometheus-stack ${KPS_VERSION} (Prometheus + Grafana)"
    helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update >/dev/null
    st="$(helm status kps -n monitoring -o json 2>/dev/null | jq -r '.info.status // empty' || true)"
    if [[ "$st" == pending-* ]]; then
      warn "release kps is stuck in '$st'; uninstalling it before reinstalling"
      helm uninstall kps -n monitoring --wait || true
    fi
    helm upgrade --install kps prometheus-community/kube-prometheus-stack --version "$KPS_VERSION" \
      --namespace monitoring --create-namespace --wait --timeout 10m \
      -f "$DEMO_DIR/values/kube-prometheus-stack.yaml"
    ok "monitoring installed"
  fi
fi

if deployed gpu-operator "$GPU_NS"; then
  ok "GPU Operator already installed"
else
  "$PLATFORM_DIR/scripts/gpu-operator.sh" install
fi

deploy_server
kubectl get pods -n "$NS" -o wide
ok "install complete. Next: make test, make lesson L=1, make act2"
