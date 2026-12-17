# agent-tmux — design

Date: 2026-12-17

## Intent

Today, starting work on a project takes four manual steps: `tmux new -s agent`,
rename the window, `cd` into the project, run `agent --claude`. `agent` then
runs tmux *inside* the microVM with prefix `C-a`, so tmux runs inside tmux,
with two prefixes and two status bars.

The goal:

- **Open projects from a picker.** A configured list of directories is
  searched for git repos. Picking one opens it in a new tmux window named
  after the project and running `agent`, or switches to the window if it is
  already open.
- **Name windows automatically.** Running `agent` by hand (`agent --claude ~/p`,
  or in the current directory) also names the window after the project.
- **Keep nesting out of the way.** There are two modes, chosen per launch:
  - **no-tmux:** no inner tmux at all. Ctrl+Z gives a shell in the sandbox,
    `fg` returns to the agent.
  - **tmux:** an inner tmux you never see. It has no prefix, no status bar,
    and a popup shell you can open while the agent keeps working.
- **Let the terminal select text.** A plain mouse drag selects text in kitty,
  not in tmux. Mouse-wheel scrolling still works, including inside the inner
  tmux.

### Non-goals

- Showing inner-tmux windows as outer-tmux windows. tmux can't do this; the
  only route is a control-mode client, which would mean writing a renderer.
- Sessions per project (as sesh does). Projects are **windows** in one outer
  session.
- `podman exec` into the sandbox, which doesn't work with krun.

### Anti-goals

- The inner tmux must not take keys the agent or shell might want.
  `C-a` must reach the agent (emacs beginning-of-line) and so must `C-b`.
- Changes for this setup must not change the user's normal tmux
  (`~/.config/tmux/tmux.conf`). Overrides go in `tmux.conf.agent`.

## Constraints and facts established

- **Ctrl+Z.** `agent` runs the agent as `bash -ic 'exec "$@"'`, a shell
  without job control, so Ctrl+Z does nothing. Tested: when Claude Code and
  pi run under an interactive bash with job control (`set -m`), Ctrl+Z stops
  them and gives a prompt, and `fg` resumes them. opencode is untested.
