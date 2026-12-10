---
title: Your first conversation
description: Sign in, add your LLM key, and see what the agent builds.
---

## Sign in

Open the factory in your Windows browser:

```bash
factory open
```

On another device, go to the address that `factory url` prints. The device has to be signed in to your tailnet.

Agent Canvas asks for a backend key. Print it, then paste it in:

```bash
factory key
```

:::caution
Anyone who has this key and is on your tailnet can use your factory. Keep it out of chats and repositories.
:::

## Add your LLM key

In Agent Canvas, open **Settings** and add your LLM provider's API key.

## Give the agent something to build

Start a conversation. This prompt gives you something to open at the end:

```text title="Prompt"
Build a one-page site with Vite that shows a countdown to New Year.
In the Vite config, set server.host to '0.0.0.0' and
server.allowedHosts to ['.ts.net'].
Start the dev server on port 5173 and leave it running.
```

The two settings let the page open at your tailnet address. [Dev servers](/examples/dev-servers/) has the equivalents for other frameworks.

## Open what it built

When the agent says the server is running:

```bash
factory share 5173
```

```text title="Output"
https://factory.tail1234.ts.net:5173/  ->  New Year countdown page, port 5173 (tailnet only)
```

Open the address on any device in your tailnet. To take it down again:

```bash
factory share off 5173
```

## Where to go next

- [Everyday use](/guides/everyday/): start, stop and check on the factory
- [Open a shell in a sandbox](/guides/sandbox-shell/): look around or fix something by hand
- [Several conversations at once](/examples/several-conversations/): pick the one you mean
