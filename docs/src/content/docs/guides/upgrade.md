---
title: Upgrade
description: Update wsl-factory itself, or the Agent Canvas version it runs.
---

:::caution
Both upgrades restart Agent Canvas, which interrupts running conversations. Dev servers in sandboxes stop too. Let your agents finish first.
:::

## Upgrade wsl-factory

```bash
cd ~/wsl-factory
git pull
./install.sh
```

Running the installer again is safe. It keeps your keys, settings and conversations. Check the [release notes](https://github.com/romangurovich/wsl-factory/releases) for what changed.

## Change the Agent Canvas version

wsl-factory installs a specific Agent Canvas version: 1.48.0, the one it's tested with. To move to another:

```bash
factory update 1.49.0
```

The version is saved, so later installs keep it. To go back, run the same command with the old version.

## See what you're running

```bash
factory version                                        # wsl-factory
grep CANVAS_VERSION ~/.config/wsl-factory/config       # Agent Canvas
```