- **Keys through two tmuxes.** Tested on tmux 3.8a with an outer tmux and an
  inner tmux started with `TERM=xterm-256color` (what the sandbox sets).
  Root-table bindings on `C-F10`, `C-F11` and `C-F12` in the inner tmux fire
  when the outer tmux runs `send-keys` with those keys. `prefix None` works.
  The popup toggle (detach the client when the current session is the popup's)
  works.
- **Detach ends the sandbox.** Detaching the inner tmux exits its only client
  and ends the sandbox, so detach must be unbound.
- **Wheel scrolling.** The outer config doesn't override `WheelUpPane`. tmux's
  default passes the wheel to the pane when the pane's program has mouse mode
  on (`mouse_any_flag`), so wheel events reach the inner tmux when it has
  `mouse on`. This still needs checking on the real setup.
- **tmux `-f` and running servers.** `-f` is ignored when a server is already
  running on that socket, so the agent tmux needs its own socket
  (`-L agent`).
- **Free keys.** In the outer config, these prefix keys are free: `a e u v y
  A Z` and others. `prefix t` was bound to sesh in `tmux.conf.local`, a leftover
  the user has since removed, so it's free.
- **`allow-rename` doesn't need changing.** It only covers renames sent by
  apps through escape sequences. A host-side `tmux rename-window` isn't
  affected.
- **One sandbox per workspace.** `agent` won't start a second sandbox on the
  same workspace (flock), so the picker must switch to an open project rather
  than start another.

## Approaches considered

1. **Outer tmux shows inner windows natively** (control mode bridge).
   Rejected: no tool exists for it, and building one means writing a
   terminal renderer.
2. **No inner tmux; extra shells via `podman exec`.** Rejected: exec doesn't
   work with krun.
3. **Chosen: two modes, picked per launch.**
   - no-tmux: job-control shell (Ctrl+Z/`fg`). The agent pauses while you're
     in the shell.
   - tmux: a hidden, prefix-less inner tmux with a popup shell. The agent
     keeps running while you're in the shell.

   The user wanted both, with the choice made at launch.

For mouse selection, the options were Shift+drag (kitty's built-in override,
no changes) and plain drag (kitty `mouse_map … grabbed`, which takes the left
button from tmux). The user chose **plain drag** and accepted losing tmux
left-click: clicking to focus a pane and clicking a window name in the status
bar.

## Design

### 1. agent-sandbox (`agent`) changes

**1a. no-tmux mode: job-control shell.**
When `use_tmux=false`, the sandbox runs an interactive bash with a launcher rc
file (written to the VM config dir, `/opt/sandbox-config`) instead of
`bash -ic 'exec …'`. The rc file:

- sources `~/.bashrc`, then `set -m`;
- starts the agent in the foreground as a job, using the same `--continue`
  logic as today's `run_agent`, and records its PID;
- when the agent stops (Ctrl+Z), prints a one-line hint
  (`agent suspended — fg to return`) and leaves you at the prompt;
- exits bash with the agent's exit status when the agent exits, both
  directly and after a later `fg`. A `PROMPT_COMMAND` check
  (`kill -0 $agent_pid` fails → `exit $status`) handles the `fg` case.

The sandbox therefore still ends when the agent ends, as it does now.

**1b. tmux mode: hidden, prefix-less inner tmux.**
The generated `.tmux.conf` (the `needs_dotfile .tmux.conf` heredoc) becomes:

- `prefix None`, `prefix2 None`, `unbind C-b`. `C-a`/`C-b` go to the agent.
- `bind -n C-F12 switch-client -T prefix`. This is the emergency prefix:
  C-F12 followed by any normal tmux key.
- `bind -n C-F11` toggles a popup shell. If the current session is the popup
  session (`shell`), it detaches it (closing the popup). Otherwise it runs
  `display-popup -E -w 85% -h 85% -d /workspace "tmux new-session -A -s shell"`.
  The popup session stays alive between toggles, so its state is kept.
- `bind -n C-F10 copy-mode`.
- `status off`, `mouse on`, `mode-keys vi`, plus the current
  `escape-time 10`, `history-limit 50000` and `remain-on-exit failed`.
- `unbind d`, `unbind D` and `unbind C-z` in the prefix table, so the inner
  tmux can't be detached or suspended by accident (either would end or freeze
  the sandbox).

This replaces the `C-a` prefix for everyone who uses `agent` in tmux mode.
That's intended: this is the user's own tool. The C-F keys work from any
terminal, with or without an outer tmux.

**1c. Name the outer window.**
When `$TMUX` is set on the host (`agent` runs inside some tmux), and
`tmux_window_name` is true in the agent config (the default), then before
`podman run`:

- `tmux rename-window -t "$TMUX_PANE" "<basename of workspace>"`;
- `tmux set -w -t "$TMUX_PANE" @agent_project "<workspace realpath>"`;
- `tmux set -w -t "$TMUX_PANE" @agent_mode "tmux"|"none"`.

On exit (the existing `cleanup` path), it unsets `@agent_project` and
`@agent_mode` and turns `automatic-rename` back on for that window, so a shell
window used once for `agent` goes back to normal. If the window was opened by
the picker it closes anyway, since the pane exits. Failures are ignored (best
effort; never block a launch).

It targets `$TMUX_PANE`, not the current window, so it's correct even when
another window has focus.

### 2. agent-tmux (this repo)

**2a. Script `agent-tmux`** (bash, installed on `PATH`).

- `agent-tmux pick` runs the fzf picker (meant to run inside
  `display-popup`).
- `agent-tmux open [--tmux|--no-tmux] <path>` switches to the window whose
  `@agent_project` equals `realpath <path>` (searching every session on the
  current server), or opens a new one.

Config: `~/.config/agent-tmux/config` (bash, sourced; written with commented
defaults on first run, the same way `agent` does it):

```sh
project_dirs=(~/src)        # searched for git repos
project_max_depth=4         # how deep below each entry to look
agent_args=()               # e.g. (--claude); passed before the workspace
```

**Finding projects.** For each existing `project_dirs` entry, `find` up to
`project_max_depth` levels for directories containing `.git` (a directory or a
file, so worktrees and submodules count). It doesn't search inside a repo it
has found (prune). An entry that is itself a repo is listed. Results are
deduplicated by realpath. Missing entries are skipped silently.

