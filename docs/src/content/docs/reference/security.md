---
title: Security
description: Who can reach your factory, what agents can touch, and which files to protect.
---

## Who can reach it

- **The UI** is available only on your tailnet, over HTTPS, and asks for the backend key.
- **Shared ports** are available only on your tailnet, but **don't ask for the key**. Anyone whose Tailscale access lets them reach the factory can open them. Stop a share when you're done with it.

If other people use your tailnet, use Tailscale's access controls to decide who can reach this machine.

## What agents can touch

Conversations run in their own containers. **The Agent Canvas service itself runs in WSL as you**, with access to your files, your credentials and Docker. Access to Docker is effectively root access to the distro, and WSL can normally reach your Windows files too.

Treat the factory like any tool you give a shell on your machine:

- Give agents credentials made for the job, with the least access that works.
- Review changes before you merge or deploy them.

## Files to protect

`~/.config/wsl-factory/agent-canvas.env` holds the backend key and the key that encrypts your stored settings. Only your user can read it. Don't commit it or paste it anywhere.

## What OpenHands supports

OpenHands documents per-conversation containers with Docker Desktop. wsl-factory uses Docker Engine inside WSL, which works but is outside what OpenHands documents.

## Report a problem

wsl-factory is an independent project and isn't affiliated with OpenHands or Tailscale. Report bugs in [GitHub issues](https://github.com/romangurovich/wsl-factory/issues). Leave out keys and anything else private.
