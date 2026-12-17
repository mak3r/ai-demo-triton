#!/usr/bin/env bash
# Lesson 3: finding the knee. One client, concurrency SWEEP_RANGE, with batching off and on.
# Prints throughput and p95 latency at each concurrency; writes results/sweep-<target>.csv.
source "$(dirname "$0")/lib.sh"
require_cmds kubectl jq curl awk
use_kubeconfig
: "${SWEEP_RANGE:=1:16:3}" "${SWEEP_MEASURE_MS:=5000}" "${GOOD_DELAY_US:=500}" "${GOOD_PREFERRED:=4,8}"
OUT="$DEMO_DIR/results/sweep-$TARGET.csv"
[[ "$(kubectl get sts triton -n "$NS" -o jsonpath='{.status.readyReplicas}' 2>/dev/null)" == 1 ]] ||
  die "Triton server not running: run 'make install' first"
mkdir -p "$DEMO_DIR/results"
echo "batching,concurrency,img_s,p50_ms,p95_ms" > "$OUT"
triton_start

for mode in off on; do
  title "Sweep with batching $mode (concurrency $SWEEP_RANGE)"
  if [[ "$mode" == off ]]; then set_batching off; else set_batching on "$GOOD_DELAY_US" "$GOOD_PREFERRED"; fi
  logs="$(run_clients "sweep-$mode" 1 "$SWEEP_RANGE" "$SWEEP_MEASURE_MS")" || die "sweep failed"
  echo "$logs" > "$DEMO_DIR/results/sweep-$TARGET-$mode.log"
  echo "$logs" | awk -F, -v mode="$mode" '
    /^=== client 0 csv/ { incsv=1; next } /^=== end/ { incsv=0 }
    incsv && !hdr { for (i=1;i<=NF;i++) col[$i]=i; hdr=1; next }
    incsv && NF>1 { printf "%s,%s,%.1f,%.2f,%.2f\n", mode, $col["Concurrency"], $col["Inferences/Second"], $col["p50 latency"]/1000, $col["p95 latency"]/1000 }
  ' >> "$OUT"
done
set_batching on "$GOOD_DELAY_US" "$GOOD_PREFERRED"

title "Throughput–latency curve ($TARGET): $(gpu_product)"
awk -F, 'NR==1{next} { k=$2; c[k]=1; t[$1,k]=$3; p[$1,k]=$5 }
  END {
    printf "%12s %14s %14s %14s %14s\n", "concurrency", "off: img/s", "off: p95 ms", "on: img/s", "on: p95 ms"
    n=asort_keys(c, ks)
    for (i=1;i<=n;i++) { k=ks[i]; printf "%12s %14s %14s %14s %14s\n", k, t["off",k], p["off",k], t["on",k], p["on",k] }
  }
  function asort_keys(a, out,   k, n, i, j, tmp) { n=0; for (k in a) out[++n]=k+0
    for (i=2;i<=n;i++) { tmp=out[i]; j=i-1; while (j>0 && out[j]>tmp) { out[j+1]=out[j]; j-- } out[j+1]=tmp } return n }
' "$OUT"
echo
say "Read across: where does the 'on' throughput stop rising while p95 keeps climbing? That is the knee. Past it, more concurrent requests only add queueing."
dim "raw: $OUT"
