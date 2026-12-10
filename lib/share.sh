# shellcheck shell=bash
# Publish a port from a conversation sandbox on your tailnet, e.g. a dev server on 5173 at
# https://factory.<tailnet>.ts.net:5173. Tailscale Serve (tailnet only, HTTPS) on this machine
# proxies to the container's Docker bridge IP, so sandboxes need no Tailscale, keys or published
# ports. The server inside the sandbox must listen on 0.0.0.0, not only on localhost.
#
# When a sandbox restarts, Agent Canvas replaces its container: new name, new IP, and the old IP can
# go to another conversation. So shares are recorded by conversation ID, and a small service
# (`factory share watch`) re-points them when a sandbox starts and takes the URL down when it stops.

FACTORY_SHARES_FILE="$FACTORY_CONFIG_DIR/shares"
FACTORY_SHARES_SERVICE="wsl-factory-shares"

# One share per line: <https port> <conversation id, hex> <sandbox port> <target>
# target is the Serve proxy we last set ("http://ip:port"), or "-" while the sandbox is stopped.
# A Serve mapping with any other target isn't ours, and is never changed or removed.

share_usage() {
  cat <<USAGE
Usage: factory share [ID] PORT [--as HTTPS_PORT]   publish PORT from a sandbox (newest by default)
       factory share list                          shares and whether they reach their server
       factory share refresh                       re-point shares now (normally automatic)
       factory share off PORT... | --all           stop sharing

The URL is https://<factory name>:HTTPS_PORT/ (HTTPS_PORT defaults to PORT; 443 is the factory UI).
The server inside the sandbox must listen on 0.0.0.0, e.g. 'vite --host 0.0.0.0'.
USAGE
}

_is_port() { [[ $1 =~ ^[1-9][0-9]{0,4}$ ]] && [ "$1" -le 65535 ]; }

# Run a function while holding the shares lock (the CLI and the watcher both edit shares).
share_locked() {
  mkdir -p "$FACTORY_CONFIG_DIR"
  ( flock -w 30 9 || die "Another 'factory share' is still running"; "$@" ) 9>"$FACTORY_SHARES_FILE.lock"
}

# Running sandboxes, newest first: "<conversation id, hex> <container ip> <container id>".
sandbox_addrs() {
  local ids
  ids=$(docker ps -q --filter "name=^$SANDBOX_PREFIX") || return 1
  [ -n "$ids" ] || return 0
  # A container can vanish between the two calls; inspect still prints the others.
  # shellcheck disable=SC2086
  { docker inspect --format '{{.Id}}|{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}|{{range .Mounts}}{{.Destination}} {{end}}' $ids 2>/dev/null || true; } |
    awk -F'|' -v m="$SANDBOX_CONV_MOUNT" '{
      split($2, ip, " "); n = split($3, dst, " "); id = ""
      for (i = 1; i <= n; i++) if (index(dst[i], m) == 1) id = substr(dst[i], length(m) + 1)
      gsub(/-/, "", id)
      if (id != "" && ip[1] ~ /^[0-9.]+$/) print tolower(id), ip[1], $1
    }'
}

# How a container listens on PORT: "all" (0.0.0.0 or ::), "local" (only a specific address such
# as 127.0.0.1), or nothing. Reads /proc, so it needs no tools inside the image.
container_listen() {
  docker exec "$1" cat /proc/net/tcp /proc/net/tcp6 2>/dev/null </dev/null |
    awk -v p="$(printf '%04X' "$2")" '
      $4 == "0A" { split($2, a, ":"); if (a[2] == p) { if (a[1] ~ /^0+$/) all = 1; else local_ = 1 } }
      END { if (all) print "all"; else if (local_) print "local" }'
}

