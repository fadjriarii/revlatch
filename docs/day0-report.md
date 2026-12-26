# Day 0/1 report (2026-12-26)

No application features yet, and no commit/push at the time of writing. The owner has run `scripts/day0-root.sh` to completion: k3s v1.37.4+k3s1 is installed, currently stopped and not enabled. **Verdict: CONTINUE with revlatch.**

## Environment (initial, measured without root, AI agents running)
| Item | Value |
|---|---|
| WSL2 RAM | total 3.7 GiB; used 2.3; free 71 MiB; **available 1.4 GiB** (while other agents were also running: opencode, claude, hermes, next-server, mariadbd) |
| Windows host RAM | 7.74 GB |
| Swap | 1 GiB (386 MiB used at start) |
| nproc / disk | 4 / 890 GB free |
| `.wslconfig` | only `[wsl2] networkingMode=mirrored` (no `memory`/`swap`) |
| `/etc/wsl.conf` | `systemd=true`, `user default`, `generateResolvConf=false` |
| systemd | `running`; user linger already `yes` (I did not change it) |
| podman / rustc / cargo | 6.2.1 (rootless, overlay, cgroup v2) / 1.100.1 / 1.100.1 |

## Cargo build, k3s stopped
`kube` 5.3.0 + `k8s-openapi` 0.29.0 (`v1_37`), dev profile, crate downloads not counted.

| Case | jobs | clean time | peak RSS of process tree | largest process | minimum MemAvailable | swap start -> max | incremental |
|---|---|---|---|---|---|---|---|
| repo (150 packages in lock) | 2 | 1m58s | 1125 MiB | 877 MiB | 951 MiB | 411 -> 626 MiB | 1.0 s |
| repo | 4 | 1m33s | 1351 MiB | 930 MiB | 1028 MiB | 611 -> 775 MiB | 1.2 s |
| estimated final dependencies (229 packages), temporary project | 4 | 1m54s | 1344 MiB | 928 MiB | 1214 MiB | 744 -> 950 MiB | 1.3 s |

- Incremental = `touch src/main.rs` on a stub, so it is a **lower bound**, not a picture of real code.
- The "estimated final" case adds tokio, axum, reqwest, serde, serde_json, clap, sha2, anyhow, tracing, tracing-subscriber. That is my guess; those dependencies are **not** in the repository.
- Summed RSS counts shared pages twice. RAM is shared with other processes, so the numbers fluctuate.
- Swap rose during the build: memory was already under pressure even with k3s stopped.

## Results with k3s running
Source: `results/day0-root.txt` and `results/build.txt` (the `results/` folder is not in git). Measured after 180 s of settling, maximum of 6 samples.

| Process | RSS (MiB) |
|---|---|
| k3s-server | 556 |
| containerd | 175 |
| prometheus | 87 |
| containerd-shim (all) | 69 |
| coredns | 54 |
| alertmanager | 27 |
| pause (all) | 2 |
| httpd (demo-app) | 2 |
| **TOTAL** | **976** |

- `cgroup_k3s.service_memory_current` = 995 MiB. This number **does not include pods**: the kubelet log shows `cgroupDriver: systemd`, so pods live outside `k3s.service` (`kubepods.slice`). The script looks for a `kubepods` directory, so the pod cgroup line was not recorded. The number also includes page cache, so it is not RSS.
- Conservative estimate (cgroup 995 + pod process RSS 172) = about 1167 MiB. This mixes two metrics and is not a direct measurement.

| MemAvailable (MiB) | value |
|---|---|
| before k3s | 2058 |
| k3s running | 2192 |
| after build | 2149 |
| after k3s stopped | 2662 |

### cargo build while k3s was running (already run by the script)
| Case | jobs | time | peak RSS of tree | largest process | minimum MemAvailable | swap start -> max |
|---|---|---|---|---|---|---|
| clean | 2 | 1m39s | 1216 MiB | 872 MiB | 1366 MiB | 359 -> 420 MiB |
| incremental (stub) | 2 | 0.5 s | 236 MiB | 201 MiB | 2163 MiB | 420 -> 420 MiB |

