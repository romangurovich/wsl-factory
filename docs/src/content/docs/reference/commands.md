---
title: Commands
description: Every factory command and installer option.
---

## factory

In WSL, `factory` on its own runs `factory status`. In PowerShell, it prints the help.

### Running the factory

| Command | What it does |
|---|---|
| `factory status` | Checks every part. Exits with 1 if something is wrong. |
| `factory up` | Starts the keep-alive task and Agent Canvas, and waits for the UI |
| `factory down` | Stops Agent Canvas and the keep-alive task |
| `factory restart` | Restarts Agent Canvas. Interrupts running conversations. |
| `factory logs [-f]` | Shows the last 100 log lines, or follows the log |
| `factory doctor` | Runs the installer's checks again |
| `factory keepalive [on\|off]` | Shows, installs or removes the Windows logon task |

### Getting in

| Command | What it does |
|---|---|
| `factory url` | Prints the factory's address |
| `factory open` | Opens it in your Windows browser |
| `factory key` | Prints the backend key the UI asks for |

### Sandboxes

| Command | What it does |
|---|---|
| `factory sandbox [ID]` | Opens a shell in a sandbox; the newest by default |
| `factory sandbox list` | Lists running sandboxes, newest first |

`ID` is the start of a conversation ID, as shown by `factory sandbox list`. Use enough characters to match only one.

### Shares

| Command | What it does |
|---|---|
| `factory share [ID] PORT` | Publishes a sandbox port on your tailnet |
| `factory share [ID] PORT --as N` | Publishes it on a different port |
| `factory share list` | Shows each share's URL and state |
| `factory share refresh` | Points shares at their sandboxes now; normally automatic |
| `factory share off PORT...` | Stops sharing one or more ports |
| `factory share off --all` | Stops all shares |

For `off`, use the port in the URL, not the port in the sandbox.

### Maintenance

| Command | What it does |
|---|---|
| `factory update [VERSION]` | Installs an Agent Canvas version and restarts it. Without a version, reinstalls the saved one. |
| `factory uninstall` | Removes wsl-factory. See [Uninstall](/guides/uninstall/) for options. |
| `factory version` | Prints the wsl-factory version |

## install.sh

| Option | What it does |
|---|---|
| `--check` | Runs the checks and changes nothing |
| `--hostname NAME` | Sets the machine's name on your tailnet |
| `--port N` | Sets the local port for the UI |
| `--no-keepalive` | Skips the Windows logon task |
| `--no-shims` | Skips the PowerShell command |
