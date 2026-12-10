# wsl-factory

Run a personal software factory on a Windows workstation: [OpenHands Agent Canvas](https://docs.openhands.dev/openhands/usage/agent-canvas/setup) inside WSL 2, with each conversation in its own Docker container, reachable from any of your devices at `https://factory.<your-tailnet>.ts.net` through [Tailscale](https://tailscale.com).

**Documentation and examples: [wsl-factory.com](https://wsl-factory.com)**

```
phone / laptop ──tailnet──▶ Tailscale Serve (HTTPS, tailnet-only)
                               │  WSL 2 distro
                               ▼
                    Agent Canvas on 127.0.0.1:8000  (systemd service)
                               │
                               ▼
                    Docker Engine ──▶ one container per conversation
```

## Requirements

- Windows 10 or 11 with WSL 2 (Store version), and an **Ubuntu or Debian** distro with **systemd enabled**
- A Tailscale account (free tier is fine)
- An API key for an LLM provider (entered in the Agent Canvas UI)
- 8 GB+ RAM for WSL, and disk room for container images

## Install

Inside your WSL distro, as your normal user:

```bash
git clone https://github.com/romangurovich/wsl-factory.git ~/wsl-factory && cd ~/wsl-factory
./install.sh --check      # preflight only
./install.sh              # full install; asks for sudo once
```

The installer:

1. Runs preflight checks (WSL 2, systemd, distro, ports, network, disk).
2. Installs Node 24 and uv with [mise](https://mise.jdx.dev) (user-level, no global config changes), then `@openhands/agent-canvas`.
3. Installs Docker Engine (`docker.io`) and adds you to the `docker` group.
4. Installs Tailscale inside WSL and joins your tailnet. **Open the login link it prints.** For unattended installs, set `TS_AUTHKEY=tskey-...`.
5. Generates private keys in `~/.config/wsl-factory/agent-canvas.env` and installs `agent-canvas.service`.
6. Publishes the UI with Tailscale Serve. **The first time, Tailscale may print a link to enable HTTPS certificates for your tailnet.**
7. On the Windows side: registers a logon task that keeps the distro running, and adds a `factory` PowerShell command.

Then open the URL it prints, paste the backend key (`factory key`), and add your LLM key in Settings.

Re-running `./install.sh` is safe: it converges to the same state and keeps your keys.

### Options

| Flag / variable | Default | |
|---|---|---|
| `--hostname` / `FACTORY_HOSTNAME` | `factory` | Tailnet machine name |
| `--port` / `FACTORY_PORT` | `8000` | Loopback port behind Tailscale Serve |
| `--no-keepalive` / `FACTORY_KEEPALIVE=0` | on | Windows logon keep-alive task |
| `--no-shims` / `FACTORY_WIN_SHIMS=0` | on | `factory` PowerShell command |
| `FACTORY_WIN_BIN` | `%USERPROFILE%\bin` | Where the PowerShell command goes (added to user PATH) |
| `FACTORY_CANVAS_VERSION` | `1.48.0` | Agent Canvas version |
| `TS_AUTHKEY` | — | Join the tailnet without the browser login |

Settings are saved to `~/.config/wsl-factory/config`. See `config.example`.

## Everyday use

Works the same from WSL and PowerShell:

```
factory status      # one-screen health check
factory up          # bring it back after `wsl --shutdown`, an update, or a reboot before logon
factory open        # open the UI in your Windows browser
factory logs -f
factory key         # backend key for the login prompt
factory sandbox     # shell into the newest running conversation sandbox
factory sandbox list
factory share 5173  # publish a dev server from the newest sandbox at https://factory.<tailnet>.ts.net:5173
factory share list
factory update 1.49.0
factory keepalive off
factory doctor
```

The UI's Terminal tab only shows the agent's commands; you can't type into it. `factory sandbox` opens an interactive shell in a conversation's container, in its working directory, as the same user as the agent. With several running, `factory sandbox list` shows each one's ID and title; pass the first few characters of the ID (`factory sandbox 5110`). A sandbox only runs while its conversation is active; changes outside the workspace are lost when the container goes away.

### Seeing a sandbox's dev server

`factory share [ID] PORT` publishes a port from a conversation's sandbox at `https://<factory name>:PORT/`, tailnet only, with the same HTTPS certificate as the UI. It works for any project and needs nothing inside the sandbox: Tailscale Serve on the host proxies to the container's Docker IP.

```
factory share 5173              # newest sandbox, port 5173 -> https://factory.<tailnet>.ts.net:5173/
factory share 5110 3000         # sandbox whose ID starts with 5110
factory share 8080 --as 8443    # different public port (443 is the UI)
factory share list              # URL, state (ok / server not running / sandbox stopped), sandbox
factory share refresh           # re-point shares now (normally automatic)
factory share off 5173          # or --all
```

A share belongs to the conversation, not the container. `wsl-factory-shares.service` takes the URL down when the sandbox stops and re-points it when the sandbox comes back; you only have to start the dev server again. Ports that already have a Tailscale Serve mapping of your own are refused, and never changed or removed.

The server in the sandbox has to listen on `0.0.0.0`, not just localhost (`vite --host 0.0.0.0`, `next dev -H 0.0.0.0`, `python3 -m http.server --bind 0.0.0.0`); `factory share` checks and tells you. Dev servers that validate the `Host` header need the tailnet name allowed, e.g. Vite's `server.allowedHosts: ['.ts.net']`.

### Letting someone watch a conversation (experimental)

`factory invite LOGIN [ID]` lets one person follow one conversation live, read-only, under their own Tailscale login. They don't get the backend key.

```
factory invite dana@example.com 5110    # prints the link to send them
factory invite list
factory invite off dana@example.com     # also closes pages they have open
```

They need to be on your tailnet, or have [this machine shared with them](https://tailscale.com/kb/1084/sharing). They see the whole conversation, including what was said before the invite: your messages, the agent's messages, and the first line of each step (usually the command). They don't see command output, file contents, settings or other conversations. **If a secret was pasted into the chat or typed in a command, they can read it.** Links to ports shared with `factory share` also appear, but invites don't control those: anyone who can reach the machine can open them.

## Design decisions (and why)

- **One factory per Windows machine.** All WSL 2 distros share one network stack, so Docker or Tailscale running in two distros collide. Preflight refuses to install if another distro already runs them.
- **Tailscale inside WSL, not just on Windows.** WSL 2 sits behind NAT; a separate tailnet node with Tailscale Serve gives a stable HTTPS name without port proxies. `--accept-dns=false` leaves WSL's generated `resolv.conf` alone; `--operator=$USER` lets you run `tailscale serve` without sudo.
- **`--public --host 127.0.0.1`.** `--public` makes the UI ask for the backend key, but it also listens on all interfaces, including your tailnet IP as plain HTTP. Pinning to loopback makes Tailscale Serve the only way in. `OH_ALLOWED_HOSTS` is set to the tailnet name so Agent Canvas accepts proxied requests.
- **System unit with `User=`.** It picks up `docker` group membership on every start; a user unit keeps stale groups until you log out and back in.
- **Sandbox ports are shared from the host, not from inside the sandbox.** Running Tailscale in each sandbox would need an auth key in every container and a tailnet node per sandbox, and it dies when the sandbox restarts. The host already has a tailnet node and can reach container IPs, so one `tailscale serve` per port is enough. Agent Canvas replaces the container on a restart and Docker reuses IPs, so a small service follows Docker's start/stop events; otherwise an old URL could end up showing another conversation's server.
- **Guests get a separate page, not a filtered UI.** The backend key can run commands on the host, so guests never get it, and nothing they send is passed on to Agent Canvas. A small gateway reads the conversation itself and sends on only the fields it knows are safe; new event types are hidden until someone adds them. Tailscale Serve tells the gateway who is visiting and reaches it under a secret path, so other local programs can't pretend to be a guest.
- **Keep-alive task.** WSL shuts idle distros down. A logon task runs `wsl.exe -d <distro> --exec /bin/sleep infinity` under `conhost --headless`, so no window appears.
- **User PATH edited in the registry.** Writing the raw value back keeps `%VAR%` entries working (`setx` truncates and expands). A backup goes to `%LOCALAPPDATA%\wsl-factory`.

## Security notes

- The UI is reachable only from your tailnet, over HTTPS, and requires the backend key.
- Conversations run in their own containers, but **the Agent Canvas service itself runs on the host as you**, with your files, credentials and the Docker socket. Treat it like any tool you give shell access.
- `~/.config/wsl-factory/agent-canvas.env` holds the backend key and the key that encrypts stored settings. It's `chmod 600`; don't commit or share it.
- OpenHands documents per-conversation containers with Docker Desktop. Docker Engine inside WSL works, but is outside what OpenHands documents.

## Limits

- Runs only while you're logged in to Windows and the PC is awake. Set Windows sleep to "Never" if you want it always reachable.
- `wsl --shutdown` and WSL updates stop everything until `factory up` or your next logon.
- The WSL disk is a growable `.vhdx`: its cap can exceed what the Windows drive can back. `factory doctor` warns when that happens.

## Uninstall

```bash
factory uninstall            # service, Serve mapping, keep-alive task, PowerShell command, CLI
factory uninstall --purge    # also keys/settings and the Agent Canvas package
```

Docker, Tailscale and `~/.openhands` (your conversations) are left in place. `--leave-tailnet` logs the machine out of your tailnet; it stays listed as offline until you remove it in the Tailscale admin console (Machines).

## Tests

```bash
node --test 'test/*.test.mjs'    # Node 24; also needs jq, openssl and python3
shellcheck -x -P SCRIPTDIR bin/factory install.sh uninstall.sh lib/*.sh
```

Both run on every pull request. The script tests run the real `factory`, `install.sh` and `uninstall.sh` in a temporary home with fake system commands, so they're safe to run on a machine that has a factory.

## Documentation site

The site in `docs/` is built with [Starlight](https://starlight.astro.build) and hosted on Cloudflare Workers. It needs Node 22.23.4 or later.

```bash
cd docs && npm ci
npm run dev       # local preview with live reload
npm run build
```

`.github/workflows/docs.yml` builds the site on pull requests and deploys it to wsl-factory.com when a change to `docs/` reaches `main`. The deploy uses `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` from the repository's `docs` environment, which only `main` can use.

## License

MIT
