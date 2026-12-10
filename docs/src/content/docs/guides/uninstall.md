---
title: Uninstall
description: Remove wsl-factory and choose what to keep.
---

```bash
factory uninstall
```

This removes the services, the UI's address and any shares, the Windows keep-alive task, and the `factory` command in WSL and PowerShell.

| Option | Also removes |
|---|---|
| `--purge` | Your keys and settings, and the Agent Canvas package |
| `--leave-tailnet` | This machine's Tailscale login |

:::caution
`--purge` deletes the key that encrypts your stored Agent Canvas settings. If you reinstall later, you'll have to enter things like LLM keys again.
:::

## What stays

- **Your conversations and workspaces**, in `~/.openhands`
- **Docker and Tailscale.** If nothing else uses them, remove them with `sudo apt purge docker.io tailscale`.
- **The `bin` folder's entry in your Windows user PATH**

After `--leave-tailnet`, the machine stays listed as offline until you remove it under **Machines** in the Tailscale admin console.
