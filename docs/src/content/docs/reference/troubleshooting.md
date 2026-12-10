---
title: Troubleshooting
description: Find the problem from what you see, and fix it.
---

Start with these two. Most failed lines say what to do next.

```bash
factory status    # is everything running?
factory doctor    # is the machine set up right?
```

## The factory's address doesn't open

1. Check that the device is connected to Tailscale, with the same account as the factory.
2. On the PC, run `factory status` in PowerShell. If WSL is stopped, run `factory up`.
3. Check that the PC is awake and you're logged in to Windows.

Right after the first install, the HTTPS certificate can take a minute.

## `factory` isn't found

Open a new terminal. If WSL still can't find it, add `~/.local/bin` to your PATH:

```bash
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
```

## Docker isn't reachable from this shell

The installer added you to the `docker` group, but terminals that were already open don't know that yet. Open a new one. If it still fails, restart WSL from PowerShell, which interrupts running conversations:

```powershell
wsl --shutdown
factory up
```

## Agent Canvas doesn't start

```bash
factory logs
```

If a port is in use, `factory doctor` says which. You can move the UI's port with `./install.sh --port 8100`, but Agent Canvas also needs 18000 and 18001, and those can't be changed.

## The check says another distro runs Docker or Tailscale

Only one WSL distro can run them. Stop the service in the other distro, then run the check again. If Docker is stopped there but its network interface is still around, remove it:

```bash
sudo ip link delete docker0
```

## No sandboxes running

A sandbox runs only while its conversation is active. Open the conversation in the UI or send it a message, then try again.

## A shared port doesn't work

| What you see | Fix |
|---|---|
| `Nothing is listening on port …` | Start the server in the sandbox first. |
| `only listens on localhost` | Restart the server on `0.0.0.0`. |
| `already has a Tailscale Serve mapping` | Choose another port with `--as`. |
| "Blocked request" or "host not allowed" in the browser | Allow `.ts.net` in the [dev server's config](/examples/dev-servers/). |
| The page loads, but buttons or live reload don't work | In Next.js, set [`allowedDevOrigins`](/examples/dev-servers/). |
| It worked until the sandbox restarted | Start the dev server again. The URL stays the same. |

## Disk warnings

WSL's disk grows as needed, up to a limit that can be larger than the free space on your Windows drive. If `factory doctor` warns about `host drive`, free up space in Windows before WSL fills it. Docker images are often the largest part:

```bash
docker system df
```

## Still stuck

Open a [GitHub issue](https://github.com/romangurovich/wsl-factory/issues) with the output of `factory status` and `factory doctor`. Remove your tailnet name first if you'd rather keep it private.