# Every port Tailscale Serve uses: "<port> <proxy target>", or "<port> other" for anything that
# isn't a single proxy at "/" (path handlers, files, raw TCP).
serve_targets() {
  local json
  json=$(tailscale serve status --json 2>/dev/null) || return 1
  jq -r '., (.Foreground // {} | .[]) | . as $c | (.TCP // {} | keys[]) as $p
    | [($c.Web // {}) | to_entries[] | select(.key | endswith(":" + $p)) | .value.Handlers // {} | to_entries[]] as $h
    | "\($p) \(if ($h | length) == 1 and $h[0].key == "/" then $h[0].value.Proxy // "other" else "other" end)"' <<<"$json"
}

_lookup() { awk -v k="$1" '$1 == k { print $2; exit }' <<<"$2"; }  # key, "key value" lines

serve_on()  { tailscale serve --bg --https="$1" "$2" </dev/null >/dev/null; }
serve_off() { tailscale serve --https="$1" off </dev/null >/dev/null; }

share_write() {  # lines...
  local tmp="$FACTORY_SHARES_FILE.tmp"
  if [ $# -eq 0 ]; then rm -f "$FACTORY_SHARES_FILE"; return; fi
  printf '%s\n' "$@" > "$tmp" && mv "$tmp" "$FACTORY_SHARES_FILE"
}

# Make Serve match the recorded shares. Prints what it changed; non-zero if something is left wrong.
# A restarted sandbox is re-pointed even before its server is back: it's the right container, and
# the URL starts working as soon as the server does.
_share_sync() {
  [ -s "$FACTORY_SHARES_FILE" ] || return 0
  local addrs targets https id port target ip want now lines=() bad=0
  addrs=$(sandbox_addrs) || { warn "Docker isn't reachable"; return 1; }
  targets=$(serve_targets) || { warn "Tailscale isn't reachable"; return 1; }
  while read -r https id port target; do
    [ -n "$target" ] || continue
    ip=$(_lookup "$id" "$addrs")
    now=$(_lookup "$https" "$targets")
    want=-; [ -z "$ip" ] || want="http://$ip:$port"
    if [ -n "$now" ] && [ "$now" != "$target" ] && [ "$now" != "$want" ]; then
      warn ":$https now belongs to another Tailscale Serve mapping ($now); left alone"
      bad=1
    elif [ "$want" = - ]; then
      if [ -z "$now" ]; then target=-
      elif serve_off "$https"; then target=-; info ":$https off (sandbox ${id:0:8} stopped)"
      else warn "couldn't turn off :$https"; bad=1; fi
    elif [ "$now" = "$want" ]; then target=$want
    elif serve_on "$https" "$want"; then target=$want; info ":$https -> sandbox ${id:0:8}, $ip:$port"
    else warn "couldn't serve :$https"; bad=1; fi
    lines+=("$https $id $port $target")
  done < "$FACTORY_SHARES_FILE"
  share_write "${lines[@]}"
  return $bad
}

_share_add() {  # https_port conversation_id port target
  local targets now old='' line lines=()
  targets=$(serve_targets) || die "Tailscale isn't reachable (factory status)"
  now=$(_lookup "$1" "$targets")
  if [ -s "$FACTORY_SHARES_FILE" ]; then
    while read -r line; do
      if [ "${line%% *}" = "$1" ]; then old=$line; else lines+=("$line"); fi
    done < "$FACTORY_SHARES_FILE"
  fi
  if [ -n "$now" ] && [ "$now" != "${old##* }" ]; then
    die "Port $1 already has a Tailscale Serve mapping ($now); pick another with --as"
  fi
  if [ -n "$old" ]; then
    read -r _ old _ <<<"$old"
    [ "$old" = "$2" ] || warn "Replacing the share of sandbox ${old:0:8} on :$1"
  fi
  serve_on "$1" "$4" || die "tailscale serve failed"
  share_write "${lines[@]}" "$1 $2 $3 $4"
}

_share_off() {  # ports...
  local targets https id port target now lines=() bad=0
  targets=$(serve_targets) || die "Tailscale isn't reachable (factory status)"
  while read -r https id port target; do
    if [[ " $* " == *" $https "* ]]; then
      now=$(_lookup "$https" "$targets")
      if [ -z "$now" ] || [ "$now" != "$target" ]; then
        [ -z "$now" ] || warn ":$https now belongs to another Tailscale Serve mapping ($now); left that alone"
        info "stopped sharing :$https"; continue
      elif serve_off "$https"; then info "stopped sharing :$https"; continue
      else warn "couldn't turn off :$https"; bad=1; fi
    fi
    lines+=("$https $id $port $target")
  done < "$FACTORY_SHARES_FILE"
  share_write "${lines[@]}"
  return $bad
}

share_watcher_active() { systemctl is-active -q "$FACTORY_SHARES_SERVICE" 2>/dev/null; }

share_need_docker() { docker info >/dev/null 2>&1 || die "Docker isn't reachable from this shell (factory status)"; }

cmd_share() {
  case "${1:-}" in
    ""|-h|--help) share_usage; return ;;
    list|ls)  cmd_share_list; return ;;
    refresh)  cmd_share_refresh; return ;;
    off|rm)   shift; cmd_share_off "$@"; return ;;
    watch)    cmd_share_watch; return ;;
  esac
  local args=() https='' id='' port row c conv title addr ip cid
  while [ $# -gt 0 ]; do
    case "$1" in
      --as)   [ $# -ge 2 ] || die "--as needs a port"; https=$2; shift ;;
      --as=*) https=${1#--as=} ;;
      -*)     share_usage >&2; exit 2 ;;
      *)      args+=("$1") ;;
    esac
    shift
  done
  case ${#args[@]} in
    1) port=${args[0]} ;;
    2) id=${args[0]}; port=${args[1]} ;;
    *) share_usage >&2; exit 2 ;;
  esac
  https=${https:-$port}
  _is_port "$port" || die "Not a port: $port"
  _is_port "$https" || die "Not a port: $https"
  [ "$https" != 443 ] || die "443 is the factory UI; pick another with --as (e.g. --as 8443)"
  [ "$https" != "$FACTORY_GATEWAY_PORT" ] || die "$https is for people you invite (factory invite); pick another with --as"
  share_need_docker
  [ "$(ts_state)" = Running ] || die "Tailscale isn't running (factory status)"

  row=$(sandbox_pick "$id") || exit 1
  IFS=$_US read -r c conv _ _ title <<<"$row"
  conv=$(_hex "$conv")
  addr=$(sandbox_addrs | awk -v id="$conv" '$1 == id { print $2, $3; exit }')
  read -r ip cid <<<"$addr"
  [ -n "$ip" ] || die "Can't find the address of $c (did it just stop?)"
  case "$(container_listen "$cid" "$port")" in
    all) ;;
    local)
      warn "Port $port in the sandbox only listens on localhost, so Tailscale can't reach it."
      die "Restart the server on 0.0.0.0, e.g. 'vite --host 0.0.0.0', 'next dev -H 0.0.0.0', 'python3 -m http.server --bind 0.0.0.0'." ;;
    *) die "Nothing is listening on port $port in ${title:-$c}. Start the server first." ;;
  esac
  share_locked _share_add "$https" "$conv" "$port" "http://$ip:$port" || exit 1
  echo "https://$(ts_dns_name):$https/  ->  ${title:-$c}, port $port (tailnet only)"
  share_watcher_active || warn "$FACTORY_SHARES_SERVICE.service isn't running, so this share won't follow sandbox restarts. Re-run install.sh to set it up."
}

