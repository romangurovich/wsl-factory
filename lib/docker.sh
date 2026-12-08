# shellcheck shell=bash
# Docker Engine inside WSL (not Docker Desktop). Agent Canvas runs each conversation in its own container.

install_docker() {
  step "Docker Engine"
  if have dockerd; then
    info "already installed ($(dockerd --version 2>/dev/null | head -1))"
  else
    as_root apt-get update -q
    as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y -q docker.io
  fi
  if [[ " $(id -nG "$USER") " != *" docker "* ]]; then
    as_root usermod -aG docker "$USER"
    info "added $USER to the docker group (new shells pick this up)"
  fi
  as_root systemctl enable --now docker
  info "$(as_root docker info --format 'Docker {{.ServerVersion}} on {{.OperatingSystem}}')"
}