**Picker.** fzf, run directly inside the popup (`fzf-tmux` isn't needed):

- Each line shows a marker (`●` open, a space otherwise) and the path with
  `$HOME` shown as `~`. Open projects come first, then the rest alphabetically.
- The header shows the keys: `enter open · ctrl-t open in other mode · esc
  cancel`.
- **Enter:** `agent-tmux open <path>`, using the mode from `agent`'s config.
- **Ctrl+T:** opens the project in the other mode (`--tmux` ↔ `--no-tmux`).
  The default is read by sourcing `~/.config/agent-sandbox/config` in a
  subshell and reading `use_tmux` (default true). For an already-open project,
  Ctrl+T just switches to its window.
- Empty result: show "no git repos under: …" and exit.

**Opening a new window.**
`tmux new-window -P -F '#{window_id}' -n <basename> -c <path> -- agent [mode] "${agent_args[@]}" <path>`,
then `set -w -t <id> remain-on-exit failed`, so a failed launch leaves its
error on screen. `agent` (1c) sets the name and options itself as well.

Window-name collisions (two projects with the same basename) are allowed.
Identity is `@agent_project`, never the name.

**2b. `tmux.conf.agent`** (kept in this repo; installed to
`~/.config/tmux/tmux.conf.agent`):

```tmux
source-file ~/.config/tmux/tmux.conf
# prefix t: project picker
bind t display-popup -E -w 80% -h 70% "agent-tmux pick"
# route copy-mode and the shell to the inner tmux in tmux-mode agent windows
bind [ if -F '#{==:#{@agent_mode},tmux}' 'send-keys C-F10' 'copy-mode'
bind a if -F '#{==:#{@agent_mode},tmux}' 'send-keys C-F11'
```

`tmux.conf` sources `tmux.conf.local` itself, before these bindings.

**2c. Launch from `term-agent.desktop`:**

```
Exec=kitty --config <agent kitty conf> tmux -L agent -f ~/.config/tmux/tmux.conf.agent new -A -s agent
```

**2d. kitty config additions** (the user's kitty config for `term-agent`; documented,
not installed by us):

```
mouse_map left press grabbed mouse_selection normal
mouse_map left doublepress grabbed mouse_selection word
mouse_map left triplepress grabbed mouse_selection line
mouse_map left click grabbed mouse_handle_click selection link
```

kitty then handles the left button even while tmux has mouse reporting on.
The wheel still goes to tmux. Selected text goes to the primary selection, and
Ctrl+Shift+C copies it (`copy_on_select clipboard` is optional, the user's
call). A selection across side-by-side panes includes both panes' text.

**2e. README** covering install (script on `PATH`, `tmux.conf.agent`,
desktop `Exec`, kitty lines), the keys table below, and the config.

### Keys summary

| Where | Key | Does |
|---|---|---|
| outer | `prefix t` | project picker |
| outer, tmux-mode window | `prefix [` | inner copy mode (scrollback lives there) |
| outer, tmux-mode window | `prefix a` | toggle popup shell in sandbox |
| anywhere in tmux mode | `C-F10` / `C-F11` | copy mode / popup shell |
| anywhere in tmux mode | `C-F12` | emergency inner prefix |
| no-tmux mode | `Ctrl+Z`, then `fg` | shell in sandbox, then back |
| mouse | wheel | scroll (inner tmux in tmux mode) |
| mouse | drag | kitty selection |

## Deliverables

- **agent-sandbox:** commits in its own repo (1a, 1b, 1c, README updates),
  exported as numbered `git format-patch` files to `/output/agent-sandbox/`.
- **agent-tmux (this repo):** `agent-tmux`, `tmux.conf.agent`, README, this
  doc. Exported as patches to `/output/agent-tmux/`.

## Left to the builder

- Exact rc file mechanics for 1a (quoting of agent args into the rc file;
  `PROMPT_COMMAND` details).
- Whether opencode handles Ctrl+Z. If it doesn't, say so in the README; don't
  work around it.
- Checking wheel pass-through and the kitty `mouse_map` lines on the real
  setup (they can't be tested in the build sandbox, which has no kitty or
  podman/krun). Say so explicitly in the hand-off.
- Tests: bash scripts that exercise `agent-tmux` (project discovery, open/switch,
  marker) against a throwaway `tmux -L` server, and the inner tmux config
  (keys via `send-keys`, as in the design tests).
