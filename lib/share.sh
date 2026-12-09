# shellcheck shell=bash
# Publish a port from a conversation sandbox on your tailnet, e.g. a dev server on 5173 at
# https://factory.<tailnet>.ts.net:5173. Tailscale Serve (tailnet only, HTTPS) on this machine
# proxies to the container's Docker bridge IP, so sandboxes need no Tailscale, keys or published
# ports. The server inside the sandbox must listen on 0.0.0.0, not only on localhost.
#
# A restarted sandbox gets a new IP, so each share is recorded (HTTPS port, container, port) and
# `factory share refresh` re-points them.

FACTORY_SHARES_FILE="$FACTORY_CONFIG_DIR/shares"

share_usage() {
  cat <<EOF
Usage: factory share [ID] PORT [--as HTTPS_PORT]   publish PORT from a sandbox (newest by default)
       factory share list                          shares and whether they still reach their sandbox
       factory share refresh                       re-point shares after sandboxes restart
       factory share off PORT... | --all           stop sharing

The URL is https://<factory name>:HTTPS_PORT/ (HTTPS_PORT defaults to PORT; 443 is the factory UI).
The server inside the sandbox must listen on 0.0.0.0, e.g. 'vite --host 0.0.0.0'.
EOF
}

_is_port() { [[ $1 =~ ^[0-9]+$ ]] && [ "$1" -ge 1 ] && [ "$1" -le 65535 ]; }

container_ip() {
  docker inspect --format '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' "$1" 2>/dev/null | awk '{print $1}'
}

# How a container listens on PORT: "all" (0.0.0.0 or ::), "local" (only a specific address such
# as 127.0.0.1), or nothing. Reads /proc, so it needs no tools inside the image.
container_listen() {
  docker exec "$1" cat /proc/net/tcp /proc/net/tcp6 2>/dev/null |
    awk -v p="$(printf '%04X' "$2")" '
      $4 == "0A" { split($2, a, ":"); if (a[2] == p) { if (a[1] ~ /^0+$/) all = 1; else local_ = 1 } }
      END { if (all) print "all"; else if (local_) print "local" }'
}

# Serve target ("http://ip:port") per HTTPS port, from Tailscale's own config: "<https port> <target>".
serve_targets() {
  tailscale serve status --json 2>/dev/null |
    jq -r '(.Web // {}) | to_entries[] | "\(.key | split(":") | last) \(.value.Handlers["/"].Proxy // "")"'
}

share_record() {  # https_port container port
  mkdir -p "$FACTORY_CONFIG_DIR"
  { [ -f "$FACTORY_SHARES_FILE" ] && awk -v h="$1" '$1 != h' "$FACTORY_SHARES_FILE"; echo "$1 $2 $3"; } > "$FACTORY_SHARES_FILE.tmp"
  mv "$FACTORY_SHARES_FILE.tmp" "$FACTORY_SHARES_FILE"
}

share_forget() {  # https_port
  [ -f "$FACTORY_SHARES_FILE" ] || return 0
  awk -v h="$1" '$1 != h' "$FACTORY_SHARES_FILE" > "$FACTORY_SHARES_FILE.tmp"
  mv "$FACTORY_SHARES_FILE.tmp" "$FACTORY_SHARES_FILE"
}

# Point https_port at container:port. Returns non-zero with a message if the server can't be reached.
share_publish() {
  local https=$1 c=$2 port=$3 ip where
  ip=$(container_ip "$c")
  [ -n "$ip" ] || { warn "$c has no IP address (is it running?)"; return 1; }
  where=$(container_listen "$c" "$port")
  case "$where" in
    all) ;;
    local)
      warn "Port $port in the sandbox only listens on localhost, so Tailscale can't reach it."
      warn "Restart the server on 0.0.0.0, e.g. 'vite --host 0.0.0.0', 'next dev -H 0.0.0.0', 'python3 -m http.server --bind 0.0.0.0'."
      return 1 ;;
    *) warn "Nothing is listening on port $port in the sandbox. Start the server first."; return 1 ;;
  esac
  curl -s -o /dev/null -m 5 "http://$ip:$port/" || warn "http://$ip:$port/ isn't answering from this machine yet"
  tailscale serve --bg --https="$https" "http://$ip:$port" >/dev/null || { warn "tailscale serve failed"; return 1; }
}

