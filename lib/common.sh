# shellcheck shell=bash
# shellcheck disable=SC2034  # these are used by the scripts that source this file
# shellcheck disable=SC2016  # $env: in single quotes is for PowerShell
# Shared helpers: logging, config, root and Windows (PowerShell) bridges.

FACTORY_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/wsl-factory"
FACTORY_CONFIG_FILE="$FACTORY_CONFIG_DIR/config"
FACTORY_ENV_FILE="$FACTORY_CONFIG_DIR/agent-canvas.env"
FACTORY_SHARE_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/wsl-factory"
FACTORY_LAUNCHER="$FACTORY_SHARE_DIR/run-agent-canvas.sh"
FACTORY_CLI_LINK="$HOME/.local/bin/factory"
FACTORY_SERVICE="agent-canvas"
FACTORY_SYSTEMD_DIR="${FACTORY_SYSTEMD_DIR:-/etc/systemd/system}"   # only the tests change this
FACTORY_CANVAS_PKG="@openhands/agent-canvas"
# Agent Canvas' internal backends (not configurable in 1.48.0).
FACTORY_INTERNAL_PORTS=(18000 18001)

# ---------- output ----------
if [ -t 1 ]; then
  _c_b=$'\033[1m'; _c_g=$'\033[32m'; _c_r=$'\033[31m'; _c_y=$'\033[33m'; _c_c=$'\033[36m'; _c_0=$'\033[0m'
else
  _c_b=; _c_g=; _c_r=; _c_y=; _c_c=; _c_0=
fi
step()  { printf '\n%s==> %s%s\n' "$_c_b$_c_c" "$*" "$_c_0"; }
info()  { printf '    %s\n' "$*"; }
warn()  { printf '%s!%s   %s\n' "$_c_y" "$_c_0" "$*" >&2; }
die()   { printf '%s✘%s   %s\n' "$_c_r" "$_c_0" "$*" >&2; exit 1; }
check_ok()   { printf '  %s✔%s %-14s %s\n' "$_c_g" "$_c_0" "$1" "$2"; }
check_warn() { printf '  %s!%s %-14s %s\n' "$_c_y" "$_c_0" "$1" "$2"; }
check_bad()  { printf '  %s✘%s %-14s %s\n' "$_c_r" "$_c_0" "$1" "$2"; }

have() { command -v "$1" >/dev/null 2>&1; }

# ---------- config ----------
# Precedence: environment > saved config file > defaults.
FACTORY_VARS=(FACTORY_HOSTNAME FACTORY_PORT FACTORY_DISTRO FACTORY_TASK FACTORY_KEEPALIVE
              FACTORY_WIN_SHIMS FACTORY_WIN_BIN FACTORY_SHIM_NAME FACTORY_CANVAS_VERSION FACTORY_GATEWAY_PORT)
load_config() {
  local -A from_env=()
  local v
  for v in "${FACTORY_VARS[@]}"; do [ -n "${!v:-}" ] && from_env[$v]="${!v}"; done
  # shellcheck disable=SC1090
  [ -f "$FACTORY_CONFIG_FILE" ] && . "$FACTORY_CONFIG_FILE"
  for v in "${!from_env[@]}"; do printf -v "$v" '%s' "${from_env[$v]}"; done
  FACTORY_HOSTNAME="${FACTORY_HOSTNAME:-factory}"
  FACTORY_PORT="${FACTORY_PORT:-8000}"
  FACTORY_DISTRO="${FACTORY_DISTRO:-${WSL_DISTRO_NAME:-}}"
  FACTORY_TASK="${FACTORY_TASK:-WSL Factory Keep-Alive ($FACTORY_DISTRO)}"
  FACTORY_KEEPALIVE="${FACTORY_KEEPALIVE:-1}"
  FACTORY_WIN_SHIMS="${FACTORY_WIN_SHIMS:-1}"
  FACTORY_WIN_BIN="${FACTORY_WIN_BIN:-}"          # resolved from %USERPROFILE% when empty
  FACTORY_SHIM_NAME="${FACTORY_SHIM_NAME:-factory}"
  FACTORY_CANVAS_VERSION="${FACTORY_CANVAS_VERSION:-1.48.0}"
  FACTORY_GATEWAY_PORT="${FACTORY_GATEWAY_PORT:-8444}"
}

save_config() {
  mkdir -p "$FACTORY_CONFIG_DIR"
  local v
  {
    echo "# wsl-factory settings (written by install.sh; edit and re-run install.sh to apply)"
    for v in "${FACTORY_VARS[@]}"; do printf '%s=%q\n' "$v" "${!v}"; done
  } > "$FACTORY_CONFIG_FILE"
}

# ---------- root ----------
as_root() { if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo "$@"; fi; }
# Write stdin to a root-owned file.
root_write() { as_root tee "$1" >/dev/null; }

# ---------- Windows bridge ----------
win_available() { have powershell.exe; }
# Run a PowerShell one-liner; strips CRs.
# stdin is /dev/null: powershell.exe otherwise swallows the caller's stdin (e.g. a heredoc).
ps_run() { powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "$1" </dev/null 2>&1 | tr -d '\r'; }
# Run a multi-line PowerShell script given on stdin (via a temp .ps1 in %TEMP%).
ps_script() {
  local wtemp utemp name rc
  wtemp=$(ps_run '$env:TEMP')
  utemp=$(wslpath -u "$wtemp")
  name="wsl-factory-$$-$RANDOM.ps1"
  cat > "$utemp/$name"
  powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$wtemp\\$name" "$@" </dev/null 2>&1 | tr -d '\r'
  rc=${PIPESTATUS[0]}
  rm -f "${utemp:?}/${name:?}"
  return "$rc"
}
win_userprofile() { ps_run '$env:USERPROFILE'; }

# ---------- Tailscale ----------
ts_dns_name() { tailscale status --json 2>/dev/null | jq -r '.Self.DNSName // empty' | sed 's/\.$//'; }
ts_ip()       { tailscale status --json 2>/dev/null | jq -r '.Self.TailscaleIPs[0] // empty'; }
ts_state()    { tailscale status --json 2>/dev/null | jq -r '.BackendState // empty'; }
