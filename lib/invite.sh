# shellcheck shell=bash
# Let someone watch a single conversation, read-only, under their own Tailscale login.
# gateway/server.mjs serves the page. Tailscale Serve proxies https://<factory>:$FACTORY_GATEWAY_PORT/
# to it under a secret path and tells it who is visiting; the port is only served while there are
# invites. Guests never get the backend key, and the gateway has no route that changes anything.

FACTORY_INVITES_FILE="$FACTORY_CONFIG_DIR/invites"          # <login> <conversation id, hex> watch
FACTORY_GATEWAY_SECRET_FILE="$FACTORY_CONFIG_DIR/gateway.secret"
FACTORY_GATEWAY_SERVICE="wsl-factory-gateway"
FACTORY_GATEWAY_LOCAL_PORT=18444

invite_usage() {
  cat <<USAGE
Usage: factory invite LOGIN [ID]            let LOGIN watch a conversation (read-only)
       factory invite list                  who can watch what
       factory invite off LOGIN [ID]        end someone's access, to one conversation or all
       factory invite off --all

LOGIN is the person's Tailscale login, e.g. dana@example.com or dana@github. ID is from
'factory sandbox list'; it's only optional while a single sandbox is running.
They see messages and the first line of each step, including everything said before the invite.
USAGE
}

