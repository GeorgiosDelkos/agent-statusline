#!/usr/bin/env bash
# Copies statusline.sh to $XDG_DATA_HOME/agent-statusline (~/.local/share/agent-statusline by
# default) and registers that copy with each
# agent named on the command line:
#   ./install.sh claude|agy|grok ...
# The agents never run the file from the checkout, so it can be moved or deleted. Run this
# again after a git pull to update the copy; otherwise a second run changes nothing. A status
# line that points at this checkout, as earlier versions installed it, is moved to the copy;
# one set to anything else is left alone.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
DEST_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/agent-statusline"
DEST="$DEST_DIR/statusline.sh"

die() {
  echo "install.sh: $1" >&2
  exit 1
}

# The path goes inside single quotes for the shell and double quotes for TOML, and Grok
# expands $NAME in it, so these characters would change the command.
case "$DEST" in
*[\'\"\\\$]*) die "the install folder has a quote, backslash or dollar: $DEST_DIR" ;;
esac
COMMAND="bash '$DEST'"
# What earlier versions registered: the script inside this checkout.
LEGACY_COMMAND="bash '$ROOT/statusline.sh'"

# install_script: copies statusline.sh to DEST, through a temporary file so that an agent
# never runs half a script.
install_script() {
  if cmp -s "$ROOT/statusline.sh" "$DEST"; then
    return
  fi
  mkdir -p "$DEST_DIR"
  cp "$ROOT/statusline.sh" "$DEST.tmp"
  mv "$DEST.tmp" "$DEST"
  echo "copied statusline.sh to $DEST"
}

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
  local agent="$1" file current command
  file="$(target "$2")"
  if [[ ! -e "$file" ]]; then
    (umask 077 && echo '{}' >"$file")
  fi
  jq -se 'length == 1 and (.[0] | type == "object")' "$file" >/dev/null ||
    die "$file is not a JSON object; it was left alone"
  current="$(jq -c '.statusLine' "$file")"
  command="$(jq -r '.statusLine | objects | .command' "$file")"
  if [[ "$command" == "$COMMAND" ]]; then
    echo "$agent: already installed"
    return
  fi
  [[ "$current" == null || "$command" == "$LEGACY_COMMAND" ]] ||
    die "$file already sets statusLine to $current; remove it and run this again"
  # Copied first to keep the file's mode, then moved, so the agent never reads half a file.
  cp -p "$file" "$file.statusline-tmp"
  # A moved setting keeps its other keys, such as padding.
  jq --arg command "$COMMAND" \
    '.statusLine = (.statusLine // {} | .type = "command" | .command = $command)' \
    "$file" >"$file.statusline-tmp"
  mv "$file.statusline-tmp" "$file"
  echo "$agent: installed in $file"
}

# toml_trim: awk code that sets `line` to $0 without the spaces and tabs around it, and
# `table` to the header of the table the line is in.
# shellcheck disable=SC2016 # awk code, not shell
toml_trim='{ line = $0; sub(/^[ \t]+/, "", line); sub(/[ \t]+$/, "", line) }
  line ~ /^\[/ { table = line }'

# has_setting LINE FILE: whether the [ui.status_line] table of FILE has LINE, ignoring the
# spaces and tabs around it, which TOML allows.
has_setting() {
  awk -v want="$1" "$toml_trim"'
    table == "[ui.status_line]" && line == want { found = 1 }
    END { exit !found }' "$2"
}

install_grok() {
  local file block
  file="$(target "$HOME/.grok/config.toml")"
  block="$(printf '[ui.status_line]\ntype = "command"\ncommand = "%s"' "$COMMAND")"
  if [[ -e "$file" ]]; then
    if has_setting "command = \"$COMMAND\"" "$file"; then
      echo "grok: already installed"
      return
    fi
    # The line an earlier version wrote, pointing at this checkout, is changed in place,
    # keeping its indentation.
    if has_setting "command = \"$LEGACY_COMMAND\"" "$file"; then
      cp -p "$file" "$file.statusline-tmp"
      awk -v old="command = \"$LEGACY_COMMAND\"" -v new="command = \"$COMMAND\"" \
        "$toml_trim"'
        table == "[ui.status_line]" && line == old {
          match($0, /^[ \t]*/); $0 = substr($0, 1, RLENGTH) new
        }
        { print }' "$file" >"$file.statusline-tmp"
      mv "$file.statusline-tmp" "$file"
      echo "grok: moved to $DEST in $file (restart grok)"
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
install_script
for agent in "$@"; do
  case "$agent" in
  claude) install_json claude "$HOME/.claude/settings.json" ;;
  agy) install_json agy "$HOME/.gemini/antigravity-cli/settings.json" ;;
  grok) install_grok ;;
  esac
done
