#!/usr/bin/env bash
# wsl-factory installer: OpenHands Agent Canvas on WSL 2, reachable over Tailscale.
# Run inside your WSL distro as your normal user. Safe to re-run (it converges).
# shellcheck disable=SC2034,SC2154  # shared with lib/*.sh, which is sourced in a loop
set -euo pipefail

SRC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
for f in common preflight runtime docker tailscale canvas windows share invite; do
  # shellcheck disable=SC1090
  . "$SRC/lib/$f.sh"
done

usage() {
  cat <<EOF
Usage: ./install.sh [options]

  --hostname NAME   Tailnet machine name (default: factory)
  --port N          Local port for the UI behind Tailscale Serve (default: 8000)
  --no-keepalive    Don't create the Windows logon keep-alive task
  --no-shims        Don't install the 'factory' PowerShell command
  --check           Only run the preflight checks
  -h, --help

Environment: TS_AUTHKEY=tskey-... joins the tailnet without the browser login.
Settings are saved to $FACTORY_CONFIG_FILE and reused on re-runs.
EOF
}

CHECK_ONLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --hostname)     FACTORY_HOSTNAME=$2; shift ;;
    --port)         FACTORY_PORT=$2; shift ;;
    --no-keepalive) FACTORY_KEEPALIVE=0 ;;
    --no-shims)     FACTORY_WIN_SHIMS=0 ;;
    --check)        CHECK_ONLY=1 ;;
    -h|--help)      usage; exit 0 ;;
    *)              usage; die "unknown option: $1" ;;
  esac
  shift
done
load_config

[[ "$FACTORY_PORT" =~ ^[0-9]+$ ]] || die "--port must be a number"
[[ "$FACTORY_HOSTNAME" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]] || die "--hostname must be lowercase letters, digits and dashes"

if ! run_preflight; then
  echo
  die "Fix the ✘ items above, then re-run ./install.sh"
fi
[ "$CHECK_ONLY" = 1 ] && exit 0

step "Installing wsl-factory for distro '$FACTORY_DISTRO' as '$FACTORY_HOSTNAME'"
info "You'll be asked for your sudo password once."
sudo true   # caches credentials; unlike `sudo -v`, honors NOPASSWD rules
# Keep the sudo timestamp fresh for long steps (package installs, Tailscale login).
( while kill -0 $$ 2>/dev/null; do sudo -n true 2>/dev/null; sleep 45; done ) &
SUDO_KEEPER=$!
trap 'kill "$SUDO_KEEPER" 2>/dev/null || true' EXIT

install_base_packages
install_runtime
install_docker
install_tailscale
join_tailnet

step "Installing the 'factory' command"
if [ "$SRC" != "$FACTORY_SHARE_DIR" ]; then
  mkdir -p "$FACTORY_SHARE_DIR"
  rm -rf "${FACTORY_SHARE_DIR:?}/lib" "${FACTORY_SHARE_DIR:?}/bin" "${FACTORY_SHARE_DIR:?}/windows" "${FACTORY_SHARE_DIR:?}/gateway"
  cp -R "$SRC/lib" "$SRC/bin" "$SRC/windows" "$SRC/gateway" "$SRC/install.sh" "$SRC/uninstall.sh" "$SRC/VERSION" "$FACTORY_SHARE_DIR/"
fi
mkdir -p "$(dirname "$FACTORY_CLI_LINK")"
ln -sfn "$FACTORY_SHARE_DIR/bin/factory" "$FACTORY_CLI_LINK"
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) if grep -qs '\.local/bin' "$HOME/.profile"; then
       info "open a new terminal to use 'factory' (your ~/.profile adds ~/.local/bin once it exists)"
     else
       warn "$HOME/.local/bin isn't on your PATH; add it to use 'factory'"
     fi ;;
esac
save_config

write_canvas_env
write_launcher
install_service
wait_for_canvas
publish_serve
install_share_watcher
install_gateway

if win_available; then resolve_win_bin; fi
save_config
install_keepalive
install_shim

echo
"$FACTORY_CLI_LINK" status || true
cat <<EOF

${_c_b}Done.${_c_0} Open ${_c_b}https://$FACTORY_DNS${_c_0} from any device on your tailnet.
  1. Paste the backend key when asked:   factory key
  2. In Settings, add your LLM provider's API key.

Manage it with:  factory status | up | down | logs | open | doctor   (also from PowerShell)
EOF
