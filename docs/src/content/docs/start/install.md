---
title: Install
description: What you need, what the installer does, and how to check it worked.
---

## What you need

- Windows 10 or 11 with WSL 2 (the Microsoft Store version)
- An **Ubuntu or Debian** distro with **systemd enabled**
- A [Tailscale](https://tailscale.com) account; the free plan is enough
- An API key for an LLM provider
- At least 8 GB of memory for WSL. The checks warn below 50 GB of free disk, because container images are large.

To open the factory from a phone or laptop, install Tailscale there too and sign in to the same account.

:::note[One factory per PC]
All WSL 2 distros share one network stack, so Docker or Tailscale running in two of them collide. The installer stops if another distro already runs either.
:::

## Turn on systemd

Skip this if `ps -p 1 -o comm=` prints `systemd`. Otherwise add these lines to `/etc/wsl.conf` in your distro:

```ini title="/etc/wsl.conf"
[boot]
systemd=true
```

Then restart WSL from PowerShell and open your distro again. This stops everything running in WSL.

```powershell
wsl --shutdown
```

## Check your machine

```bash
git clone https://github.com/romangurovich/wsl-factory.git ~/wsl-factory
cd ~/wsl-factory
./install.sh --check
```

The check changes nothing. On a machine that's ready, it looks like this:

```text title="Output"
Preflight checks
  ✔ wsl            WSL 2 distro 'Ubuntu-26.04'
  ✔ systemd        enabled
  ✔ distro         ubuntu resolute
  ✔ tailscale pkg  available for resolute
  ✔ sudo           available
  ✔ network        no other distro running Docker/Tailscale
  ✔ ports          8000, 18000 18001 free (or ours)
  ✔ windows        PowerShell reachable (keep-alive task + shims possible)
  ✔ memory         31 GB
  ✔ disk           1976 GB free in WSL disk
  ✔ host drive     C:\WSL\Ubuntu-26.04: 2081 GB free on Windows
```

Fix anything marked `✘` before you continue. Lines marked `!` are warnings and don't stop the install.

## Run the installer

Run it as your normal user, not root. It asks for your sudo password once.

```bash
./install.sh
```

It needs you at up to two points:

1. **Tailscale login.** Open the link it prints and approve the machine.
2. **HTTPS certificates.** If your tailnet doesn't have them enabled yet, Tailscale prints a link to turn them on.

The installer sets up:

| What | Where |
|---|---|
| Node 24, uv and Agent Canvas | Your user account, through [mise](https://mise.jdx.dev) |
| Docker Engine and Tailscale | The WSL distro |
| `agent-canvas` and `wsl-factory-shares` services | systemd in the distro |
| A logon task that keeps WSL running | Windows Task Scheduler |
| The `factory` command | WSL and PowerShell |

It finishes by printing your factory's address, such as `https://factory.tail1234.ts.net`.

## Check it worked

Open a new terminal, so it picks up the new command, and run:

```bash
factory status
```

Every line should start with `✔`. If one doesn't, see [Troubleshooting](/reference/troubleshooting/).

Next: [start your first conversation](/start/first-conversation/).
