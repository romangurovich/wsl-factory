---
title: Everyday use
description: Check, start, stop and follow your factory from WSL or PowerShell.
---

The `factory` command works the same in WSL and PowerShell.

## Check on it

```bash
factory status
```

This checks each part, from the Windows keep-alive task to an HTTPS request to the UI. A failed line usually says which command to run next.

From PowerShell, `factory status` doesn't start WSL just to answer. If the distro is stopped, it says so:

```text title="PowerShell output"
Software factory status
  x wsl            Ubuntu-26.04 is stopped (run: factory up)
  - keep-alive     Ready
```

## Start it again

The factory starts when you log in to Windows. After `wsl --shutdown` or a WSL update, bring it back from PowerShell:

```powershell
factory up
```

It waits until the UI answers, then prints the status.

## Stop it

```bash
factory down
```

This stops Agent Canvas and the keep-alive task. WSL may then shut down once no terminals are open.

## Follow the logs

```bash
factory logs       # last 100 lines
factory logs -f    # keep following; Ctrl+C to stop
```

## Keep it reachable

The factory runs only while you're logged in to Windows and the PC is awake. To reach it when you're away, set Windows sleep to **Never** and stay logged in; locking the screen is fine.

If you'd rather let WSL shut down when it's idle, turn the keep-alive task off:

```bash
factory keepalive off
```

`factory keepalive on` restores it.
