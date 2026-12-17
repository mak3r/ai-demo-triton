#!/usr/bin/env bash
# Port-forward Grafana and print the login.
source "$(dirname "$0")/lib.sh"
use_kubeconfig
pw="$(kubectl get secret -n monitoring kps-grafana -o jsonpath='{.data.admin-password}' | base64 --decode)"
ok "Grafana: http://localhost:3000  user: admin  password: $pw"
ok "Dashboards > NVIDIA > NVIDIA DCGM Exporter Dashboard; Triton metrics in Explore (nv_inference_*)"
kubectl port-forward -n monitoring svc/kps-grafana 3000:80
