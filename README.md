# revlatch

revlatch is a small Rust agent for **rolling back Kubernetes Deployments with human approval**.

> **Status: scaffold only (Day 0/1). The features are not implemented yet.** What exists: a Rust stub, demo manifests, fixtures, setup and measurement scripts, and decision documents. The binary only prints a stub message.

## The problem
After a bad deploy, whoever is on call has to gather evidence from several places, decide on a rollback under pressure, and then confirm the result. There is a risk that the decision rests on a cluster state that has already changed. revlatch is designed to gather the evidence, ask for an approval bound to the state that was seen, and then verify the result.

## Workflow (planned)
1. A bad deploy triggers a Prometheus alert, which Alertmanager forwards to the revlatch webhook.
2. revlatch collects revisions, Events, logs and metrics into an evidence card.
3. A human approves in the terminal. The approval is bound to the state that was seen.
4. revlatch re-checks the state, then rolls back the Deployment.
5. revlatch verifies the error rate: success, or stop and escalate (no auto-undo).
6. Audit and postmortem.

## v0.1 scope
**In scope (planned):** a single namespace, rollback of a plain Deployment (no CRD), human approval, metric verification, log sanitization, audit.

**Deliberately out of scope:** LLM, Telegram, Loki, Grafana, Helm, kind/k3d, Terraform, UI, ClusterRole, multi-namespace, ConfigMap/Secret rollback, auto-undo.

## Prior art
The K8sGPT operator (auto-remediation, alpha) already re-checks UID and `resourceVersion` before patching; it only replaces images, is not tied to human approval, and has no rollback yet. What sets revlatch apart is only the **combination**: human approval bound to state + rollback of a plain Deployment without a CRD + metric verification + stop/escalate. The full comparison is in the [Day 0 report](docs/day0-report.md).

## Repository layout
| Path | Contents |
|---|---|
| `src/` | Stubs: `main`, `webhook`, `collect`, `policy`, `execute`, `verify`, `replay` |
| `demo-app/` | Stub image that only serves a static `/metrics` |
| `deploy/` | Demo manifests: `app`, `rbac`, `prometheus`, `alertmanager` |
| `fixtures/` | Sample alert payload and hostile log lines |
| `tests/` | Still empty |
| `scripts/day0-root.sh` | Install k3s, import the image, deploy, check RBAC, measure memory and build |
| `scripts/measure-build.sh` | Measure `cargo build` |
| `docs/` | [Technical decisions](docs/DECISIONS.md) and the [Day 0 report](docs/day0-report.md) |
| `AGENTS.md`, `.claude/skills/` | Working rules for AI assistants |

## Prerequisites
Tested on Ubuntu 24.04 in WSL2 (systemd enabled, x86_64). Other environments are untested.

| Tool | Tested version | Installed by |
|---|---|---|
| Rust / Cargo (rustup, in `~/.cargo/bin`) | 1.100.1 (the minimum in `Cargo.toml`, 1.95, is untested) | you |
| Podman (rootless) | 6.2.1 | you |
| GNU time (`/usr/bin/time`, package `time`) | 1.9 | you |
| `curl`, `sudo` | - | you |
| k3s | v1.37.4+k3s1 | script |
| iptables | 1.8.10 | script, if missing |
| Prometheus / Alertmanager | v3.17.0 / v0.35.1 | pulled by k3s at deploy time |
| crates `kube` / `k8s-openapi` | 5.3.0 / 0.29.0 (feature `v1_37`) | Cargo |
| `shellcheck` / `kubeconform` (optional, for validation) | 0.12.0 / 0.8.0 | you |

The k3s + Prometheus + Alertmanager stack uses about 1 GiB of RAM when idle.

## Installation and setup

### 1. Clone and build
This repository uses the SHA-256 object format, so you need a Git that supports it.
```sh
git clone https://github.com/fadjriarii/revlatch.git
cd revlatch
cargo build
```

### 2. Set up k3s, the image and monitoring (one script)
**Read the script first.** It runs as root, from the repository root:
```sh
sudo bash scripts/day0-root.sh
```
What it does:
- installs `iptables` if missing, then k3s v1.37.4+k3s1 (without traefik, servicelb, metrics-server, local-storage; the systemd unit is not enabled);
- builds the image archives with Podman if they are not in `results/`, then imports them into k3s;
- deploys `demo-app`, RBAC, Prometheus and Alertmanager into the `revlatch-demo` namespace, then checks RBAC;
- measures memory and `cargo build`, writes the results to `results/`, then **stops k3s**.

While running, k3s changes some runtime sysctls and iptables rules. If a different k3s version is already present, the script stops. If k3s is already active or leftover k3s/k3s-shim processes are running, the script exits early without changing anything; stop them first (`sudo /usr/local/bin/k3s-killall.sh`). The early-exit guard was tested only in a bwrap sandbox (stubbed systemctl/k3s/killall, fake uid 0). The script is designed to be safe to re-run from a stopped k3s, but re-running it is **untested**.

Options: `sudo JOBS=4 SETTLE=300 bash scripts/day0-root.sh` (**untested**; defaults are `JOBS=2`, `SETTLE=180`).

### 3. Re-import the image manually
Needed when `demo-app/` changes, because the script reuses the old archives in `results/`. k3s must be running. These commands use the same steps that have been tested, but this manual sequence is **untested** as a whole.
```sh
mkdir -p results
rm -f results/demo-app-*.tar
podman build -t localhost/revlatch/demo-app:v0 demo-app
podman save --format docker-archive -o results/demo-app-docker.tar localhost/revlatch/demo-app:v0
sudo k3s ctr images import results/demo-app-docker.tar
```

### 4. Re-apply the manifests
k3s must be running:
```sh
sudo k3s kubectl apply -f deploy/app/app.yaml
sudo k3s kubectl apply -f deploy/rbac/rbac.yaml -f deploy/prometheus/prometheus.yaml -f deploy/alertmanager/alertmanager.yaml
```

Prometheus has no alert rules yet and the webhook URL in Alertmanager is still a placeholder, so the alert path does not work yet.

## Starting and stopping k3s
```sh
sudo systemctl start k3s               # start
sudo k3s kubectl get pods -A           # check pods
sudo /usr/local/bin/k3s-killall.sh     # stop everything
```
`systemctl stop k3s` alone is not enough: the pod containers keep running. Starting k3s again after `k3s-killall.sh`, outside the script, is **untested**.

## Uninstall
**Untested.** Removes k3s along with its cluster data:
```sh
sudo /usr/local/bin/k3s-uninstall.sh
```
The `iptables` package and the Podman images are not removed.
