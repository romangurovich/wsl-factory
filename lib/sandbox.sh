# shellcheck shell=bash
# Shells inside conversation sandboxes. Agent Canvas runs each conversation in a container named
# agent-server-conversation-<sandbox id>, and mounts the conversation's state directory (with
# meta.json: id, title, working dir) at /var/openhands/conversations/<conversation id>.
# The UI's Terminal tab is read-only, so this is how you type into one.

SANDBOX_PREFIX=agent-server-conversation-
SANDBOX_CONV_MOUNT=/var/openhands/conversations/
_US=$'\x1f'   # field separator: unlike a tab, `read` keeps empty fields between two of these

# Running sandboxes, newest first, one per line (fields split by $_US):
# container, conversation id, working dir, running for, title
sandbox_rows() {
  local name age dst line src meta id wd title
  docker ps --filter "name=^$SANDBOX_PREFIX" --format "{{.Names}}$_US{{.RunningFor}}" |
    while IFS=$_US read -r name age; do
      src=
      while IFS='=' read -r dst line; do
        [[ $dst == "$SANDBOX_CONV_MOUNT"* ]] && src=$line
      done < <(docker inspect --format '{{range .Mounts}}{{.Destination}}={{.Source}}{{"\n"}}{{end}}' "$name" 2>/dev/null)
      meta=$(sandbox_meta "$src")
      IFS=$_US read -r id wd title <<<"$meta"
      printf '%s\n' "$name$_US$id$_US$wd$_US$age$_US$title"
    done
}

# "<conversation id>US<working dir>US<title>" from a conversation state dir; blanks if unreadable.
sandbox_meta() {
  local meta="$1/meta.json"
  if [ -n "$1" ] && [ -r "$meta" ] && have python3; then
    python3 - "$meta" "$_US" <<'PY' 2>/dev/null && return
import json, sys
m = json.load(open(sys.argv[1]))
clean = lambda s: " ".join(str(s or "").split())
print(clean(m.get("conversation_id") or m.get("id")),
      clean((m.get("workspace") or {}).get("working_dir")),
      clean(m.get("title")), sep=sys.argv[2])
PY
  fi
  printf '%s\n' "${1:+$(basename "$1")}$_US$_US"
}

_hex() { tr -d -- '-' <<<"${1,,}"; }

cmd_sandbox_list() {
  local rows c id wd age title
  rows=$(sandbox_rows)
  if [ -z "$rows" ]; then
    echo "No sandboxes running. A conversation's sandbox starts when you open or message it in the UI."
    return
  fi
  printf '%-10s %-16s %s\n' ID UP TITLE
  while IFS=$_US read -r c id wd age title; do
    printf '%-10s %-16s %s\n' "$(_hex "${id:-${c#"$SANDBOX_PREFIX"}}" | cut -c1-8)" "$age" "${title:-(untitled)}"
  done <<<"$rows"
}

# sandbox_pick [ID]: print the row (see sandbox_rows) of the newest running sandbox, or of the one
# whose conversation ID or container name ID starts with ID. Exits with a message otherwise, so call
# it as `row=$(sandbox_pick "$id") || exit 1`.
sandbox_pick() {
  local want rows match c id wd age title n
  rows=$(sandbox_rows)
  [ -n "$rows" ] || die "No sandboxes running. Open or message the conversation in the UI first."
  if [ -n "${1:-}" ]; then
    want=$(_hex "$1")
    match=$(while IFS=$_US read -r c id wd age title; do
      if [[ -n $id && $(_hex "$id") == "$want"* ]] || [[ $(_hex "${c#"$SANDBOX_PREFIX"}") == "$want"* ]]; then
        printf '%s\n' "$c$_US$id$_US$wd$_US$age$_US$title"
      fi
    done <<<"$rows")
    n=$(grep -c . <<<"$match")
    [ "$n" -gt 0 ] || { cmd_sandbox_list >&2; die "No running sandbox matches '$1'"; }
    [ "$n" -eq 1 ] || { cmd_sandbox_list >&2; die "'$1' matches $n sandboxes; use more of the ID"; }
  else
    match=$(head -1 <<<"$rows")
    n=$(grep -c . <<<"$rows")
    [ "$n" -eq 1 ] || warn "$n sandboxes running; using the newest ('factory sandbox list' shows all)"
  fi
  printf '%s\n' "$match"
}

# factory sandbox [ID]: interactive shell in the newest running sandbox, or the one whose
# conversation ID or container name ID starts with ID.
cmd_sandbox() {
  local row c id wd age title
  case "${1:-}" in
    -h|--help) echo "Usage: factory sandbox [list | ID]"; return ;;
  esac
  docker info >/dev/null 2>&1 || die "Docker isn't reachable from this shell (factory status)"
  case "${1:-}" in
    list|ls) cmd_sandbox_list; return ;;
  esac
  row=$(sandbox_pick "${1:-}") || exit 1
  IFS=$_US read -r c id wd age title <<<"$row"
  info "${title:-$c} (exit to leave; the sandbox keeps running)" >&2
  local tty=()
  [ -t 0 ] && [ -t 1 ] && tty=(-t)
  exec docker exec -i "${tty[@]}" -w "${wd:-/workspace}" -e "TERM=${TERM:-xterm-256color}" "$c" bash
}