cmd_share_list() {
  [ -s "$FACTORY_SHARES_FILE" ] || { echo "Nothing shared. Try: factory share 5173"; return; }
  share_need_docker
  local dns addrs targets rows https id port target ip cid now state title
  targets=$(serve_targets) || die "Tailscale isn't reachable (factory status)"
  addrs=$(sandbox_addrs); rows=$(sandbox_rows); dns=$(ts_dns_name)
  printf '%-44s %-6s %-20s %-9s %s\n' URL PORT STATE SANDBOX TITLE
  while read -r https id port target; do
    read -r ip cid <<<"$(awk -v id="$id" '$1 == id { print $2, $3; exit }' <<<"$addrs")"
    now=$(_lookup "$https" "$targets")
    if [ -n "$now" ] && [ "$now" != "$target" ] && [ "$now" != "http://$ip:$port" ]; then state="port taken"
    elif [ -z "$ip" ]; then state="sandbox stopped"; [ -z "$now" ] || state="stale (refresh)"
    elif [ "$now" != "http://$ip:$port" ]; then state="stale (refresh)"
    else
      case "$(container_listen "$cid" "$port")" in
        all)   state=ok ;;
        local) state="localhost only" ;;
        *)     state="server not running" ;;
      esac
    fi
    title=$(while IFS=$_US read -r _ c _ _ t; do [ "$(_hex "$c")" != "$id" ] || { echo "$t"; break; }; done <<<"$rows")
    printf '%-44s %-6s %-20s %-9s %s\n' "https://$dns:$https/" "$port" "$state" "${id:0:8}" "$title"
  done < "$FACTORY_SHARES_FILE"
}

