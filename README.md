# agent-statusline

One status line script for Claude Code, agy (Antigravity CLI) and Grok. Each agent runs
`statusline.sh` with its session JSON on stdin and shows what the script prints.

```text
▸ opus 5.5 · crew › main  ▰▰▰▱▱▱▱▱▱▱ 30% · 1m1s ↻75%
```

The segments are the model, folder, branch, context used, session time and cache hits.

In a git worktree, such as one under Claude Code's `.claude/worktrees/`, the folder segment still
shows the project's name, not the worktree folder's. A dim `⑂` marks the worktree, followed by its
name when the branch has a different name. In a subfolder, the project's name stays in front of
the folder's, in a worktree or not:

```text
▸ opus 5.5 · crew ⑂ › fix-login  ▰▰▰▱▱▱▱▱▱▱ 30% · 1m1s
▸ opus 5.5 · crew ⑂calm-otter › worktree-calm-otter  ▰▰▰▱▱▱▱▱▱▱ 30% · 1m1s
▸ opus 5.5 · crew/src › main  ▰▰▰▱▱▱▱▱▱▱ 30% · 1m1s
```

Two more segments show only when their file exists:

- The illu status, from `.illu/status` in the repo.
- The number of hook failures in the last 24 hours, from the log the crew repo's hooks write to
  `~/.local/state/agent-setup/hook-failures.log`. This one needs macOS `date`.

## Install

This needs macOS, `bash`, `git` and `jq`. Name the agents you want:

```bash
./install.sh claude
./install.sh agy grok
```

| Agent | Config file | Setting |
|---|---|---|
| `claude` | `~/.claude/settings.json` | `statusLine` |
| `agy` | `~/.gemini/antigravity-cli/settings.json` | `statusLine` |
| `grok` | `~/.grok/config.toml` | `[ui.status_line]` |

`install.sh` copies `statusline.sh` to `$XDG_DATA_HOME/agent-statusline/statusline.sh`, which is
`~/.local/share/agent-statusline/statusline.sh` by default, and the setting runs that copy. The agents do not need this checkout, so you can move or delete it. After
a `git pull`, run `install.sh` again to update the copy.

A setting that an earlier version wrote, which runs `statusline.sh` from this checkout, is changed
to run the copy. `install.sh` does not replace any other status line: it stops and says what it
found. To uninstall, remove the setting and the `agent-statusline` folder.

Restart Grok after installing, because it reads the setting at startup. Its welcome screen has
no status line: the line appears once a session opens, such as when you send a prompt.

## Differences between agents

| Segment | Claude Code | agy | Grok |
|---|---|---|---|
| Context used | yes | yes | yes, once Grok knows it |
| Session time | yes | not sent | since Grok attached to the session |
| Cache hits | latest call | latest call | whole session |

Cache hits are `cache_read / (input + cache_read)`. agy's docs do not say whether its
`input_tokens` already includes cached tokens. If it does, the agy figure is too low.

The fields come from the [agy docs](https://antigravity.google/docs/cli/statusline/) and Grok
1.0.93's bundled guide, `~/.grok/docs/user-guide/25-status-line.md`, both read on 2026-11-29.

## Not supported

- Codex: custom status lines are experimental in 0.171.0 and come from an MCP server, so Codex
  cannot run this script directly.
- opencode: it needs a TUI plugin.

## Development

Run `bash check.sh` before every commit. It needs `shellcheck`, `shfmt` and `trash`, and runs the
tests with the macOS system bash, 3.2.
