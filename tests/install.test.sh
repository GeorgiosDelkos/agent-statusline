#!/usr/bin/env bash
# Tests for install.sh, each against its own empty HOME.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/install-test.XXXXXX")" && pwd -P)"
trap 'trash "$WORK"' EXIT
pass=0
fail=0

check() {
  local name="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    printf 'FAIL: %s\n  expected: %q\n  actual:   %q\n' "$name" "$expected" "$actual"
  fi
}

# new_home NAME: points H at a fresh home with the three config directories, and COMMAND at
# the command install.sh registers there.
new_home() {
  H="$WORK/$1"
  COMMAND="bash '$H/.local/share/agent-statusline/statusline.sh'"
  mkdir -p "$H/.claude" "$H/.gemini/antigravity-cli" "$H/.grok"
}

# install AGENT...: runs install.sh, its output in $out and its exit status in $status.
install() {
  status=0
  out="$(HOME="$H" XDG_DATA_HOME="${XDG:-}" /bin/bash "$ROOT/install.sh" "$@" 2>&1)" ||
    status=$?
}

new_home existing
claude="$H/.claude/settings.json"
agy="$H/.gemini/antigravity-cli/settings.json"
grok="$H/.grok/config.toml"
echo '{"model": "opus", "hooks": {}}' >"$claude"
echo '{"model": "gemini"}' >"$agy"
chmod 600 "$agy"
printf '[ui]\nyolo = false' >"$grok" # no final newline: the table must start its own line
install claude agy grok
check "all three: exit status" 0 "$status"
want="$(jq -nc --arg c "$COMMAND" '{type: "command", command: $c}')"
check "claude: set, other keys kept" "{\"model\":\"opus\",\"hooks\":{},\"statusLine\":$want}" \
  "$(jq -c . "$claude")"
check "agy: set, other keys kept" "{\"model\":\"gemini\",\"statusLine\":$want}" \
  "$(jq -c . "$agy")"
check "agy: the file stays private" 600 "$(stat -f %Lp "$agy")"
check "grok: the table is appended" "[ui]
yolo = false
[ui.status_line]
type = \"command\"
command = \"$COMMAND\"" "$(cat "$grok")"
line="$(jq -nc --arg d "$WORK" '{workspace: {current_dir: $d}, model: {display_name: "M"}}' |
  HOME="$H" sh -c "$(jq -r .statusLine.command "$claude")")"
check "the registered command prints the line" yes "$([[ "$line" == *▸*m* ]] && echo yes)"
check "the script is copied out of the checkout" yes \
  "$(cmp -s "$ROOT/statusline.sh" "$H/.local/share/agent-statusline/statusline.sh" && echo yes)"

before="$(cat "$claude" "$agy" "$grok")"
install claude agy grok
check "second run: exit status" 0 "$status"
check "second run: nothing changes" "$before" "$(cat "$claude" "$agy" "$grok")"

echo '# old' >"$H/.local/share/agent-statusline/statusline.sh"
install claude
check "a run after a pull updates the copy" "0 yes" \
  "$status $(cmp -s "$ROOT/statusline.sh" "$H/.local/share/agent-statusline/statusline.sh" &&
    echo yes)"

# Earlier versions registered the script inside the checkout: that setting is moved.
new_home legacy
legacy="bash '$ROOT/statusline.sh'"
jq -n --arg c "$legacy" '{model: "opus",
  statusLine: {type: "command", command: $c, padding: 0}}' >"$H/.claude/settings.json"
# Indented, as TOML allows; the same line in another table is not the setting.
printf '  [ui.status_line]\n  type = "command"\n  command = "%s"\n[other]\ncommand = "%s"\n' \
  "$legacy" "$legacy" >"$H/.grok/config.toml"
install claude grok
check "legacy: exit status" 0 "$status"
check "legacy claude: moved to the copy, other keys kept" \
  "$(jq -nc --arg c "$COMMAND" '{model: "opus",
    statusLine: {type: "command", command: $c, padding: 0}}')" \
  "$(jq -c . "$H/.claude/settings.json")"
check "legacy grok: the command line is changed in place, indent kept" "  [ui.status_line]
  type = \"command\"
  command = \"$COMMAND\"
[other]
command = \"$legacy\"" "$(cat "$H/.grok/config.toml")"

before="$(cat "$H/.grok/config.toml")"
install grok
check "legacy grok: an indented line counts as installed" "0 $before" \
  "$status $(cat "$H/.grok/config.toml")"

# The command line in another table does not count as installed.
new_home elsewhere
printf '[hooks]\ncommand = "%s"\n' "$COMMAND" >"$H/.grok/config.toml"
install grok
check "grok: the command in another table is not the setting" "0 yes" \
  "$status $([[ "$(cat "$H/.grok/config.toml")" == *'[ui.status_line]'* ]] && echo yes)"

new_home xdg
XDG="$H/data" install claude
check "XDG_DATA_HOME: the copy goes there" "0 bash '$H/data/agent-statusline/statusline.sh' yes" \
  "$status $(jq -r .statusLine.command "$H/.claude/settings.json") $(
    [[ -f "$H/data/agent-statusline/statusline.sh" ]] && echo yes
  )"

new_home other
echo '{"statusLine": {"type": "command", "command": "mine"}}' >"$H/.claude/settings.json"
printf '[ui.status_line]\ntype = "builtin"\n' >"$H/.grok/config.toml"
before="$(cat "$H/.claude/settings.json" "$H/.grok/config.toml")"
install claude
check "claude: another status line is refused and shown" "1 yes" \
  "$status $([[ "$out" == *'already sets statusLine to'*'"mine"'* ]] && echo yes)"
install grok
check "grok: another status line is refused" 1 "$status"
check "another status line is left alone" "$before" \
  "$(cat "$H/.claude/settings.json" "$H/.grok/config.toml")"

new_home linked
echo '{}' >"$H/real.json"
ln -s "$H/real.json" "$H/.claude/settings.json"
install claude
check "a symlinked config stays a link" "$H/real.json" "$(readlink "$H/.claude/settings.json")"
check "a symlinked config: its target is set" "$COMMAND" \
  "$(jq -r .statusLine.command "$H/real.json")"

new_home fresh
install claude grok
check "no config yet: both are created" "0 $COMMAND yes" \
  "$status $(jq -r .statusLine.command "$H/.claude/settings.json") $(
    grep -qxF "command = \"$COMMAND\"" "$H/.grok/config.toml" && echo yes
  )"

new_home broken
echo '{"model": ' >"$H/.claude/settings.json"
install claude
check "invalid JSON is refused and left alone" '1 {"model": ' \
  "$status $(cat "$H/.claude/settings.json")"
: >"$H/.claude/settings.json"
install claude
check "an empty settings file is refused for what it is" "1 yes" \
  "$status $([[ "$out" == *"is not a JSON object"* ]] && echo yes)"

new_home unknown
install claude codex
check "an unknown agent is refused before any change" "1 no" \
  "$status $([[ -e "$H/.claude/settings.json" ]] && echo yes || echo no)"

printf '%d passed, %d failed\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
