---
title: Several conversations at once
description: Compare two agents' versions of the same app side by side.
---

Say you gave two conversations the same task and want to compare the results. Both run their dev server on port 5173. That's fine inside their own containers, but each needs a different public port.

## 1. Find the IDs

```bash
factory sandbox list
```

```text title="Output"
ID         UP               TITLE
c41f88a0   12 minutes ago   Pricing page, version B
51101628   25 minutes ago   Pricing page, version A
```

## 2. Share each on its own port

```bash
factory share 5110 5173
factory share c41f 5173 --as 5174
```

```text title="Output"
https://factory.tail1234.ts.net:5173/  ->  Pricing page, version A, port 5173 (tailnet only)
https://factory.tail1234.ts.net:5174/  ->  Pricing page, version B, port 5173 (tailnet only)
```

Without `--as`, the second command would replace the first share, with a warning.

## 3. Keep the one you like

```bash
factory share off 5174
```

Then check the winner's changes:

```bash
echo 'git status --short && git diff --stat' | factory sandbox 5110
```