cmd_share() {
  case "${1:-}" in
    ""|-h|--help) share_usage; return ;;
    list|ls)  shift; cmd_share_list; return ;;
    refresh)  shift; cmd_share_refresh; return ;;
    off|rm)   shift; cmd_share_off "$@"; return ;;
  esac
  local args=() https='' id='' port row c cid wd age title dns
  while [ $# -gt 0 ]; do
    case "$1" in
      --as) https=${2:-}; shift ;;
      --as=*) https=${1#--as=} ;;
      *) args+=("$1") ;;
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
  docker info >/dev/null 2>&1 || die "Docker isn't reachable from this shell (factory status)"
  [ "$(ts_state)" = Running ] || die "Tailscale isn't running (factory status)"

  row=$(sandbox_pick "$id") || exit 1
  IFS=$_US read -r c cid wd age title <<<"$row"
  share_publish "$https" "$c" "$port" || exit 1
  share_record "$https" "$c" "$port"
  dns=$(ts_dns_name)
  echo "https://$dns:$https/  ->  ${title:-$c}, port $port (tailnet only)"
}

cmd_share_list() {
  [ -s "$FACTORY_SHARES_FILE" ] || { echo "Nothing shared. Try: factory share 5173"; return; }
  local dns targets https c port ip target state title row
  dns=$(ts_dns_name)
  targets=$(serve_targets)
  printf '%-44s %-8s %-28s %s\n' URL PORT STATE SANDBOX
  while read -r https c port; do
    [ -n "$https" ] || continue
    target=$(awk -v h="$https" '$1 == h {print $2}' <<<"$targets")
    title=
    if ! docker inspect -f '{{.State.Running}}' "$c" 2>/dev/null | grep -q true; then
      state="sandbox stopped"
    else
      ip=$(container_ip "$c")
      if [ -z "$target" ]; then state="not served (refresh)"
      elif [ "$target" != "http://$ip:$port" ]; then state="stale IP (refresh)"
      else state=ok; fi
      row=$(sandbox_rows | awk -F"$_US" -v c="$c" '$1 == c')
      IFS=$_US read -r _ _ _ _ title <<<"$row"
    fi
    printf '%-44s %-8s %-28s %s\n' "https://$dns:$https/" "$port" "$state" "${title:-$c}"
  done < "$FACTORY_SHARES_FILE"
}

cmd_share_refresh() {
  [ -s "$FACTORY_SHARES_FILE" ] || { echo "Nothing shared."; return; }
  local https c port bad=0
  while read -r https c port; do
    [ -n "$https" ] || continue
    if docker inspect -f '{{.State.Running}}' "$c" 2>/dev/null | grep -q true; then
      if share_publish "$https" "$c" "$port"; then info ":$https -> $c:$port"; else bad=1; fi
    else
      warn ":$https: sandbox $c isn't running; open its conversation, then refresh again (or 'factory share off $https')"
      bad=1
    fi
  done < "$FACTORY_SHARES_FILE"
  return $bad
}

cmd_share_off() {
  local ports=() p
  if [ "${1:-}" = --all ]; then
    [ -f "$FACTORY_SHARES_FILE" ] && mapfile -t ports < <(awk 'NF {print $1}' "$FACTORY_SHARES_FILE")
  else
    ports=("$@")
  fi
  [ ${#ports[@]} -gt 0 ] || { echo "Usage: factory share off PORT... | --all" >&2; exit 2; }
  for p in "${ports[@]}"; do
    _is_port "$p" || die "Not a port: $p"
    [ "$p" != 443 ] || die "443 is the factory UI, not a share"
    tailscale serve --https="$p" off >/dev/null 2>&1 || true
    share_forget "$p"
    info "stopped sharing :$p"
  done
}
