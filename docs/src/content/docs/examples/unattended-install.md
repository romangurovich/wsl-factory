---
title: Install without prompts
description: Use a Tailscale auth key and your own settings to set up a factory from a script.
---

With an auth key, the installer joins your tailnet without a browser login.

## 1. Prepare your tailnet

In the Tailscale admin console:

- Turn on **HTTPS certificates** on the DNS page. Otherwise the installer waits for you to do it.
- Create an **auth key** under **Settings > Keys**. A one-time key is enough.

## 2. Run the installer

This reads the key without showing it or saving it in your shell history:

```bash
cd ~/wsl-factory
read -rsp 'Tailscale auth key: ' TS_AUTHKEY && export TS_AUTHKEY
./install.sh --hostname workshop --port 8100
unset TS_AUTHKEY
```

The factory is then at `https://workshop.<your-tailnet>.ts.net`.

The installer still uses sudo. To run it with nobody at the keyboard, your user needs passwordless sudo, and your script has to supply `TS_AUTHKEY` from a secret store.

## Linux side only

To leave Windows alone, skip the keep-alive task and the PowerShell command:

```bash
./install.sh --no-keepalive --no-shims
```

WSL may then shut down when no terminal is open, and the factory goes with it.

These choices are saved and used again the next time you run the installer. See [Configuration](/reference/configuration/).