gateway_secret() {
  if [ ! -s "$FACTORY_GATEWAY_SECRET_FILE" ]; then
    mkdir -p "$FACTORY_CONFIG_DIR"
    ( umask 077; openssl rand -hex 32 > "$FACTORY_GATEWAY_SECRET_FILE" ) || return 1
  fi
  cat "$FACTORY_GATEWAY_SECRET_FILE"
}
gateway_target() {
  local s
  s=$(gateway_secret) && [ -n "$s" ] || return 1
  echo "http://127.0.0.1:$FACTORY_GATEWAY_LOCAL_PORT/$s"
}
# Without the secret path the gateway answers 403, which is enough to tell it's running.
gateway_up() { [ "$(curl -s -o /dev/null -m 3 -w '%{http_code}' "http://127.0.0.1:$FACTORY_GATEWAY_LOCAL_PORT/" 2>/dev/null)" = 403 ]; }

invite_write() {  # lines...
  local tmp="$FACTORY_INVITES_FILE.tmp"
  if [ $# -eq 0 ]; then rm -f "$FACTORY_INVITES_FILE"; return; fi
  ( umask 077; printf '%s\n' "$@" > "$tmp" ) && mv "$tmp" "$FACTORY_INVITES_FILE"
}

_invite_add() {  # login conversation_id
  local targets target now lines=()
  target=$(gateway_target) || die "Couldn't create $FACTORY_GATEWAY_SECRET_FILE"
  targets=$(serve_targets) || die "Tailscale isn't reachable (factory status)"
  now=$(_lookup "$FACTORY_GATEWAY_PORT" "$targets")
  if [ -n "$now" ] && [ "$now" != "$target" ]; then
    die "Port $FACTORY_GATEWAY_PORT already has another Tailscale Serve mapping. Set FACTORY_GATEWAY_PORT in $FACTORY_CONFIG_FILE to a free port."
  fi
  if [ -s "$FACTORY_INVITES_FILE" ]; then mapfile -t lines < "$FACTORY_INVITES_FILE"; fi
  [ -n "$now" ] || serve_on "$FACTORY_GATEWAY_PORT" "$target" || die "tailscale serve failed"
  grep -qxF "$1 $2 watch" "$FACTORY_INVITES_FILE" 2>/dev/null || invite_write "${lines[@]}" "$1 $2 watch"
}

_invite_off() {  # login|--all [id prefix]
  local line login id mode lines=() n=0 target targets
  while read -r line; do
    read -r login id mode <<<"$line"
    if [ "$1" = --all ] || { [ "$login" = "$1" ] && [[ $id == "${2:-}"* ]]; }; then
      info "$login can no longer watch ${id:0:8}"; n=$((n + 1))
    elif [ -n "$mode" ]; then lines+=("$line"); fi
  done < "$FACTORY_INVITES_FILE"
  [ $n -gt 0 ] || die "No such invite (factory invite list)"
  invite_write "${lines[@]}"     # access ends here; the rest is tidying up
  [ ${#lines[@]} -eq 0 ] || return 0
  if ! target=$(gateway_target) || ! targets=$(serve_targets); then
    warn "Tailscale isn't reachable; :$FACTORY_GATEWAY_PORT is still served, but lets nobody in"; return 1
  fi
  [ "$(_lookup "$FACTORY_GATEWAY_PORT" "$targets")" != "$target" ] || serve_off "$FACTORY_GATEWAY_PORT" ||
    { warn "couldn't turn off :$FACTORY_GATEWAY_PORT; it lets nobody in"; return 1; }
}

cmd_invite_list() {
  [ -s "$FACTORY_INVITES_FILE" ] || { echo "Nobody is invited. Try: factory invite dana@example.com"; return; }
  local dns login id mode
  dns=$(ts_dns_name)
  printf '%-32s %-8s %s\n' LOGIN ACCESS LINK
  while read -r login id mode; do
    printf '%-32s %-8s %s\n' "$login" "$mode" "https://$dns:$FACTORY_GATEWAY_PORT/c/$id"
  done < "$FACTORY_INVITES_FILE"
  gateway_up || warn "The guest gateway isn't running, so these links don't work. Re-run install.sh."
}

cmd_invite() {
  local args=() login row conv title
  case "${1:-}" in
    ""|-h|--help) invite_usage; return ;;
    list|ls) cmd_invite_list; return ;;
    off|rm)
      shift
      [ $# -ge 1 ] && [ $# -le 2 ] || { invite_usage >&2; exit 2; }
      [ -s "$FACTORY_INVITES_FILE" ] || { echo "Nobody is invited."; return; }
      share_locked _invite_off "${1,,}" "$(_hex "${2:-}")"; return ;;
  esac
  while [ $# -gt 0 ]; do
    case "$1" in
      --watch) ;;
      --drive) die "Guests can only watch for now; --drive doesn't exist yet." ;;
      -*)      invite_usage >&2; exit 2 ;;
      *)       args+=("$1") ;;
    esac
    shift
  done
  [ ${#args[@]} -ge 1 ] && [ ${#args[@]} -le 2 ] || { invite_usage >&2; exit 2; }
  login=${args[0],,}
  [[ $login =~ ^[^[:space:]@,]+@[^[:space:]@,]+$ ]] || die "Not a Tailscale login: ${args[0]} (expected something like dana@example.com or dana@github)"
  share_need_docker
  [ "$(ts_state)" = Running ] || die "Tailscale isn't running (factory status)"
  # Guessing "the newest" could show someone the wrong conversation.
  if [ ${#args[@]} -eq 1 ] && [ "$(sandbox_rows | grep -c .)" -gt 1 ]; then
    cmd_sandbox_list >&2
    die "Several sandboxes are running; say which: factory invite $login ID"
  fi
  row=$(sandbox_pick "${args[1]:-}") || exit 1
  IFS=$_US read -r _ conv _ _ title <<<"$row"
  conv=$(_hex "$conv")
  [[ $conv =~ ^[0-9a-f]{32}$ ]] || die "Can't tell which conversation that sandbox belongs to"
  share_locked _invite_add "$login" "$conv" || exit 1
  echo "$login can watch \"${title:-${conv:0:8}}\" at:"
  echo "  https://$(ts_dns_name):$FACTORY_GATEWAY_PORT/c/$conv"
  info "Includes everything said so far. They need to be on your tailnet, or have this machine shared with them."
  info "End it with: factory invite off $login ${conv:0:8}"
  gateway_up || warn "The guest gateway isn't running, so the link doesn't work yet. Re-run install.sh to set it up."
}

# Run by $FACTORY_GATEWAY_SERVICE.service.
cmd_gateway() {
  ensure_mise
  gateway_secret >/dev/null || die "Couldn't create $FACTORY_GATEWAY_SECRET_FILE"
  export GATEWAY_PORT=$FACTORY_GATEWAY_LOCAL_PORT GATEWAY_SECRET_FILE=$FACTORY_GATEWAY_SECRET_FILE \
    GATEWAY_UPSTREAM="http://127.0.0.1:$FACTORY_PORT" GATEWAY_ENV_FILE=$FACTORY_ENV_FILE \
    GATEWAY_INVITES_FILE=$FACTORY_INVITES_FILE GATEWAY_SHARES_FILE=$FACTORY_SHARES_FILE
  cd "$HOME" && exec "$MISE" exec node@24 -- node "$FACTORY_HOME/gateway/server.mjs"
}

install_gateway() {
  step "Installing $FACTORY_GATEWAY_SERVICE.service"
  root_write "$FACTORY_SYSTEMD_DIR/$FACTORY_GATEWAY_SERVICE.service" <<UNIT
[Unit]
Description=Read-only pages for people invited with 'factory invite' (wsl-factory)
After=network.target $FACTORY_SERVICE.service
StartLimitIntervalSec=0

[Service]
User=$USER
Group=$(id -gn)
Environment="XDG_CONFIG_HOME=${FACTORY_CONFIG_DIR%/*}"
ExecStart=$FACTORY_SHARE_DIR/bin/factory gateway
Restart=always
RestartSec=5
NoNewPrivileges=yes

[Install]
WantedBy=multi-user.target
UNIT
  as_root systemctl daemon-reload
  as_root systemctl enable "$FACTORY_GATEWAY_SERVICE" >/dev/null 2>&1
  as_root systemctl restart "$FACTORY_GATEWAY_SERVICE"
}
