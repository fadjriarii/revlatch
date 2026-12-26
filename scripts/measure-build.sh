#!/usr/bin/env bash
# Measure a clean + incremental cargo build. Usage: scripts/measure-build.sh <label> <jobs> <results-file>
set -euo pipefail
label=${1:?label} jobs=${2:?jobs} out=$(realpath -m "${3:?results file}")
cd "$(dirname "$0")/.."
export CARGO_TARGET_DIR=target/measure CARGO_BUILD_JOBS=$jobs
mkdir -p "$(dirname "$out")"

mem() { awk -v k="$1:" '$1==k{print $2}' /proc/meminfo; }

# Total RSS (KiB) of all descendants of PID $1; shared pages may be counted twice.
tree_rss() {
  ps -e -o pid=,ppid=,rss= | awk -v root="$1" '
    { par[$1]=$2; rss[$1]=$3 }
    END { for (p in par) { q=p; while (q in par) { if (q==root) { s+=rss[p]; break } q=par[q] } } print s+0 }'
}

measure() {
  local name=$1 base_avail min_avail base_swap max_swap peak=0 v pid tf
  tf=$(mktemp)
  base_avail=$(mem MemAvailable) min_avail=$base_avail
  base_swap=$(( $(mem SwapTotal) - $(mem SwapFree) )) max_swap=$base_swap
  /usr/bin/time -v -o "$tf" cargo build --locked &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    v=$(tree_rss "$pid"); (( v > peak )) && peak=$v
    v=$(mem MemAvailable); (( v < min_avail )) && min_avail=$v
    v=$(( $(mem SwapTotal) - $(mem SwapFree) )); (( v > max_swap )) && max_swap=$v
    sleep 0.2
  done
  wait "$pid"
  {
    echo "[$label/$name] $(date -Is) jobs=$jobs"
    echo "  wall=$(sed -n 's/.*Elapsed (wall clock).*): //p' "$tf")"
    echo "  peak_rss_process_tree_MiB=$((peak/1024))"
    echo "  peak_rss_single_process_MiB=$(( $(awk -F': ' '/Maximum resident/{print $2}' "$tf") / 1024 ))"
    echo "  MemAvailable_start_MiB=$((base_avail/1024)) min_MiB=$((min_avail/1024))"
    echo "  swap_used_start_MiB=$((base_swap/1024)) max_MiB=$((max_swap/1024))"
  } | tee -a "$out"
  rm -f "$tf"
}

cargo fetch --locked   # downloads are not measured
cargo clean
measure clean
touch src/main.rs
measure incremental
