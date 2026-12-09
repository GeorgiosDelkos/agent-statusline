#!/usr/bin/env bash
# Tests for statusline.sh, run as the agents run it: a JSON payload on stdin, the line on
# stdout.
set -euo pipefail

STATUSLINE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/statusline.sh"
WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/statusline-test.XXXXXX")" && pwd -P)"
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

# render DIR [MODEL]: the status line for a session in DIR (model "Claude M" by default),
# with an empty HOME (no failure log).
render() {
  jq -n --arg dir "$1" --arg model "${2:-Claude M}" '{workspace: {current_dir: $dir},
    model: {display_name: $model},
    cost: {total_duration_ms: 61000}, context_window: {remaining_percentage: 70}}' |
    HOME="$WORK/home" bash "$STATUSLINE"
}

# A repo with a plain name: the colour codes reach the terminal as escapes, not as the text
# `\033[36m`, and each field sits in its place.
plain="$WORK/plain"
mkdir -p "$plain/.illu"
git -C "$plain" init -q -b main
printf 'ready' >"$plain/.illu/status"
e=$'\033'
sep="${e}[2m · ${e}[0m"
want="${e}[36m▸${e}[0m ${e}[97mm${e}[0m${sep}plain ${e}[2m›${e}[0m ${e}[36mmain${e}[0m"
want+="  ${e}[36m▰▰▰${e}[2m▱▱▱▱▱▱▱${e}[0m ${e}[36m30%${e}[0m"
want+="${sep}${e}[2m1m1s${e}[0m${sep}${e}[32m◆${e}[0m${e}[2m illu${e}[0m"
check "plain repo: the whole line" "$want" "$(render "$plain")"

# A cloned repo controls its folder name and its .illu/status, and the model name comes from
# the session payload. Raw control bytes there (an OSC sequence that retitles the terminal, a
# BEL, the ESC of a colour code) are dropped, and escape text (`\033[2J`, which %b would turn
# into a clear-screen) is printed as text.
evil="$WORK/evil${e}]0;owned"$'\a'"dir"
mkdir -p "$evil/.illu"
git -C "$evil" init -q -b main
printf 'indexing \\033[2J\033[31m' >"$evil/.illu/status"
out="$(render "$evil" "Claude ${e}]0;owned"$'\a'"M")"
# Every escape left must be one of the script's own colour codes, ESC [ digits m.
stray="$(printf '%s' "${out//${e}\[[0-9]m/}" | sed "s/${e}\[[0-9][0-9]m//g" | tr -d '[:print:]' |
  LC_ALL=C tr -d '\200-\377')"
check "hostile repo: no control character but the colour codes" "" "$stray"
check "hostile repo: the folder name is shown without its control bytes" yes \
  "$([[ "$out" == *"evil]0;owneddir"* ]] && echo yes)"
check "hostile repo: the model name is shown without its control bytes" yes \
  "$([[ "$out" == *"${e}[97m]0;ownedm${e}[0m"* ]] && echo yes)"
check "hostile repo: escape text in .illu/status is shown as text" yes \
  "$([[ "$out" == *'illu: indexing \033[2J[31m'"${e}[0m"* ]] && echo yes)"

# plain_line: the line for the payload on stdin, without its colour codes.
plain_line() {
  HOME="$WORK/home" bash "$STATUSLINE" | sed "s/${e}\[[0-9]*m//g"
}

# agy sends fractional percentages and a cost object without a duration. The numbers are the
# example at https://antigravity.google/docs/cli/statusline/ (read 2026-11-29).
check "agy: model, context and cache, no session time" \
  "▸ gemini 4 neon · plain › main  ▰▱▱▱▱▱▱▱▱▱ 15% ↻24% · ◆ illu" \
  "$(jq -n --arg dir "$plain" '{product: "antigravity", cwd: $dir,
    workspace: {current_dir: $dir, project_dir: $dir},
    model: {id: "m", display_name: "Gemini 4 Neon"}, cost: {total_usd: 0.1},
    context_window: {context_window_size: 1048576, used_percentage: 14.24,
      remaining_percentage: 85.76, current_usage: {input_tokens: 63382, output_tokens: 346,
        cache_creation_input_tokens: 0, cache_read_input_tokens: 20857}}}' | plain_line)"

check "agy: no model selected and no reply yet" \
  "▸ unknown · plain › main  ▱▱▱▱▱▱▱▱▱▱ 0% · ◆ illu" \
  "$(jq -n --arg dir "$plain" '{workspace: {current_dir: $dir}, model: null,
    context_window: {context_window_size: 0, remaining_percentage: 100,
      current_usage: null}}' | plain_line)"

