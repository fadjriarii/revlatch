---
name: ops-drill
description: Use for Kubernetes manifests, RBAC or PromQL in revlatch. The owner writes and breaks them personally.
---

- The owner writes the manifests/RBAC/PromQL. AI only gives hints, questions and review; it does not write the answer.
- The owner deliberately breaks one thing (e.g. wrong selector, missing RBAC verb, `rate` window too long), predicts the symptom, then observes and fixes it.
- AI does not run `kubectl` commands that change the cluster.
- Record: what was broken, the prediction, the actual result.
