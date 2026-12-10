#!/usr/bin/env bash
# Remove wsl-factory. Leaves Docker, Tailscale, and your conversation data unless asked.
set -euo pipefail

SRC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
for f in common windows sandbox share invite; do
  # shellcheck disable=SC1090
  . "$SRC/lib/$f.sh"
done
load_config

PURGE=0; LEAVE_TAILNET=0
while [ $# -gt 0 ]; do
  case "$1" in
    --purge)         PURGE=1 ;;
    --leave-tailnet) LEAVE_TAILNET=1 ;;
    -h|--help)
      cat <<EOF
Usage: uninstall.sh [--purge] [--leave-tailnet]
  --purge          Also delete keys/settings ($FACTORY_CONFIG_DIR) and the Agent Canvas npm package
  --leave-tailnet  Also log this machine out of your tailnet
Always kept: Docker and Tailscale packages, ~/.openhands (conversations, workspaces).
EOF
      exit 0 ;;
    *) die "unknown option: $1" ;;
  esac
  shift
done

step "Stopping and removing $FACTORY_SERVICE.service"
if [ -f "$FACTORY_SYSTEMD_DIR/$FACTORY_SERVICE.service" ]; then
  as_root systemctl disable --now "$FACTORY_SERVICE" 2>/dev/null || true
  as_root rm -f "$FACTORY_SYSTEMD_DIR/$FACTORY_SERVICE.service"
  as_root systemctl daemon-reload
fi

if [ -f "$FACTORY_SYSTEMD_DIR/$FACTORY_SHARES_SERVICE.service" ]; then
  as_root systemctl disable --now "$FACTORY_SHARES_SERVICE" 2>/dev/null || true
  as_root rm -f "$FACTORY_SYSTEMD_DIR/$FACTORY_SHARES_SERVICE.service"
  as_root systemctl daemon-reload
fi

if [ -f "$FACTORY_SYSTEMD_DIR/$FACTORY_GATEWAY_SERVICE.service" ]; then
  as_root systemctl disable --now "$FACTORY_GATEWAY_SERVICE" 2>/dev/null || true
  as_root rm -f "$FACTORY_SYSTEMD_DIR/$FACTORY_GATEWAY_SERVICE.service"
  as_root systemctl daemon-reload
fi

if have tailscale; then
  step "Removing Tailscale Serve mappings"
  if [ -s "$FACTORY_SHARES_FILE" ]; then
    ( cmd_share_off --all ) || warn "Some shared ports are still served (tailscale serve status)"
  fi
  if [ -s "$FACTORY_INVITES_FILE" ]; then
    ( cmd_invite off --all ) || warn "The guest port is still served (tailscale serve status)"
  fi
  rm -f "$FACTORY_SHARES_FILE.lock"
  tailscale serve --https=443 off 2>/dev/null || as_root tailscale serve --https=443 off 2>/dev/null || true
  if [ "$LEAVE_TAILNET" = 1 ]; then
    as_root tailscale logout || true
    info "Logged out. The machine stays listed (offline) until you remove it: Tailscale admin console > Machines."
  fi
fi

step "Removing Windows keep-alive task and PowerShell command"
remove_keepalive
remove_shim
info "Your user PATH entry for $FACTORY_WIN_BIN was left in place."

step "Removing the 'factory' command"
rm -f "$FACTORY_CLI_LINK"
rm -f "$FACTORY_LAUNCHER"
rm -rf "${FACTORY_SHARE_DIR:?}/lib" "${FACTORY_SHARE_DIR:?}/bin" "${FACTORY_SHARE_DIR:?}/windows" "${FACTORY_SHARE_DIR:?}/gateway" \
       "$FACTORY_SHARE_DIR/install.sh" "$FACTORY_SHARE_DIR/uninstall.sh" "$FACTORY_SHARE_DIR/VERSION"
rmdir "$FACTORY_SHARE_DIR" 2>/dev/null || true

if [ "$PURGE" = 1 ]; then
  step "Purging keys, settings and the Agent Canvas package"
  rm -rf "${FACTORY_CONFIG_DIR:?}"
  mise_bin="$HOME/.local/bin/mise"; have mise && mise_bin=$(command -v mise)
  [ -x "$mise_bin" ] && (cd "$HOME" && "$mise_bin" exec node@24 -- npm uninstall -g "$FACTORY_CANVAS_PKG") || true
else
  info "Kept keys and settings in $FACTORY_CONFIG_DIR (re-install reuses them; --purge removes them)."
fi

cat <<EOF

Removed. Left installed:
  - Docker and Tailscale:  sudo apt purge docker.io tailscale
  - Conversation data:     ~/.openhands
EOF