cmd_share_refresh() {
  local rc=0
  share_need_docker
  share_locked _share_sync || rc=1
  cmd_share_list
  return $rc
}

cmd_share_off() {
  local ports=() p
  [ $# -gt 0 ] || { echo "Usage: factory share off PORT... | --all" >&2; exit 2; }
  [ -s "$FACTORY_SHARES_FILE" ] || { echo "Nothing shared."; return; }
  if [ "$1" = --all ]; then
    mapfile -t ports < <(awk 'NF {print $1}' "$FACTORY_SHARES_FILE")
  else
    for p in "$@"; do
      _is_port "$p" || die "Not a port: $p"
      awk -v p="$p" '$1 == p { f = 1 } END { exit !f }' "$FACTORY_SHARES_FILE" || die ":$p isn't a share (factory share list)"
    done
    ports=("$@")
  fi
  share_locked _share_off "${ports[@]}"
}

# Run by $FACTORY_SHARES_SERVICE.service: sync on every sandbox start/stop, and once a minute in case
# Tailscale or Docker wasn't ready. Exits when Docker's event stream ends; systemd restarts it.
cmd_share_watch() {
  local since name rc
  since=$(date +%s)   # replay events from before the stream opened, so none fall in between
  share_need_docker
  exec 3< <(exec docker events --since "$since" --filter type=container \
    --filter event=start --filter event=die --filter event=destroy --format '{{.Actor.Attributes.name}}')
  share_locked _share_sync || true
  while true; do
    rc=0; read -r -t 60 -u 3 name || rc=$?
    if [ $rc -eq 0 ]; then [[ $name == "$SANDBOX_PREFIX"* ]] || continue
    elif [ $rc -le 128 ]; then die "Docker's event stream ended"; fi
    share_locked _share_sync || true
  done
}

# Same shape as the Agent Canvas unit: User= picks up the docker group on every start.
install_share_watcher() {
  step "Installing $FACTORY_SHARES_SERVICE.service"
  root_write "$FACTORY_SYSTEMD_DIR/$FACTORY_SHARES_SERVICE.service" <<UNIT
[Unit]
Description=Keep 'factory share' URLs pointed at their sandboxes (wsl-factory)
Wants=docker.service tailscaled.service
After=docker.service tailscaled.service
StartLimitIntervalSec=0

[Service]
User=$USER
Group=$(id -gn)
SupplementaryGroups=docker
Environment="XDG_CONFIG_HOME=${FACTORY_CONFIG_DIR%/*}"
ExecStart=$FACTORY_SHARE_DIR/bin/factory share watch
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
  as_root systemctl daemon-reload
  as_root systemctl enable "$FACTORY_SHARES_SERVICE" >/dev/null 2>&1
  as_root systemctl restart "$FACTORY_SHARES_SERVICE"
}
