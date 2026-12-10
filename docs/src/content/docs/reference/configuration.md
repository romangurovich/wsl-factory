---
title: Configuration
description: Settings, where they're stored, and the files wsl-factory creates.
---

## Change a setting

Pass a flag or an environment variable to the installer:

```bash
cd ~/wsl-factory
FACTORY_HOSTNAME=workshop ./install.sh
```

Or edit `~/.config/wsl-factory/config` and run `./install.sh` again. The installer restarts Agent Canvas, which interrupts running conversations.

An environment variable or flag wins over the saved file, and the result is saved for next time.

## Settings

| Variable | Default | What it sets |
|---|---|---|
| `FACTORY_HOSTNAME` | `factory` | Machine name on your tailnet |
| `FACTORY_PORT` | `8000` | Local port behind Tailscale Serve |
| `FACTORY_KEEPALIVE` | `1` | Windows logon task; `0` turns it off |
| `FACTORY_WIN_SHIMS` | `1` | PowerShell command; `0` turns it off |
| `FACTORY_WIN_BIN` | `%USERPROFILE%\bin` | Folder for the PowerShell command |
| `FACTORY_SHIM_NAME` | `factory` | Name of the PowerShell command |
| `FACTORY_CANVAS_VERSION` | `1.48.0` | Agent Canvas version |
| `FACTORY_DISTRO` | The current distro | WSL distro the Windows side starts |
| `FACTORY_TASK` | `WSL Factory Keep-Alive (<distro>)` | Name of the Windows logon task |

`TS_AUTHKEY` joins your tailnet without the browser login. It's used once and isn't saved.

## Files

| Path | Contents |
|---|---|
| `~/.config/wsl-factory/config` | The settings above |
| `~/.config/wsl-factory/agent-canvas.env` | **Secret.** The backend key and encryption keys |
| `~/.config/wsl-factory/shares` | Current shares; managed by `factory share` |
| `~/.local/share/wsl-factory/` | The installed scripts |
| `~/.local/bin/factory` | Link to the `factory` command |
| `~/.openhands/` | Agent Canvas data: conversations and workspaces |

## Services

| systemd unit | What it runs |
|---|---|
| `agent-canvas.service` | The UI and agent backend |
| `wsl-factory-shares.service` | Keeps shared URLs pointed at the right sandbox |

Both run as your user.