# Grok sends session_usage instead of current_usage.
check "grok: cache hits come from session_usage" \
  "▸ grok 4.5 · plain › main  ▰▰▱▱▱▱▱▱▱▱ 25% · 1m1s ↻75% · ◆ illu" \
  "$(jq -n --arg dir "$plain" '{cwd: $dir, workspace: {current_dir: $dir, branch: "main"},
    model: {id: "g", display_name: "Grok 4.5"}, cost: {total_duration_ms: 61000},
    context_window: {context_window_size: 1000, context_tokens: 250,
      remaining_percentage: 75, session_usage: {input_tokens: 100,
        cache_read_input_tokens: 300}}}' | plain_line)"

check "grok: an unknown context shows no bar" \
  "▸ grok 4.5 · plain › main · ◆ illu" \
  "$(jq -n --arg dir "$plain" '{workspace: {current_dir: $dir},
    model: {display_name: "Grok 4.5"},
    context_window: {context_window_size: 1000}}' | plain_line)"

check "claude: the bar is at 0% before the first reply" \
  "▸ m · plain › main  ▱▱▱▱▱▱▱▱▱▱ 0% · ◆ illu" \
  "$(jq -n --arg dir "$plain" '{workspace: {current_dir: $dir},
    model: {display_name: "Claude M"}, context_window: {context_window_size: 1000,
      remaining_percentage: null, current_usage: null}}' | plain_line)"

# In a linked worktree the project's name stays in view, with the worktree marked by ⑂. Its
# name is shown only when the branch does not already say it.
git -C "$plain" -c user.name=t -c user.email=t commit -q --allow-empty -m init
git -C "$plain" worktree add -q -b feature "$WORK/trees/feature"
git -C "$plain" worktree add -q -b other "$WORK/trees/wt-a"
mkdir -p "$WORK/trees/wt-a/src"
check "worktree named after its branch: project, mark, branch" \
  "▸ m · plain ⑂ › feature  ▰▰▰▱▱▱▱▱▱▱ 30% · 1m1s" \
  "$(render "$WORK/trees/feature" | sed "s/${e}\[[0-9]*m//g")"
check "worktree with its own name: the name follows the mark" \
  "▸ m · plain ⑂wt-a › other  ▰▰▰▱▱▱▱▱▱▱ 30% · 1m1s" \
  "$(render "$WORK/trees/wt-a" | sed "s/${e}\[[0-9]*m//g")"
check "a folder inside a worktree: the project stays in front" \
  "▸ m · plain/src ⑂wt-a › other  ▰▰▰▱▱▱▱▱▱▱ 30% · 1m1s" \
  "$(render "$WORK/trees/wt-a/src" | sed "s/${e}\[[0-9]*m//g")"

# An agent may send a path through a symlink: the worktree's top folder is still the top.
ln -s "$WORK/trees" "$WORK/linked"
check "worktree through a symlink: still its top folder" \
  "▸ m · plain ⑂ › feature  ▰▰▰▱▱▱▱▱▱▱ 30% · 1m1s" \
  "$(render "$WORK/linked/feature" | sed "s/${e}\[[0-9]*m//g")"

# In the main checkout too, a subfolder keeps the project's name in front.
mkdir -p "$plain/docs"
check "a folder inside the main checkout: the project stays in front" \
  "▸ m · plain/docs › main  ▰▰▰▱▱▱▱▱▱▱ 30% · 1m1s · ◆ illu" \
  "$(render "$plain/docs" | sed "s/${e}\[[0-9]*m//g")"

# A submodule has its own git directory under the parent's .git/modules: it is no worktree.
if git -C "$WORK/trees/wt-a" -c protocol.file.allow=always submodule add -q "$plain" sub; then
  check "submodule: its own name, no worktree mark" \
    "▸ m · sub › main  ▰▰▰▱▱▱▱▱▱▱ 30% · 1m1s" \
    "$(render "$WORK/trees/wt-a/sub" | sed "s/${e}\[[0-9]*m//g")"
else
  check "submodule: git submodule add works" 0 1
fi

# Of two logged hook failures, only the one from the last 24 hours is counted.
log="$WORK/home/.local/state/agent-setup/hook-failures.log"
mkdir -p "$(dirname "$log")"
for age in 25 23; do
  printf '%s\tx.sh\texit 1\n' "$(date -u "-v-${age}H" +%Y-%m-%dT%H:%M:%SZ)" >>"$log"
done
check "hook failures: only the last 24 hours count" \
  "▸ m · plain › main  ▰▰▰▱▱▱▱▱▱▱ 30% · 1m1s · ◆ illu · hook failures: 1" \
  "$(render "$plain" | sed "s/${e}\[[0-9]*m//g")"

printf '%d passed, %d failed\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
