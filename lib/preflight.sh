# shellcheck shell=bash
# Preflight checks ("factory doctor"). Prints a checklist; returns 1 if any hard check fails.

# Is $1 (a TCP port) bound by something other than our own service?
_port_foreign() {
  local port=$1 pids p
  [ -z "$(ss -ltnH "sport = :$port" 2>/dev/null)" ] && return 1      # free
  pids=$(ss -ltnpH "sport = :$port" 2>/dev/null | grep -o 'pid=[0-9]*' | cut -d= -f2 | sort -u)
  if [ -z "$pids" ]; then
    # Owner not visible to us (another user's process): ours only if our service is running.
    systemctl is-active -q "$FACTORY_SERVICE" 2>/dev/null && return 1
    return 0
  fi
  for p in $pids; do
    # Ours if the listener lives in the service's cgroup.
    grep -q "/$FACTORY_SERVICE.service" "/proc/$p/cgroup" 2>/dev/null || return 0
  done
  return 1
}

run_preflight() {
  local fail=0 os_id codename mem_gb avail_gb
  echo "Preflight checks"

  # WSL 2 + systemd
  if [ -n "${WSL_DISTRO_NAME:-}" ] && grep -qi microsoft /proc/sys/kernel/osrelease; then
    check_ok "wsl" "WSL 2 distro '$WSL_DISTRO_NAME'"
  else
    check_bad "wsl" "not running inside WSL 2"; fail=1
  fi
  if [ "$(ps -p 1 -o comm= 2>/dev/null)" = systemd ]; then
    check_ok "systemd" "enabled"
  else
    check_bad "systemd" "off — add '[boot]\\nsystemd=true' to /etc/wsl.conf, then 'wsl --shutdown' from Windows"; fail=1
  fi

  # Distro family + Tailscale package availability
  # shellcheck disable=SC1091
  os_id=$(. /etc/os-release; echo "${ID:-}"); codename=$(. /etc/os-release; echo "${VERSION_CODENAME:-}")
  if [[ "$os_id" == ubuntu || "$os_id" == debian ]] && [ -n "$codename" ]; then
    check_ok "distro" "$os_id $codename"
    if have tailscale || curl -fsI -m 10 "https://pkgs.tailscale.com/stable/$os_id/$codename.noarmor.gpg" >/dev/null 2>&1; then
      check_ok "tailscale pkg" "available for $codename"
    else
      check_bad "tailscale pkg" "no Tailscale packages for $os_id/$codename (or no network)"; fail=1
    fi
  else
    check_bad "distro" "${os_id:-unknown} — only Ubuntu and Debian are supported"; fail=1
  fi

  # sudo
  if [ "$(id -u)" -eq 0 ]; then
    check_bad "user" "run as your normal user, not root (sudo is used where needed)"; fail=1
  elif have sudo; then
    check_ok "sudo" "available"
  else
    check_bad "sudo" "not installed"; fail=1
  fi

  # One factory per WSL VM: all WSL 2 distros share one network stack.
  if ip link show tailscale0 >/dev/null 2>&1 && ! systemctl is-active -q tailscaled 2>/dev/null; then
    check_bad "network" "tailscale0 exists but tailscaled isn't running here — another WSL distro runs Tailscale (WSL 2 distros share one network stack). Stop it there first."; fail=1
  elif ip link show docker0 >/dev/null 2>&1 && ! systemctl is-active -q docker 2>/dev/null; then
    check_bad "network" "docker0 exists but Docker isn't running here — another WSL distro runs (or ran) Docker (WSL 2 distros share one network stack). Stop it there, then: sudo ip link delete docker0"; fail=1
  else
    check_ok "network" "no other distro running Docker/Tailscale"
  fi

  # Ports
  local port busy=()
  for port in "$FACTORY_PORT" "${FACTORY_INTERNAL_PORTS[@]}"; do
    _port_foreign "$port" && busy+=("$port")
  done
  if [ ${#busy[@]} -eq 0 ]; then
    check_ok "ports" "$FACTORY_PORT, ${FACTORY_INTERNAL_PORTS[*]} free (or ours)"
  else
    check_bad "ports" "in use by something else: ${busy[*]} (set FACTORY_PORT to move the UI port)"; fail=1
  fi

  # Windows interop
  if win_available; then
    check_ok "windows" "PowerShell reachable (keep-alive task + shims possible)"
  else
    check_warn "windows" "powershell.exe not reachable — Windows keep-alive and shims will be skipped"
  fi

  # Resources
  mem_gb=$(awk '/MemTotal/{printf "%d", $2/1048576}' /proc/meminfo)
  if [ "$mem_gb" -ge 8 ]; then check_ok "memory" "${mem_gb} GB"; else check_warn "memory" "${mem_gb} GB — 8 GB+ recommended"; fi
  avail_gb=$(df -BG --output=avail / | tail -1 | tr -dc 0-9)
  if [ "$avail_gb" -ge 50 ]; then
    check_ok "disk" "${avail_gb} GB free in WSL disk"
  else
    check_warn "disk" "${avail_gb} GB free — raise the cap: wsl --manage $FACTORY_DISTRO --resize <size>"
  fi
  _check_host_drive

  return $fail
}

# The WSL disk is a growable .vhdx: its cap can exceed what the Windows drive can back.
_check_host_drive() {
  win_available || return 0
  local out base free_gb cap_gb used_gb
  out=$(ps_script "$FACTORY_DISTRO" <<'PS'
param($Distro)
$k = Get-ChildItem HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss |
     Where-Object { (Get-ItemProperty $_.PSPath).DistributionName -eq $Distro } | Select-Object -First 1
if (-not $k) { return }
$base = (Get-ItemProperty $k.PSPath).BasePath -replace '^\\\\\?\\', ''
$drive = (Split-Path -Qualifier $base).TrimEnd(':')
$free = (Get-PSDrive $drive).Free
"$base|$([math]::Floor($free/1GB))"
PS
)
  base=${out%%|*}; free_gb=${out##*|}
  [[ "$free_gb" =~ ^[0-9]+$ ]] || return 0
  cap_gb=$(df -BG --output=size / | tail -1 | tr -dc 0-9)
  used_gb=$(df -BG --output=used / | tail -1 | tr -dc 0-9)
  if [ $((cap_gb - used_gb)) -gt "$free_gb" ]; then
    check_warn "host drive" "$base: ${free_gb} GB free on Windows, less than the $((cap_gb - used_gb)) GB WSL thinks it has"
  else
    check_ok "host drive" "$base: ${free_gb} GB free on Windows"
  fi
}
