---
title: Open a shell in a sandbox
description: Type commands in the same container, folder and user as your agent.
---

Each conversation runs in its own Docker container, called a sandbox. The Terminal tab in the UI shows the agent's commands, but you can't type into it. For that, use:

```bash
factory sandbox
```

You get a shell in the conversation's working directory, as the same user as the agent. Type `exit` to leave; the sandbox keeps running.

## Pick a conversation

With several running, `factory sandbox` opens the newest. List them to choose another:

```bash
factory sandbox list
```

```text title="Output"
ID         UP               TITLE
51101628   4 hours ago      Build a landing page
9c2e07b4   2 days ago       Fix the flaky import test
```

Pass the first few characters of the ID:

```bash
factory sandbox 9c2e
```

## Run one command

`factory sandbox` reads standard input, so you can pipe a command in from WSL:

```bash
echo 'git status --short && git diff --stat' | factory sandbox 9c2e
```

## What lasts and what doesn't

- A sandbox runs only while its conversation is active. If yours isn't listed, open the conversation or send it a message.
- Files in the workspace are kept.
- Changes anywhere else in the container, such as tools you install globally, are lost when it's replaced.
