# shellcheck shell=bash
# User-level runtime: mise -> Node 24 + uv -> Agent Canvas (npm). No global mise config changes.

ensure_mise() {
  if [ -x "$HOME/.local/bin/mise" ]; then MISE="$HOME/.local/bin/mise"
  elif have mise; then MISE="$(command -v mise)"
  else
    step "Installing mise (user-level tool manager) into ~/.local/bin"
    curl -fsSL https://mise.run | sh
    MISE="$HOME/.local/bin/mise"
  fi
  export MISE
}

install_runtime() {
  ensure_mise
  step "Installing Node 24 and uv with mise"
  (cd "$HOME" && "$MISE" install node@24 uv@latest)
  UV_VERSION=$(cd "$HOME" && "$MISE" latest --installed uv)
  [ -n "$UV_VERSION" ] || die "uv install failed"
  info "uv $UV_VERSION"

  step "Installing Agent Canvas $FACTORY_CANVAS_VERSION"
  (cd "$HOME" && "$MISE" exec node@24 -- npm install -g --no-fund --no-audit --loglevel=error \
      "$FACTORY_CANVAS_PKG@$FACTORY_CANVAS_VERSION")
  info "agent-canvas $(cd "$HOME" && "$MISE" exec node@24 uv@"$UV_VERSION" -- agent-canvas --version)"
}

install_base_packages() {
  step "Installing base packages (curl, jq)"
  local missing=()
  have curl || missing+=(curl)
  have jq || missing+=(jq)
  have openssl || missing+=(openssl)
  dpkg -s ca-certificates >/dev/null 2>&1 || missing+=(ca-certificates)
  if [ ${#missing[@]} -gt 0 ]; then
    as_root apt-get update -q
    as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y -q "${missing[@]}"
  else
    info "already present"
  fi
}
