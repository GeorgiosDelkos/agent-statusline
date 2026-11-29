#!/usr/bin/env bash
# Tests for install.sh, each against its own empty HOME.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/install-test.XXXXXX")" && pwd -P)"
trap 'trash "$WORK"' EXIT
COMMAND="bash '$ROOT/statusline.sh'"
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

# new_home NAME: points H at a fresh home with the three config directories.
new_home() {
  H="$WORK/$1"
  mkdir -p "$H/.claude" "$H/.gemini/antigravity-cli" "$H/.grok"
}

# install AGENT...: runs install.sh, its output in $out and its exit status in $status.
install() {
  status=0
  out="$(HOME="$H" /bin/bash "$ROOT/install.sh" "$@" 2>&1)" || status=$?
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

before="$(cat "$claude" "$agy" "$grok")"
install claude agy grok
check "second run: exit status" 0 "$status"
check "second run: nothing changes" "$before" "$(cat "$claude" "$agy" "$grok")"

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
