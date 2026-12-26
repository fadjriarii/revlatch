---
name: explain-first
description: Use before writing or changing revlatch code. The owner writes the spec and a prediction first, then explains the diff back.
---

The owner may chat in any language; everything committed to the repository is in English.

1. Ask the owner for a short spec (inputs, outputs, failure cases) and a **prediction** of the behaviour or shape of the solution. Do not write code before both exist, and do not write them for the owner.
2. Show how the owner's prediction differs from your plan.
3. Write the smallest diff that satisfies the spec.
4. Ask the owner to explain the diff back in their own words (what changed, what could break). Correct mistakes before moving on.
