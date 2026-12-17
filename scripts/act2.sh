#!/usr/bin/env bash
# Act 2: four clients, one Triton server (dynamic batching).
# See docs/lessons/02-act2-dynamic-batching.md
#   scripts/act2.sh run      all phases, then the report
#   scripts/act2.sh report   print the tables from results/act2-<target>.csv
#   scripts/act2.sh clean    remove the clients (the server stays for the other lessons)
# DEMO_AUTO=1 skips the narration pauses.
source "$(dirname "$0")/lib.sh"
require_cmds kubectl jq curl awk
use_kubeconfig

: "${GOOD_DELAY_US:=500}" "${GOOD_PREFERRED:=4,8}" "${SLOW_DELAY_US:=20000}" "${SLOW_PREFERRED:=8}"
: "${ACT1_RESULTS_DIR:=../ai-demo-gpu-operator/results}"
# ACCEL=cuda reruns the phases on ONNX Runtime's CUDA provider (Act 1's backend) to show the
# batch-size re-tuning pitfall; its results go to a separate file.
SUFFIX="$TARGET"; [[ "${ACCEL:-tensorrt}" == tensorrt ]] || SUFFIX="$TARGET-$ACCEL"
RESULTS="$DEMO_DIR/results/act2-$SUFFIX.csv"
[[ "$ACT1_RESULTS_DIR" == /* ]] || ACT1_RESULTS_DIR="$DEMO_DIR/$ACT1_RESULTS_DIR"
ACT1_RESULTS="$ACT1_RESULTS_DIR/act1-$TARGET.csv"
N="$ACT2_CLIENTS"

# measure <phase> <label> <clients>: run the clients, append one row to $RESULTS
measure() {
  local phase="$1" label n="$3" logs start secs util=n/a fb=n/a
  label="${2//, / · }"; label="${label//,/ }"   # no commas: the label is a CSV field
  log "phase $phase: $n client(s) measuring (perf_analyzer, concurrency 1 each)"
  start=$(date +%s)
  logs="$(run_clients "$phase" "$n" 1 "$ACT2_MEASURE_MS")" || die "clients failed"
  secs=$(( $(date +%s) - start + 5 ))
  echo "$logs" > "$DEMO_DIR/results/act2-$SUFFIX-$phase.log"
  if prom_start; then
    util="$(prom "avg(avg_over_time(DCGM_FI_DEV_GPU_UTIL[${secs}s]))")"
    fb="$(prom "max(max_over_time(DCGM_FI_DEV_FB_USED[${secs}s]))")"
    pf_stop prom
  fi
  # Client CSVs give throughput and latency (µs). Client 0's log also has the SERVER's view
  # of the window (all clients share one model): inference count / execution count is the
  # average batch size, plus queue and compute time per request.
  echo "$logs" | awk -F, -v phase="$phase" -v label="$label" -v n="$n" -v util="$util" -v fb="$fb" '
    /^=== / { inlog0=0 }
    /^=== client [0-9]+ csv/ { incsv=1; hdr=0; next }
    /^=== client 0 log/ { inlog0=1; next }
    /^=== end/ { incsv=0; next }
    inlog0 && /Inference count:/ { split($0, a, ":"); inf=a[2]+0 }
    inlog0 && /Execution count:/ { split($0, a, ":"); ex=a[2]+0 }
    inlog0 && /Avg request latency:/ {
      if (match($0, /queue [0-9]+ usec/)) { q=substr($0, RSTART+6, RLENGTH-11)+0 }
      if (match($0, /compute infer [0-9]+ usec/)) { c=substr($0, RSTART+14, RLENGTH-19)+0 }
    }
    incsv && !hdr { for (i=1;i<=NF;i++) col[$i]=i; hdr=1; next }
    incsv && hdr && NF>1 { k++; ips+=$col["Inferences/Second"]; p50+=$col["p50 latency"]; p95+=$col["p95 latency"] }
    END {
      if (k==0) { print "no client results parsed" > "/dev/stderr"; exit 1 }
      b = (ex > 0) ? sprintf("%.2f", inf/ex) : "n/a"
      printf "%s,%s,%d,%.1f,%.1f,%.2f,%.2f,%s,%s,%s,%s,%s\n", phase, label, k, ips, ips/k, p50/k/1000, p95/k/1000, b, q, c, util, fb
    }' >> "$RESULTS"
  ok "phase $phase recorded: $(tail -1 "$RESULTS")"
}

report() {
  [[ -f "$RESULTS" ]] || die "no results yet: run 'make act2' first"
  title "Act 2 results ($TARGET): $(gpu_product), one Triton server, backend ${ACCEL:-tensorrt}"
  awk -F, 'NR==1{next} {
      if (!hdr) { printf "%-7s %-34s %7s %9s %8s %8s %9s %8s %10s %7s %8s\n", "phase", "", "clients", "img/s", "p50 ms", "p95 ms", "avg batch", "queue µs", "compute µs", "util %", "mem MiB"; hdr=1 }
      printf "%-7s %-34s %7s %9s %8s %8s %9s %8s %10s %7s %8s\n", $1, $2, $3, $4, $6, $7, $8, $9, $10, $11, $12
    }' "$RESULTS"
  echo
  if [[ -f "$ACT1_RESULTS" ]]; then
    title "Act 1 vs Act 2 ($TARGET): the same $N clients, the same model"
    awk -F, -v act1="$ACT1_RESULTS" '
      BEGIN { while ((getline l < act1) > 0) { split(l, r, ","); if (r[1]=="B") { s1=r[2]; t1=r[4]; p1=r[6]; q1=r[7]; f1=r[9] } } }
      NR>1 && $1=="on" { t2=$4; p2=$6; q2=$7; f2=$12 }
      END {
        if (t1 == "" || t2 == "") { print "  (missing Act 1 phase B or Act 2 phase on)"; exit }
        printf "%-30s %18s %18s %8s\n", "", "Act 1: " s1 " servers", "Act 2: 1 server", "2 / 1"
        printf "%-30s %18s %18s %8s\n", "Model copies in GPU memory", s1, 1, ""
        row("Total throughput (img/s)", t1, t2); row("p50 latency (ms)", p1, p2)
        row("p95 latency (ms)", q1, q2); row("GPU memory used (MiB)", f1, f2)
      }
      function row(n, a, b) { printf "%-30s %18s %18s %8s\n", n, a, b, (a+0>0 && b!="n/a") ? sprintf("%.2fx", b/a) : "-" }
    ' "$RESULTS"
    echo
  else
    dim "No Act 1 results at $ACT1_RESULTS (run 'make act1 TARGET=$TARGET' in ai-demo-gpu-operator for the side-by-side table)."
  fi
  dim "raw: $RESULTS (perf_analyzer logs: results/act2-$SUFFIX-<phase>.log)"
}

clean() {
  kubectl delete jobs -n "$NS" --all --ignore-not-found >/dev/null && ok "client jobs removed (the server stays; make uninstall removes it)"
}

run() {
  helm status gpu-operator -n "$GPU_NS" >/dev/null 2>&1 || die "GPU Operator not installed: run 'make install' first"
  mkdir -p "$DEMO_DIR/results"
  echo "phase,label,clients,total_img_s,per_client_img_s,p50_ms,p95_ms,avg_batch,queue_us,compute_us,gpu_util_pct,fb_used_mib" > "$RESULTS"

  title "Act 2: $N clients, ONE Triton server"
  say "Act 1 gave each of $N clients its own server and model copy on a time-sliced GPU: about 4x the memory for a small gain in throughput. Act 2 keeps the same $N clients and the same model, but serves them from ONE server with ONE model copy on the whole GPU."
  deploy_server
  kubectl get pods -n "$NS" -o wide
  triton_start

  title "Phase 1 (off): batching off, $N clients → 1 server"
  say "Consolidation alone. max_batch_size 1: every request runs as a batch of 1, one after another, through one copy of the model."
  set_batching off
  pause
  measure off "batching off" "$N"

  title "Phase 2 (on): dynamic batching on"
  say "The dynamic batcher holds requests for up to $GOOD_DELAY_US µs and runs them together as one batch. Predict: what happens to throughput, and to each client's latency? (Note: each client waits for its answer, so at most $N requests are ever waiting. Batches can't grow past $N here; lesson 3 removes that limit.)"
  set_batching on "$GOOD_DELAY_US" "$GOOD_PREFERRED"
  pause
  measure on "batching on (${GOOD_DELAY_US} µs, [${GOOD_PREFERRED}])" "$N"

  title "Phase 3 (small): batches too small"
  say "Now tell the batcher to dispatch as soon as it has 1 or 2 requests, and never wait."
  set_batching on 0 "1,2"
  pause
  measure small "batches too small (0 µs, [1,2])" "$N"

  title "Phase 4 (wait): waiting too long, at low load"
  say "With ONE client there is never anyone to batch with. First the good settings with 1 client, then a batcher that waits up to $SLOW_DELAY_US µs hoping for a batch of $SLOW_PREFERRED."
  set_batching on "$GOOD_DELAY_US" "$GOOD_PREFERRED"
  measure on1 "1 client, good settings" 1
  set_batching on "$SLOW_DELAY_US" "$SLOW_PREFERRED"
  pause
  measure wait1 "1 client, waits ${SLOW_DELAY_US} µs" 1

  set_batching on "$GOOD_DELAY_US" "$GOOD_PREFERRED"   # leave the server in its good state
  report
  say "Batching turns many small requests into fewer, larger ones that fill the GPU. It is a trade: the queue delay is latency you add on purpose, and it only pays off when there are enough requests to batch. Lesson 3 (make sweep) finds where that trade is best."
}

case "${1:-run}" in
  run) run ;;
  report) report ;;
  clean) clean ;;
  *) die "usage: $0 run|report|clean" ;;
esac
