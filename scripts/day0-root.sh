#!/usr/bin/env bash
# Day 0 steps that need root. Run from the repository root: sudo bash scripts/day0-root.sh
# Safe to re-run only from a stopped k3s: exits early if k3s is active or leftover k3s/k3s-shim processes are running.
# Stops on error. k3s is always stopped when the script ends (also on failure).
# Optional variables: JOBS (cargo, default 2), SETTLE (seconds to wait before measuring, default 180).
set -Eeuo pipefail

K3S_VERSION=v1.37.4+k3s1   # keep the minor equal to the k8s-openapi feature in Cargo.toml
JOBS=${JOBS:-2}
SETTLE=${SETTLE:-180}
NS=revlatch-demo
IMAGE=localhost/revlatch/demo-app:v0

die() { echo "FAILED: $*" >&2; exit 1; }
[[ $EUID -eq 0 ]] || die "run with sudo"
[[ -n ${SUDO_USER:-} && $SUDO_USER != root ]] || die "run through sudo from a regular user (SUDO_USER is empty/root)"
if systemctl is-active --quiet k3s ||
  pgrep -f '(^|/)k3s (server|agent)( |$)|containerd-shim-k3s-v2' >/dev/null; then
  echo "k3s is already active or leftover k3s/k3s-shim processes are running; stop them first (sudo /usr/local/bin/k3s-killall.sh) before running this script" >&2
  exit 1
fi

cd "$(dirname "$(realpath "$0")")/.."
USER_HOME=$(getent passwd "$SUDO_USER" | cut -d: -f6)
USER_ID=$(id -u "$SUDO_USER")
as_user() {
  sudo -u "$SUDO_USER" -H env XDG_RUNTIME_DIR="/run/user/$USER_ID" \
    PATH="$USER_HOME/.cargo/bin:/home/linuxbrew/.linuxbrew/bin:/usr/local/bin:/usr/bin:/bin" "$@"
}
k() { k3s kubectl "$@"; }

as_user mkdir -p results
OUT=results/day0-root.txt
: > "$OUT"
chown "$SUDO_USER": "$OUT"
log() { echo "$*" | tee -a "$OUT"; }
mem_avail() { awk '$1=="MemAvailable:"{print int($2/1024)}' /proc/meminfo; }

# --- 0. Packages: k3s-killall.sh uses iptables-save/restore to clean up rules ---
if ! command -v iptables-save >/dev/null; then
  apt-get update
  apt-get install -y iptables
fi
log "iptables=$(iptables --version)"

# --- 1. Install k3s (pinned version) ---
if command -v k3s >/dev/null; then
  have=$(k3s --version | awk 'NR==1{print $3}')
  [[ $have == "$K3S_VERSION" ]] || die "k3s $have already exists (not $K3S_VERSION); not overwriting"
  [[ -x /usr/local/bin/k3s-killall.sh ]] || die "k3s exists but k3s-killall.sh is missing (partial install?)"
else
  tmp=$(mktemp -d)
  curl -fsSL -o "$tmp/install.sh" "https://raw.githubusercontent.com/k3s-io/k3s/${K3S_VERSION/+/%2B}/install.sh"
  # SKIP_ENABLE: k3s does not start automatically when WSL boots.
  INSTALL_K3S_VERSION=$K3S_VERSION INSTALL_K3S_SKIP_ENABLE=true \
    INSTALL_K3S_EXEC="server --disable=traefik --disable=servicelb --disable=metrics-server --disable=local-storage --write-kubeconfig-mode=0600" \
    sh "$tmp/install.sh"
  rm -rf "$tmp"
  systemctl daemon-reload
fi

cleanup() {
  local rc=$?
  if (( rc != 0 )); then
    echo "--- diagnostics (exit $rc) ---" | tee -a "$OUT"
    { k -n "$NS" get pods -o wide; k -n "$NS" get events --sort-by=.lastTimestamp | tail -20; } 2>&1 | tee -a "$OUT" || true
  fi
  k3s-killall.sh >/dev/null 2>&1 || log "WARNING: k3s-killall.sh failed; check 'systemctl status k3s'"
  log "k3s stopped. MemAvailable_after_stop_MiB=$(mem_avail)"
}
trap cleanup EXIT

