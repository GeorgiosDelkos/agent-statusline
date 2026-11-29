#!/usr/bin/env bash
# Registers this checkout's statusline.sh with each agent named on the command line:
#   ./install.sh claude|agy|grok ...
# The agents run the file from here, so a git pull updates them all. Running it again
# changes nothing. A status line that is already set to something else is left alone.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

die() {
  echo "install.sh: $1" >&2
  exit 1
}

# The path goes inside single quotes for the shell and double quotes for TOML, and Grok
# expands $NAME in it, so these characters would change the command.
case "$ROOT" in
*[\'\"\\\$]*) die "move the checkout: its path has a quote, backslash or dollar: $ROOT" ;;
esac
COMMAND="bash '$ROOT/statusline.sh'"

# target FILE: where to write, so that a symlinked config stays a symlink. Creates the
# directory of a file that does not exist yet.
target() {
  if [[ -L "$1" ]]; then
    readlink -f "$1" || die "$1 is a broken link"
  else
    mkdir -p "$(dirname "$1")"
    printf '%s\n' "$1"
  fi
}

# install_json AGENT FILE: sets .statusLine, the key Claude Code and agy share.
install_json() {
  local agent="$1" file current
  file="$(target "$2")"
  if [[ ! -e "$file" ]]; then
    (umask 077 && echo '{}' >"$file")
  fi
  jq -se 'length == 1 and (.[0] | type == "object")' "$file" >/dev/null ||
    die "$file is not a JSON object; nothing changed"
  current="$(jq -c '.statusLine' "$file")"
  if [[ "$(jq -r '.statusLine | objects | .command' "$file")" == "$COMMAND" ]]; then
    echo "$agent: already installed"
    return
  fi
  [[ "$current" == null ]] ||
    die "$file already sets statusLine to $current; remove it and run this again"
  # Copied first to keep the file's mode, then moved, so the agent never reads half a file.
  cp -p "$file" "$file.statusline-tmp"
  jq --arg command "$COMMAND" '.statusLine = {type: "command", command: $command}' \
    "$file" >"$file.statusline-tmp"
  mv "$file.statusline-tmp" "$file"
  echo "$agent: installed in $file"
}

install_grok() {
  local file block
  file="$(target "$HOME/.grok/config.toml")"
  block="$(printf '[ui.status_line]\ntype = "command"\ncommand = "%s"' "$COMMAND")"
  if [[ -e "$file" ]]; then
    if grep -qxF "command = \"$COMMAND\"" "$file"; then
      echo "grok: already installed"
      return
    fi
    # Bash has no TOML parser. Any other mention of the setting, or an inline ui table,
    # could conflict with the new table, so it is left to the user.
    if grep -Eq 'status_line|^[[:space:]]*ui[[:space:]]*=' "$file"; then
      die "$file already mentions status_line or sets ui inline; replace that with:
$block"
    fi
    cp -p "$file" "$file.statusline-tmp"
  else
    (umask 077 && : >"$file.statusline-tmp")
  fi
  printf '\n%s\n' "$block" >>"$file.statusline-tmp"
  mv "$file.statusline-tmp" "$file"
  echo "grok: installed in $file (restart grok; its welcome screen has no status line)"
}

[[ $# -gt 0 ]] || die "name at least one agent: claude, agy, grok"
command -v jq >/dev/null || die "jq is not installed; statusline.sh needs it"
for agent in "$@"; do
  case "$agent" in
  claude | agy | grok) ;;
  *) die "unknown agent: $agent (use claude, agy or grok); nothing changed" ;;
  esac
done
for agent in "$@"; do
  case "$agent" in
  claude) install_json claude "$HOME/.claude/settings.json" ;;
  agy) install_json agy "$HOME/.gemini/antigravity-cli/settings.json" ;;
  grok) install_grok ;;
  esac
done
