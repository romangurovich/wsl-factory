# shellcheck shell=bash
# Tailscale inside WSL as its own tailnet node, plus Tailscale Serve for HTTPS.

install_tailscale() {
  step "Tailscale"
  if have tailscale; then
    info "already installed ($(tailscale version | head -1))"
  else
    local os_id codename
    # shellcheck disable=SC1091
    os_id=$(. /etc/os-release; echo "$ID"); codename=$(. /etc/os-release; echo "$VERSION_CODENAME")
    as_root curl -fsSL "https://pkgs.tailscale.com/stable/$os_id/$codename.noarmor.gpg" \
      -o /usr/share/keyrings/tailscale-archive-keyring.gpg
    as_root curl -fsSL "https://pkgs.tailscale.com/stable/$os_id/$codename.tailscale-keyring.list" \
      -o /etc/apt/sources.list.d/tailscale.list
    as_root apt-get update -q
    as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y -q tailscale
  fi
  as_root systemctl enable --now tailscaled
}

# --accept-dns=false: leave WSL's generated /etc/resolv.conf alone.
# --operator: lets the user run `tailscale serve/status` without sudo.
join_tailnet() {
  step "Joining your tailnet as '$FACTORY_HOSTNAME'"
  local args=(--hostname="$FACTORY_HOSTNAME" --accept-dns=false --operator="$USER")
  local state
  state=$(as_root tailscale status --json 2>/dev/null | jq -r '.BackendState // empty')
  if [ "$state" = Running ]; then
    as_root tailscale set "${args[@]}"
    info "already logged in"
  elif [ -n "${TS_AUTHKEY:-}" ]; then
    local keyfile
    keyfile=$(mktemp); chmod 600 "$keyfile"; printf '%s' "$TS_AUTHKEY" > "$keyfile"
    as_root tailscale up "${args[@]}" --auth-key="file:$keyfile"
    rm -f "$keyfile"
  else
    info "Open the login link that Tailscale prints below; this waits until you approve it."
    as_root tailscale up "${args[@]}"
  fi
  FACTORY_DNS=$(ts_dns_name)
  [ -n "$FACTORY_DNS" ] || die "Couldn't read this machine's tailnet name (tailscale status)"
  info "tailnet name: $FACTORY_DNS"
}

publish_serve() {
  step "Publishing https://$FACTORY_DNS with Tailscale Serve (tailnet only)"
  info "If HTTPS certificates aren't enabled for your tailnet yet, Tailscale prints a link to enable them and waits."
  tailscale serve --bg --https=443 "http://127.0.0.1:$FACTORY_PORT"
  wait_for_https
}

# The first HTTPS request to a new name waits for Tailscale to obtain a certificate.
wait_for_https() {
  local ip i code
  ip=$(ts_ip)
  info "Waiting for the HTTPS certificate (first time for a new name can take a minute)"
  for i in $(seq 1 18); do
    code=$(curl -s -o /dev/null -m 10 -w '%{http_code}' --resolve "$FACTORY_DNS:443:$ip" "https://$FACTORY_DNS/" || true)
    [ "$code" = 200 ] && { info "HTTPS ready"; return 0; }
    sleep 5
  done
  warn "HTTPS isn't answering yet; check again in a minute with: factory status"
}
