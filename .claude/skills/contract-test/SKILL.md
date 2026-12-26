---
name: contract-test
description: Use for every revlatch safety rule (rollback, verification, approval, logs). Write the failing test first.
---

One rule = at least one test that has been **seen to fail** (for the right reason) before implementation.

## Required contracts
a. **Rollback**: the target ReplicaSet is chosen by the INTEGER value of the `deployment.kubernetes.io/revision` annotation (test "9" vs "10"); the `pod-template-hash` label is removed from the template; `spec.template` is replaced in full (fields added by the bad deploy must disappear); `resourceVersion` guard; 409 -> re-read, retry once only if the template is unchanged, otherwise refuse.
b. **Verification**: do not measure before the new rollout is Ready; measure a counter delta or a short window; old errors inside a `rate([5m])` window must not affect the result.
c. **Approval**: `revlatch approve <id> --hash <...>`; wrong hash or changed state -> rejected, with no write to the cluster.
d. **Logs**: `fixtures/log-injection.json` -> no control/ANSI/bidi characters in the output; the policy decision is identical with or without those logs.

The bad-deploy scenario does not restart pods: `previous=true` is empty, so read the currently running logs.
