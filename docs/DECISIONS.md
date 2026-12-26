# Decisions

## Position relative to prior art
The K8sGPT operator (auto-remediation, alpha) already re-checks UID and `resourceVersion` before patching; it only replaces images, is not tied to human approval, and has no rollback yet. What sets revlatch apart is only the **combination**: human approval bound to state + rollback of a plain Deployment without a CRD + metric verification + stop/escalate. Details: `docs/day0-report.md`.

## D1. Roll back from the previous ReplicaSet
- Choose the ReplicaSet by the **integer** value of the `deployment.kubernetes.io/revision` annotation (not by string order, name or creation time).
- Remove the `pod-template-hash` label from the template.
- Replace `spec.template` **in full**, not with a partial merge.
- Guard with `resourceVersion`. On 409: re-read; retry **once** only if the template is unchanged, otherwise refuse.

## D2. Post-rollback verification
Wait until the new rollout is actually Ready, and **only then** measure errors with a counter delta or a short window. What remains in a `rate([5m])` window still contains old errors and must not be used as proof of failure or success.

## D3. State-bound approval
Through a subcommand/token, e.g. `revlatch approve <id> --hash <...>`, not a stdin prompt, so that stale-approval tests are easy to reproduce.

## D4. Log injection fixture
`fixtures/log-injection.json` is used in v0.1 to test (a) control/ANSI character sanitization, (b) that log contents never influence policy logic.

## Scenario note
A bad deploy does not restart pods, so `pods/log?previous=true` is empty. Read the logs of the **currently running** container.

## Day 0 decisions
- k3s is pinned to `v1.37.4+k3s1`; `k8s-openapi` feature `v1_37` (exactly one).
- Image archive: `docker-archive` (the `podman save` default). `oci-archive` is also tested by `scripts/day0-root.sh`.
- RBAC grants only `patch` (no `update`), restricted with `resourceNames: [demo-app]`.

## Proposals, NOT yet decided or tested
- D1 with `patch`: use JSON Patch `replace /metadata/resourceVersion` + `replace /spec/template`. A merge patch does not satisfy "replace in full"; PUT needs the `update` verb. A `test` op would likely return 422, not 409. Prove it with a test on k3s.
- The approval hash should not include `resourceVersion`: status changes during a bad rollout bump it, so approvals would always be stale. Proposal: Deployment UID, hash of the current `spec.template`, hash of the target template, revision number. `resourceVersion` is only the write-time guard.
- How the agent (outside the cluster) obtains credentials for the `revlatch` ServiceAccount, and the webhook address from Alertmanager to the host.
