#!/usr/bin/env bash
# Futuristic minimal statusline
#
# Format: ▸ model · folder [⑂worktree] › branch  ▰▰▱▱ ctx% · duration  ↻cache%
#
# Claude Code, agy (Antigravity CLI) and Grok all run this file with session JSON on stdin.
# README.md lists how the fields they send differ.
#
# Context % is 100 minus the agent's own remaining_percentage. Claude Code's accounts for
# compaction reserves: there, 100% = compaction fires.
#
# The folder, the branch, the model name and a repo's .illu/status are data a cloned repo or
# a path can set, so they are printed with %s after control characters are stripped: through
# %b, or raw, they could send escape sequences to the terminal (retitle it, clear it, write
# over the line). The colour codes below are the only escapes this script prints, and they
# are real ESC bytes from $'...', so nothing is ever printed through %b.
set -euo pipefail

stdin_data=$(cat)

IFS=$'\t' read -r current_dir model_name lines_added lines_removed duration_ms ctx_used \
  cache_pct < <(
    echo "$stdin_data" | jq -r '[
        .workspace.current_dir // "unknown",
        .model.display_name // "Unknown",
        (.cost.total_lines_added // 0),
        (.cost.total_lines_removed // 0),
        (.cost.total_duration_ms // 0),
        (try (
            if (.context_window.remaining_percentage // null) != null then
                100 - (.context_window.remaining_percentage | floor)
            # Grok has no current_usage key, so without a percentage its usage is unknown.
            # Claude Code sends the key as null before the first reply, which means 0%.
            elif (.context_window.context_window_size // 0) > 0 and
                (.context_window | has("current_usage")) then
                (((.context_window.current_usage.input_tokens // 0) +
                  (.context_window.current_usage.cache_creation_input_tokens // 0) +
                  (.context_window.current_usage.cache_read_input_tokens // 0)) * 100 /
                 .context_window.context_window_size) | floor
            else "null" end
        ) catch "null"),
        (try (
            # Grok counts tokens for the whole session, the others for the latest call.
            (.context_window.current_usage // .context_window.session_usage // {}) |
            if (.input_tokens // 0) + (.cache_read_input_tokens // 0) > 0 then
                ((.cache_read_input_tokens // 0) * 100 /
                 ((.input_tokens // 0) + (.cache_read_input_tokens // 0))) | floor
            else 0 end
        ) catch 0)
    ] | @tsv'
  ) || true

if [[ -z "${current_dir:-}" && -z "${model_name:-}" ]]; then
  current_dir=$(echo "$stdin_data" |
    jq -r '.workspace.current_dir // .cwd // "unknown"' 2>/dev/null) || true
  model_name=$(echo "$stdin_data" | jq -r '.model.display_name // "Unknown"' 2>/dev/null) ||
    true
  lines_added=$(echo "$stdin_data" | jq -r '(.cost.total_lines_added // 0)' 2>/dev/null) ||
    true
  lines_removed=$(echo "$stdin_data" | jq -r '(.cost.total_lines_removed // 0)' 2>/dev/null) ||
    true
  duration_ms=$(echo "$stdin_data" | jq -r '(.cost.total_duration_ms // 0)' 2>/dev/null) ||
    true
  ctx_used=""
  cache_pct="0"
  : "${current_dir:=unknown}"
  : "${model_name:=Unknown}"
  : "${lines_added:=0}"
  : "${lines_removed:=0}"
  : "${duration_ms:=0}"
fi
: "${ctx_used:=}" "${cache_pct:=0}"

# abs_dir DIR: DIR with symlinks resolved, relative to the current directory.
abs_dir() {
  (cd "$1" 2>/dev/null && pwd -P)
}

# read_git: the branch, the top of the working tree, and the git directory of this working
# tree and the one all its worktrees share, for the current directory, all without symlinks.
# --git-dir and --git-common-dir may be relative; --path-format=absolute would fix that, but
# git before 2.31 prints it back as a path.
read_git() {
  local top="" dir="" common=""
  git_branch=$(git -c core.useBuiltinFSMonitor=false branch --show-current 2>/dev/null) || true
  {
    IFS= read -r top && IFS= read -r dir && IFS= read -r common
  } < <(git -c core.useBuiltinFSMonitor=false rev-parse --show-toplevel --git-dir \
    --git-common-dir 2>/dev/null) || true
  git_root="" git_dir="" common_dir=""
  if [[ -n "$top" ]]; then
    git_root=$(abs_dir "$top") || true
    git_dir=$(abs_dir "$dir") || true
    common_dir=$(abs_dir "$common") || true
  fi
}

git_branch="" git_root="" git_dir="" common_dir=""
if cd "$current_dir" 2>/dev/null; then
  read_git
fi

# Fallback: try PWD if current_dir didn't yield a git root
if [[ -z "$git_root" ]]; then
  read_git
fi
here=$(pwd -P)

# In a linked worktree (git worktree add, Claude Code's .claude/worktrees/*) the top folder is
# the worktree's, so the project's name comes from the shared git directory: the folder
# holding .git, or a bare repo's own folder without .git. A submodule has a git directory of
# its own and is not a worktree. Below the top folder, the project's name stays in front.
worktree_name="" in_worktree=""
if [[ -n "$git_root" ]]; then
  repo_name=$(basename "$git_root")
  if [[ -n "$common_dir" && "$git_dir" != "$common_dir" ]]; then
    in_worktree=1 worktree_name="$repo_name"
    case "$common_dir" in
    */.git) repo_name=$(basename "$(dirname "$common_dir")") ;;
    *) repo_name=$(basename "$common_dir" .git) ;;
    esac
  fi
  if [[ "$here" == "$git_root" ]]; then
    folder_name="$repo_name"
  else
    folder_name="$repo_name/$(basename "$here")"
  fi
else
  folder_name=$(basename "$current_dir")
fi
# The worktree is marked with ⑂, and its name is left out when the branch already says it.
if [[ "$worktree_name" == "$git_branch" ]]; then
  worktree_name=""
fi
folder_name="${folder_name//[[:cntrl:]]/}"
worktree_name="${worktree_name//[[:cntrl:]]/}"
git_branch="${git_branch//[[:cntrl:]]/}"

# Colors
C=$'\033[36m'  # Cyan (accent)
W=$'\033[97m'  # Bright white
D=$'\033[2m'   # Dim
R=$'\033[0m'   # Reset
G=$'\033[32m'  # Green
A=$'\033[33m'  # Amber
RD=$'\033[31m' # Red

# illu status
illu_segment=""
status_file=""
if [[ -n "$git_root" && -f "$git_root/.illu/status" ]]; then
  status_file="$git_root/.illu/status"
elif [[ -f "$current_dir/.illu/status" ]]; then
  status_file="$current_dir/.illu/status"
elif [[ -f "$PWD/.illu/status" ]]; then
  status_file="$PWD/.illu/status"
fi
if [[ -n "$status_file" && -f "$status_file" ]]; then
  illu_status=$(cat "$status_file" 2>/dev/null) || true
  illu_status="${illu_status//[[:cntrl:]]/}"
  if [[ -n "$illu_status" ]]; then
    case "$illu_status" in
    ready)
      illu_segment="${G}◆${R}${D} illu${R}"
      ;;
    indexing* | refreshing*)
      illu_segment="${A}◆${R} ${A}illu: ${illu_status}${R}"
      ;;
    fetching*)
      illu_segment="${C}◆${R} ${C}illu: ${illu_status}${R}"
      ;;
    *)
      illu_segment="${C}◆${R} illu: ${illu_status}"
      ;;
    esac
  fi
fi

# Progress bar
progress_bar=""
bar_width=10

if [[ -n "$ctx_used" && "$ctx_used" != "null" ]]; then
  filled=$((ctx_used * bar_width / 100))
  empty=$((bar_width - filled))

  if [[ "$ctx_used" -lt 50 ]]; then
    bar_color="$C"
  elif [[ "$ctx_used" -lt 80 ]]; then
    bar_color="$A"
  else
    bar_color="$RD"
  fi

  progress_bar="${bar_color}"
  for ((i = 0; i < filled; i++)); do
    progress_bar="${progress_bar}▰"
  done
  progress_bar="${progress_bar}${D}"
  for ((i = 0; i < empty; i++)); do
    progress_bar="${progress_bar}▱"
  done
  progress_bar="${progress_bar}${R}"

  ctx_pct="${bar_color}${ctx_used}%${R}"
else
  ctx_pct=""
fi

# Session duration
session_time=""
if [[ "$duration_ms" =~ ^[0-9]+$ && "$duration_ms" -gt 0 ]]; then
  total_sec=$((duration_ms / 1000))
  hours=$((total_sec / 3600))
  minutes=$(((total_sec % 3600) / 60))
  seconds=$((total_sec % 60))
  if [[ "$hours" -gt 0 ]]; then
    session_time="${hours}h${minutes}m"
  elif [[ "$minutes" -gt 0 ]]; then
    session_time="${minutes}m${seconds}s"
  else
    session_time="${seconds}s"
  fi
fi

# Model name — strip prefix, lowercase
short_model=$(echo "$model_name" | sed -E 's/Claude [0-9.]+ //; s/^Claude //' |
  tr '[:upper:]' '[:lower:]')
short_model="${short_model//[[:cntrl:]]/}"

# Separator
SEP="${D} · ${R}"

# Assemble
line="${C}▸${R} ${W}${short_model}${R}${SEP}${folder_name}"

if [[ -n "$in_worktree" ]]; then
  line="${line} ${D}⑂${worktree_name}${R}"
fi

if [[ -n "$git_branch" ]]; then
  line="${line} ${D}›${R} ${C}${git_branch}${R}"
fi

if [[ -n "$progress_bar" ]]; then
  line="${line}  ${progress_bar} ${ctx_pct}"
fi

if [[ -n "$session_time" ]]; then
  line="${line}${SEP}${D}${session_time}${R}"
fi

if [[ "$cache_pct" =~ ^[0-9]+$ && "$cache_pct" -gt 0 ]]; then
  line="${line} ${D}↻${cache_pct}%${R}"
fi

if [[ -n "$illu_segment" ]]; then
  line="${line}${SEP}${illu_segment}"
fi

# Hook failures of the last 24 hours (the crew repo's hooks/run.sh writes the log; without
# crew there is no log and no segment): each is a tool call or a stop that a hook let
# through unchecked. The times are UTC in ISO form, so they compare as
# text. `date -v` is BSD date only (GNU date spells it `-d '24 hours ago'`): on Linux it fails
# and the segment is left out, which is accepted while macOS is the only supported platform.
hook_log="$HOME/.local/state/agent-setup/hook-failures.log"
if [[ -f "$hook_log" ]] && since=$(date -u -v-24H +%Y-%m-%dT%H:%M:%SZ 2>/dev/null); then
  hook_failures=$(awk -F '\t' -v since="$since" '$1 >= since { n++ } END { print n + 0 }' \
    "$hook_log" 2>/dev/null) || true
  if [[ "${hook_failures:-0}" =~ ^[0-9]+$ && "${hook_failures:-0}" -gt 0 ]]; then
    line="${line}${SEP}${RD}hook failures: ${hook_failures}${R}"
  fi
fi

printf '%s' "$line"