# --- 2. Start k3s from a stopped state ---
k3s-killall.sh >/dev/null 2>&1 || true
sleep 5
log "# Day 0 root $(date -Is) k3s=$K3S_VERSION kernel=$(uname -r)"
log "MemAvailable_before_k3s_MiB=$(mem_avail)"
systemctl start k3s
for _ in $(seq 60); do grep -q ' Ready ' < <(k get nodes 2>/dev/null) && break; sleep 5; done
k wait --for=condition=Ready node --all --timeout=60s
log "kubeconfig_mode=$(stat -c %a /etc/rancher/k3s/k3s.yaml)"

# --- 3. Import the image archives (test both formats) ---
for fmt in docker oci; do
  tar=results/demo-app-$fmt.tar
  if [[ ! -f $tar ]]; then
    as_user podman build -q -t "$IMAGE" demo-app
    as_user podman save --format "$fmt-archive" -o "$tar" "$IMAGE"
  fi
  k3s ctr images rm "$IMAGE" >/dev/null 2>&1 || true
  if k3s ctr images import "$tar" && grep -qx "$IMAGE" < <(k3s ctr images ls -q); then
    log "import_${fmt}-archive=OK (name $IMAGE)"
  else
    log "import_${fmt}-archive=FAILED"
  fi
done
# Go back to the docker format (podman save default) for deployment.
k3s ctr images rm "$IMAGE" >/dev/null 2>&1 || true
k3s ctr images import results/demo-app-docker.tar >/dev/null

# --- 4. Deploy ---
k apply -f deploy/app/app.yaml
k apply -f deploy/rbac/rbac.yaml -f deploy/prometheus/prometheus.yaml -f deploy/alertmanager/alertmanager.yaml
for d in demo-app prometheus alertmanager; do
  k -n "$NS" rollout status "deploy/$d" --timeout=600s
done

# --- 5. Check RBAC ---
sa="system:serviceaccount:$NS:revlatch"
rbac() { # <expected yes|no> <can-i arguments...>
  local want=$1 got; shift
  got=$(k auth can-i --as="$sa" -n "$NS" "$@" 2>/dev/null) || true
  log "rbac [$*] = $got (expected $want)"
  [[ $got == "$want" ]] || die "unexpected RBAC result: $*"
}
rbac yes patch deployments/demo-app
rbac no patch deployments/prometheus
rbac no update deployments/demo-app
rbac no delete deployments/demo-app
rbac no get secrets
rbac no create pods/exec
rbac yes get pods --subresource=log
rbac no list deployments -n kube-system

# --- 6. Measure RSS ---
log "waiting ${SETTLE}s to settle..."
sleep "$SETTLE"
# All processes of k3s.service (server, containerd, shims) and kubepods (all pods).
pids() {
  find /sys/fs/cgroup/system.slice/k3s.service /sys/fs/cgroup/kubepods* -name cgroup.procs \
    -exec cat {} + 2>/dev/null | sort -un || true
}
snapshot() { # output: "<name> <rss KiB>" per process name
  local list; list=$(pids | paste -sd,)
  ps -o rss=,comm= -p "$list" | awk '{r=$1; $1=""; sub(/^ /,""); gsub(/ /,"_"); s[$0]+=r; t+=r} END{for(n in s) print n, s[n]; print "TOTAL", t}'
}
samples=$(mktemp)
for _ in $(seq 6); do snapshot >> "$samples"; sleep 10; done
grep -q '^prometheus ' "$samples" || die "prometheus process not found in cgroups; measurement is invalid"
log "## RSS (MiB), maximum of 6 samples; shared pages may be counted twice"
awk '$2>m[$1]{m[$1]=$2} END{for(n in m) printf "rss_%s_MiB=%d\n", n, m[n]/1024}' "$samples" | sort | tee -a "$OUT"
rm -f "$samples"
log "MemAvailable_k3s_running_MiB=$(mem_avail)"
for c in system.slice/k3s.service kubepods; do
  [[ -r /sys/fs/cgroup/$c/memory.current ]] &&
    log "cgroup_${c##*/}_memory_current_MiB=$(( $(cat /sys/fs/cgroup/$c/memory.current) / 1048576 ))"
done

# --- 7. cargo build with k3s running (as $SUDO_USER) ---
as_user scripts/measure-build.sh k3s-running "$JOBS" results/build.txt
log "MemAvailable_after_build_MiB=$(mem_avail)"
log "## Pods after build (see RESTARTS)"
k get pods -A | tee -a "$OUT"
log "done. Results: $OUT and results/build.txt"
