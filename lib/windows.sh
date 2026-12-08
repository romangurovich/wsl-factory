# shellcheck shell=bash
# Windows side: a logon keep-alive task (WSL shuts down idle distros) and a PowerShell shim.

# Escape a value for a single-quoted PowerShell string.
_ps_quote() { printf "%s" "${1//\'/\'\'}"; }

install_keepalive() {
  [ "$FACTORY_KEEPALIVE" = 1 ] || { info "keep-alive disabled (FACTORY_KEEPALIVE=0)"; return 0; }
  win_available || { warn "powershell.exe not reachable; skipping keep-alive task"; return 0; }
  step "Windows keep-alive task '$FACTORY_TASK'"
  # conhost --headless keeps wsl.exe from opening a console window.
  ps_script "$FACTORY_DISTRO" "$FACTORY_TASK" <<'PS'
param($Distro, $TaskName)
$ErrorActionPreference = 'Stop'
$user = "$env:USERDOMAIN\$env:USERNAME"
$action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\conhost.exe" `
  -Argument "--headless $env:SystemRoot\System32\wsl.exe -d $Distro --exec /bin/sleep infinity"
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
  -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) `
  -MultipleInstances IgnoreNew -StartWhenAvailable
Register-ScheduledTask -TaskName $TaskName -Description "Keeps WSL distro $Distro running for wsl-factory." `
  -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
Start-ScheduledTask -TaskName $TaskName
"    registered and started (runs at every logon)"
PS
}

remove_keepalive() {
  win_available || return 0
  ps_run "Unregister-ScheduledTask -TaskName '$(_ps_quote "$FACTORY_TASK")' -Confirm:\$false -ErrorAction SilentlyContinue" >/dev/null
}

keepalive_state() {
  win_available || { echo "unavailable"; return; }
  local s
  s=$(ps_run "(Get-ScheduledTask -TaskName '$(_ps_quote "$FACTORY_TASK")' -ErrorAction SilentlyContinue).State")
  echo "${s:-not installed}"
}

start_keepalive() {
  win_available || return 0
  ps_run "Start-ScheduledTask -TaskName '$(_ps_quote "$FACTORY_TASK")'" >/dev/null
}

resolve_win_bin() {
  [ -n "$FACTORY_WIN_BIN" ] || FACTORY_WIN_BIN="$(win_userprofile)\\bin"
}

install_shim() {
  [ "$FACTORY_WIN_SHIMS" = 1 ] || { info "PowerShell shim disabled (FACTORY_WIN_SHIMS=0)"; return 0; }
  win_available || { warn "powershell.exe not reachable; skipping PowerShell shim"; return 0; }
  resolve_win_bin
  step "PowerShell command '$FACTORY_SHIM_NAME' in $FACTORY_WIN_BIN"
  local udir shim
  udir=$(wslpath -u "$FACTORY_WIN_BIN")
  mkdir -p "$udir"
  shim=$(<"$FACTORY_SHARE_DIR/windows/factory.ps1")
  shim=${shim//__DISTRO__/$(_ps_quote "$FACTORY_DISTRO")}
  shim=${shim//__TASK__/$(_ps_quote "$FACTORY_TASK")}
  shim=${shim//__CLI__/$(_ps_quote "$FACTORY_CLI_LINK")}
  printf '%s\n' "$shim" | sed 's/$/\r/' > "$udir/$FACTORY_SHIM_NAME.ps1"   # CRLF for Windows
  ps_script "$FACTORY_WIN_BIN" <<'PS'
param($Dir)
$ErrorActionPreference = 'Stop'
$key = Get-Item 'HKCU:\Environment'
$raw = $key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
if (($raw -split ';') -contains $Dir) { "    $Dir already on your user PATH"; return }
$kind = if ($raw) { $key.GetValueKind('Path') } else { 'ExpandString' }
$backup = Join-Path $env:LOCALAPPDATA 'wsl-factory'
New-Item -ItemType Directory -Force $backup | Out-Null
Set-Content (Join-Path $backup "user-path-backup-$(Get-Date -Format yyyyMMdd-HHmmss).txt") $raw
# Write the raw value back so %VAR% entries keep working.
Set-ItemProperty 'HKCU:\Environment' -Name Path -Value (($raw.TrimEnd(';') + ";$Dir").TrimStart(';')) -Type $kind
# Broadcast WM_SETTINGCHANGE so newly opened terminals see it.
[Environment]::SetEnvironmentVariable('WSL_FACTORY_REFRESH', '1', 'User')
[Environment]::SetEnvironmentVariable('WSL_FACTORY_REFRESH', $null, 'User')
"    added $Dir to your user PATH (open a new terminal); backup in $backup"
PS
}

remove_shim() {
  win_available || return 0
  resolve_win_bin
  local udir
  udir=$(wslpath -u "$FACTORY_WIN_BIN")
  rm -f "${udir:?}/${FACTORY_SHIM_NAME:?}.ps1"
}