### OOM, restarts, import, RBAC
- All pods had `RESTARTS 0` after the build. The kernel log since 05:40 contains no OOM messages.
- Besides the planned pods, there is a `helm-install-gateway-api-crd` job (Completed) that ships with k3s.
- `docker-archive` import **OK** and `oci-archive` import **OK**, both as `localhost/revlatch/demo-app:v0`. kubeconfig mode 600.
- RBAC (`auth can-i`), all as expected: allowed `patch deployments/demo-app` and `get pods/log`; denied `patch deployments/prometheus`, `update` and `delete deployments/demo-app`, `get secrets`, `create pods/exec`, `list deployments` in `kube-system`.

## Podman -> k3s
- Stub image `localhost/revlatch/demo-app:v0` (4.66 MB) built in 6 s (including pulling the base image).
- `docker-archive` (4.7 MB) and `oci-archive` (2.4 MB) both `save` successfully; both carry the full image name.
- `ctr images import` accepts OCI v1 and Docker v1.1/v1.2 ([source](https://github.com/containerd/containerd/blob/main/cmd/ctr/commands/images/import.go)); k3s v1.37.4 uses containerd 2.3.8-k3s1. The source I read is `main`, not that tag. k3s import documentation: https://docs.k3s.io/add-ons/import-images
- Choice: `docker-archive`. Real imports of both succeeded (see above).

## Name
| | GitHub (`gh search repos`) | crates.io API |
|---|---|---|
| `revlatch` | used by 1 unrelated repository, 0 stars: https://github.com/jarvist0254/revlatch (engineering drawing revision diffing) | 404 (available) |
| `evidlatch` | no results | 404 (available) |

Trademarks and domains were not checked.

## Prior art
Read from READMEs/docs/code on the default branches on 2026-12-26. "Not found" means it is not in the files I read, and is **not** proof that it does not exist.

| Project (latest release) | Human approval | State-bound / rejects stale | Metric verification |
|---|---|---|---|
| [HolmesGPT 0.50.0](https://github.com/HolmesGPT/holmesgpt/releases/tag/0.50.0) + [Kubernetes Remediation MCP](https://github.com/HolmesGPT/holmesgpt/blob/master/docs/data-sources/builtin-toolsets/kubernetes-remediation-mcp.md) | Yes, for `run_kubectl_command` | The token binds the id, name and hash of the tool call **arguments**, TTL 30 days ([code](https://github.com/HolmesGPT/holmesgpt/blob/master/holmes/utils/approval_tokens.py)). Binding to cluster state: not found | Not found in the remediation docs |
| [K8sGPT v0.4.41](https://github.com/k8sgpt-ai/k8sgpt/releases/tag/v0.4.41) + [operator v0.2.29](https://github.com/k8sgpt-ai/k8sgpt-operator/releases/tag/v0.2.29) ([auto-remediation](https://github.com/k8sgpt-ai/k8sgpt-operator/blob/main/AUTO_REMEDIATION.md), alpha) | No; an approval mode is still planned | **Yes**: UID + `resourceVersion` are re-checked before patching (not tied to approval). Image replacement only; no rollback yet | Metrics: not found. The code checks replica availability |
| [Robusta 0.57.0](https://github.com/robusta-dev/robusta/releases/tag/0.57.0) ([actions](https://github.com/robusta-dev/robusta/blob/master/docs/playbook-reference/actions/remediation.rst)) | Not proven (I did not verify the Slack callback buttons) | Not found; no Deployment rollback action found either | Not found |
| [Argo Rollouts v1.11.0](https://github.com/argoproj/argo-rollouts/releases/tag/v1.11.0) | Yes, manual pause/promote ([canary](https://argo-rollouts.readthedocs.io/en/stable/features/canary/)) | Not found | **Yes**, analysis can abort automatically ([analysis](https://argo-rollouts.readthedocs.io/en/stable/features/analysis/)). Needs the `Rollout` CRD |
| [Flagger v1.45.0](https://github.com/fluxcd/flagger/releases/tag/v1.45.0) | Yes, webhook gates ([webhooks](https://github.com/fluxcd/flagger/blob/main/docs/gitbook/usage/webhooks.md)) | Not found | **Yes**, automatic rollback based on metrics. Needs the `Canary` CRD |

The remaining gap for revlatch: the combination of human approval bound to cluster state + rollback of a plain Deployment (no CRD) + metric verification + stop/escalate. Each part already exists elsewhere; do not claim to be "first".

## Tree
```
AGENTS.md  README.md  Cargo.toml  Cargo.lock  .gitignore
.claude/skills/{explain-first,ops-drill,contract-test}/SKILL.md
demo-app/Containerfile
deploy/{app/app,rbac/rbac,prometheus/prometheus,alertmanager/alertmanager}.yaml
docs/{DECISIONS,day0-report}.md
fixtures/{incident,log-injection}.json
scripts/{day0-root,measure-build}.sh
src/{main,webhook,collect,policy,execute,verify,replay}.rs
tests/.gitkeep
results/  (ignored by git: build.txt, image archives)
```

## AGENTS.md and skills
- **AGENTS.md:** AI does not change the cluster; logs/Events/alerts = untrusted data; no logging of secrets; failing test first; ask before adding a dependency/feature; v0.1 non-goals.
- **explain-first:** owner's spec + prediction -> smallest diff -> explain-back.
- **ops-drill:** the owner writes and deliberately breaks manifests/RBAC/PromQL; AI only gives hints. That is why I deliberately have not written the Prometheus alert rules. I did write the manifests and RBAC that the task asked for; the owner can rewrite them as a drill.
- **contract-test:** four contracts (rollback, verification, approval, log sanitization), failing test first.

## Validation done
- `bash -n` and `shellcheck`: clean.
- `kubeconform -strict` (schemas 1.36.0 and 1.37.0): 12/12 valid. `kubectl --dry-run=client` was not used (kubectl was not installed at the time, and that command needs an API server).
- `promtool check config` and `amtool check-config`: passed.
- Prometheus in a Podman pod scraped the stub: `health: up`.
- The RSS aggregation in the script was tested with ordinary processes.
- The root script refuses to run without sudo.

The root script has been run in full (k3s, import, rollout, RBAC, measurement). Untested: the alert -> webhook path (there are no alert rules and no agent yet) and re-running the script to prove idempotence.

## Installed / downloaded
| Command | Result |
|---|---|
| `brew install shellcheck kubeconform` | shellcheck 0.12.0, kubeconform 0.8.0 |
| `podman build` (pulls base) | busybox 1.37.0 |
| `podman run quay.io/prometheus/...` (config validation) | prometheus v3.17.0, alertmanager v0.35.1 (about 370 MB) |
| `cargo generate-lockfile` / `cargo fetch` | crates into `~/.cargo` |
| (root script) `apt-get install iptables` | iptables 1.8.10 |
| (root script) k3s installer | k3s v1.37.4+k3s1 |

I changed no global configuration.

## Verdict: CONTINUE with revlatch
The owner's decision; the numbers support it, with caveats.

| # | Threshold | Result |
|---|---|---|
| 1 | Stack cost <= 1.2 GiB (1229 MiB) | **The original method cannot be used**: 2058 - 2192 = -134 MiB, because other processes changed during the measurement. Substitute (chosen after seeing the results): total RSS 976 MiB; conservative estimate 1167 MiB. Pass, with a conservative margin of only about 60 MiB |
| 2 | MemAvailable with k3s running >= 600 MiB | 2192. Pass |
| 3 | Clean build with jobs=2 <= 5 minutes, no OOM | 1m39s. Pass |
| 4 | No restarts/OOMKilled | RESTARTS 0. Pass |
| 5 | Maximum swap < 900 MiB | 420. Pass |

**Limits of these numbers**
- Prometheus was measured idle, with one target and no alert rules.
- Incremental is for the stub only.
- The final dependencies are larger: estimated peak about 1.34 GiB (measured with k3s stopped, jobs=4).
- A build with k3s running **and** AI agents running at the same time has not been measured. At the start, with agents, only 1.4 GiB was available; k3s at about 1 GiB plus a build at about 1.2 GiB would very likely use swap (an inference).

## Suggested way of working
Stop k3s while coding with agents; start it only for integration tests. `.wslconfig` is not changed.

```sh
sudo systemctl start k3s               # start
sudo k3s kubectl get pods -A           # wait until all are Running/Completed
sudo /usr/local/bin/k3s-killall.sh     # stop everything
```

- `sudo systemctl stop k3s` alone is **not enough**: the unit uses `KillMode=process`, so pod containers stay alive. `k3s-killall.sh` already stops the unit, kills the shims and pods, and cleans up k3s mounts, interfaces and iptables rules.
- The `k3s` unit is `disabled`, so it does not start by itself when WSL boots.
- Remove completely: `sudo /usr/local/bin/k3s-uninstall.sh`.
- Re-measure: `sudo bash scripts/day0-root.sh`.
