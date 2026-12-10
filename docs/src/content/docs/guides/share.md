---
title: Share a sandbox port
description: Open a dev server from a conversation's sandbox on any device in your tailnet.
---

`factory share` gives a port inside a sandbox its own HTTPS address. Only devices on your tailnet can open it.

```bash
factory share 5173
```

```text title="Output"
https://factory.tail1234.ts.net:5173/  ->  Build a landing page, port 5173 (tailnet only)
```

## Get the server ready

Two things commonly get in the way:

1. **The server has to listen on `0.0.0.0`.** Many dev servers listen only on localhost, which can't be reached from outside the container. `factory share` checks this and tells you.
2. **Some servers reject names they don't know.** Vite, Next.js and Django need your tailnet name allowed in their config.

[Dev servers](/examples/dev-servers/) has the exact settings for each.

## Choose the conversation and port

```bash
factory share 3000              # port 3000 in the newest sandbox
factory share 5110 3000         # in the sandbox whose ID starts with 5110
factory share 8080 --as 8443    # port 8080, published on 8443
```

`factory sandbox list` shows the IDs. Use `--as` when the port is already taken, for example by another conversation. Port 443 is the factory's UI.

## See what's shared

```bash
factory share list
```

```text title="Output"
URL                                          PORT   STATE                SANDBOX   TITLE
https://factory.tail1234.ts.net:5173/        5173   ok                   51101628  Build a landing page
https://factory.tail1234.ts.net:8443/        8080   server not running   9c2e07b4  Fix the flaky import test
```

| State | Meaning | What to do |
|---|---|---|
| `ok` | The server is listening. | Open the URL. |
| `server not running` | The sandbox is up, but nothing listens on the port. | Start the server. |
| `localhost only` | The server listens only inside the container. | Restart it on `0.0.0.0`. |
| `sandbox stopped` | The conversation isn't active, so the URL is down. | Open or message the conversation, then start the server. |
| `stale (refresh)` | The URL doesn't match the sandbox's current address. | Run `factory share refresh`. |
| `port taken` | Another Tailscale Serve mapping now uses the port. | Stop the share, then share again with `--as`. |

## When a sandbox restarts

A share belongs to the conversation, not the container. When the sandbox stops, the URL goes down. When it comes back, the URL points to the new container, and you only have to start the dev server again.

## Stop sharing

```bash
factory share off 5173
factory share off --all
```

Only shares made with `factory share` are removed. Tailscale Serve mappings you made yourself are never changed.
