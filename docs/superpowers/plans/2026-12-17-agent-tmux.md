# agent-tmux Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A project picker and automatic window naming for the outer tmux, with two sandbox modes: no-tmux (Ctrl+Z gives a shell) and a hidden, prefix-less inner tmux.

**Architecture:** There are two repos. In `agent-sandbox/agent`, three changes: a job-control launcher rc file for no-tmux mode, a generated inner `tmux.conf` in the VM config dir, and host-side window marking. In this repo (`/workspace`): a bash `agent-tmux` script (`list`, `open`, `pick`) and `tmux.conf.agent`. Tests are plain bash scripts that drive throwaway `tmux -L` servers.

**Tech Stack:** bash, tmux ≥ 3.2 (3.8a here), fzf (on the user's machine; not installed in the build sandbox), shellcheck.

**Spec:** `docs/superpowers/specs/2026-12-17-agent-tmux-design.md`

## Global Constraints

- Inner tmux: `prefix None`, `prefix2 None`; root keys `C-F10` copy-mode, `C-F11` popup shell toggle (session `shell`, `-w 85% -h 85% -d /workspace`), `C-F12` emergency prefix; `status off`, `mouse on`, `mode-keys vi`, `escape-time 10`, `history-limit 50000`, `remain-on-exit failed`; prefix-table `d`, `D`, `C-z` unbound.
- Window options: `@agent_project` (workspace realpath), `@agent_mode` (`tmux` | `none`).
- agent config: `tmux_window_name=true` default; validated true/false like `use_tmux`.
- agent-tmux config: `~/.config/agent-tmux/config` (`$XDG_CONFIG_HOME` honoured), keys `project_dirs=(~/src)`, `project_max_depth=4`, `agent_args=()`.
- Picker: marker `●` for open, display `~` for `$HOME`, open first then alphabetical; keys `enter`, `ctrl-t` (other mode), `esc`. Header text: `enter open · ctrl-t open in other mode · esc cancel`.
- No-tmux hint text on suspend: `agent suspended — fg to return`.
- Outer bindings (`tmux.conf.agent`): `prefix t` picker popup `-w 80% -h 70%`; `prefix [` → `send-keys C-F10` in tmux-mode windows, else `copy-mode`; `prefix a` → `send-keys C-F11` in tmux-mode windows.
- Never block an `agent` launch on a tmux failure (window marking is best effort).
- Work on a branch in each repo (`agent-tmux`); don't stage `/workspace/.gitignore` (it's the user's change). Export with `git format-patch` (4-digit numbering) to `/output/agent-sandbox/` (base `69bbf9e`) and `/output/agent-tmux/` (base `658f497`).
- Commits: no Co-Authored-By; identity comes from the environment.

## Review Focus

1. Project paths containing spaces. The picker lists them, and `open` launches and switches correctly. Pinned in Task 4 and Task 5 tests.
2. `agent` run outside tmux (`$TMUX` unset) or with tmux unreachable. It makes no rename attempt, prints no error, and the launch continues. Pinned in Task 3.
3. In no-tmux mode the agent exits non-zero without ever being suspended. The shell exits right away with the same status, and no prompt is left behind. Pinned in Task 2.
4. Overlapping or symlinked `project_dirs` (`~/src` and `~/src/work`, or a symlink to `~/src`). Each repo is listed once. Pinned in Task 4.
5. The project is already open in a *different session* on the same server. `open` switches the client to that session and window and doesn't start a second sandbox. Pinned in Task 5.

---

## Part A — agent-sandbox (`/workspace/agent-sandbox`, branch `agent-tmux`)

Testing note: `agent` can't be sourced (it runs on load). Tests pull the pieces they need out of it. `tests/lib.sh` provides:

- `extract_heredoc <file> <MARKER>`: prints the body of the heredoc opened with `<<'MARKER'`;
- `extract_func <file> <name>`: prints `name() {` … the first line that is `}`;
- `tmux_srv`: a unique `-L` socket name, killed on EXIT;
- `wait_for <timeout_s> <cmd…>`: polls every 0.1s;
- `pass`/`fail`, with the script exiting non-zero on any failure.

`tests/run.sh` runs every `tests/test-*.sh`.

### Task 1: Inner tmux config (prefix-less, popup shell)

**Files:**
- Create: `agent-sandbox/tests/lib.sh`, `agent-sandbox/tests/run.sh`, `agent-sandbox/tests/test-inner-tmux.sh`
- Modify: `agent-sandbox/agent`. In `update_vm_config` (~l.1336), write `$vm_config_dir/tmux.conf` from a heredoc `<<'TMUX_CONF_EOF'`. Delete the `needs_dotfile .tmux.conf` block (~l.2208-2220). Change the tmux cmd (~l.2256).
- Modify: `agent-sandbox/README.md`: the `--tmux` line (l.160) and a new "Keys in tmux mode" subsection with the C-F table.

**Interfaces:**
- Produces: `/opt/sandbox-config/tmux.conf` in the VM. The tmux-mode cmd becomes `tmux -f /opt/sandbox-config/tmux.conf new-session -s "$agent" -n "$agent" -- …`. Leave out `-f …` when the skel has `.tmux.conf` (`[[ -e $skel_mount/.tmux.conf || -L $skel_mount/.tmux.conf ]]`); that's the user override, kept as today.

Note: this replaces the spec's "generated `.tmux.conf` in the home". The VM config dir is rewritten at every launch, so persistent homes holding an old `C-a` `.tmux.conf` don't keep it.

- [ ] **Step 1: Write `tests/test-inner-tmux.sh`.** Extract the conf to a temp file. Start an outer server `-x 120 -y 30` whose pane runs `env -u TMUX TERM=xterm-256color tmux -L <inner> -f <conf> new -s agent -- bash --norc` (with `cd` to a temp dir standing in for `/workspace`; sed `/workspace` → that dir in the extracted conf). Assertions:
  - `test_ctrl_a_reaches_pane`: send `cat -v` Enter, then `C-a`. The outer `capture-pane` contains `^A`.
  - `test_status_off`: `tmux -L inner show -gv status` = `off`.
  - `test_c_f10_copy_mode`: outer `send-keys C-F10` → inner `#{pane_in_mode}` = `1`; `q` → `0`.
  - `test_c_f11_toggles_popup`: `C-F11` → inner session `shell` exists with `session_attached` = 1; `C-F11` again → `shell` attached = 0 and `agent` attached = 1.
  - `test_detach_unbound`: `C-F12` then `d` → the inner session `agent` is still attached after 0.5s.
  - `test_emergency_prefix`: `C-F12` then `c` → inner window count is 2.
- [ ] **Step 2: Run `bash tests/test-inner-tmux.sh`.** Expected: FAIL (marker `TMUX_CONF_EOF` not found).
- [ ] **Step 3: Implement.** Write the heredoc with the values from Global Constraints. The popup toggle is `bind -n C-F11 if -F '#{==:#{session_name},shell}' detach-client { display-popup -E -w 85% -h 85% -d /workspace "tmux new-session -A -s shell" }`. Make the cmd change, delete the old dotfile block, and update the README.
- [ ] **Step 4: Run `bash tests/run.sh && shellcheck agent tests/*.sh`.** Expected: all pass, no new shellcheck findings (compare against `git stash` baseline if any pre-exist).
- [ ] **Step 5: Commit** `feat(tmux): prefix-less inner tmux with popup shell and C-F keys`.

### Task 2: No-tmux mode with job control

**Files:**
- Modify: `agent-sandbox/agent`. In `update_vm_config`, write `$vm_config_dir/agent.rc` from heredoc `<<'AGENT_RC_EOF'`. Change the cmd building (~l.2245-2258).
- Create: `agent-sandbox/tests/test-agent-rc.sh`
- Modify: `agent-sandbox/README.md`: `--no-tmux` now gives Ctrl+Z / `fg`. Note that opencode is untested.

**Interfaces:**
- Produces: when `use_tmux=false`, `cmd=(bash --rcfile /opt/sandbox-config/agent.rc -i -s "$agent" "$@")`, with env `-e SANDBOX_CLAUDE_CONTINUE=1` added to podman args when `continue_session` is true and the agent is claude. The rc file sees the agent and its args as `$@` (tested: `bash --rcfile X -i -s a "b c"` gives the rc `$#`=2).
- The tmux path keeps `bash -ic "$run_agent"`.
- rc contract:
  - source `~/.bashrc` if readable, then `set -m`;
  - when `SANDBOX_CLAUDE_CONTINUE=1` and `compgen -G "$HOME/.claude/projects/-workspace/*.jsonl"` matches, insert `--continue` after `$1`;
  - run `"$@"` in the foreground and record the agent's PID (`$!` isn't set for a foreground job; take it from `jobs -p %1` after a stop, or start it as `"$@" &` then `fg %1` — the implementer picks; the test decides);
  - exit status 148 (stopped) → print the hint and stay at the prompt; any other status → `exit` with it;
  - `PROMPT_COMMAND`: when the agent PID is gone (`! kill -0`), `exit` with the status `wait` reports (or the last `$?` after `fg`).
- `bash` as the agent (`--shell`) also goes through the rc, which is harmless.

- [ ] **Step 1: Write `tests/test-agent-rc.sh`.** Extract the rc. A stub agent `$tmp/fake` prints `READY $*`, then `read line; exit "${line:-0}"`. Each test runs `bash --rcfile <rc> -i -s $tmp/fake a "b c"` in a `tmux -L` pane with `remain-on-exit on`, and `HOME` set to a temp dir.
  - `test_args_passed`: the pane shows `READY a b c`, and `$#` is 2 (have the stub print `$#`).
  - `test_exit_status_direct`: send `7` Enter → `#{pane_dead}`=1, `#{pane_dead_status}`=7, and the capture contains no `$ ` prompt line.
  - `test_suspend_and_resume`: send `C-z` → the capture contains `agent suspended — fg to return`; send `echo hi` Enter → `hi`; send `fg` Enter, then `3` Enter → pane dead, status 3.
  - `test_claude_continue`: `SANDBOX_CLAUDE_CONTINUE=1`, with `$HOME/.claude/projects/-workspace/x.jsonl` present → `READY --continue a b c`; with the file absent → no `--continue`.
- [ ] **Step 2: Run `bash tests/test-agent-rc.sh`.** Expected: FAIL (marker missing).
- [ ] **Step 3: Implement** the rc heredoc and the cmd/env change.
- [ ] **Step 4: Run `bash tests/run.sh && shellcheck agent tests/*.sh`.** Expected: pass.
- [ ] **Step 5: Commit** `feat(no-tmux): run the agent under job control so Ctrl+Z gives a shell`.

### Task 3: Mark the outer tmux window

**Files:**
- Modify: `agent-sandbox/agent`:
  - defaults near `use_tmux=true` (~l.523): `tmux_window_name=true`, with a comment;
  - `write_default_config`: a commented line `# tmux_window_name=true  # name the tmux window after the project`;
  - validation next to `use_tmux`'s;
  - new functions next to `cleanup`;
  - calls: mark right before `container_started=true` (~l.2445), unmark at the end of `cleanup`.
- Create: `agent-sandbox/tests/test-window-mark.sh`
- Modify: `agent-sandbox/README.md`: config list and a sentence under Usage.

**Interfaces:**
- Produces:
  - `tmux_window_mark <workspace> <mode>` (mode `tmux`|`none`): returns 0 always. No-op unless `$tmux_window_name` is true and `$TMUX` and `$TMUX_PANE` are set. Runs `tmux rename-window -t "$TMUX_PANE" -- "${workspace##*/}"` and `tmux set -w -t "$TMUX_PANE" @agent_project "$workspace"` and `@agent_mode "$mode"`, all with stderr discarded. Sets a global `window_marked=true` on success.
  - `tmux_window_unmark`: when `window_marked` is true, runs `set -wu` on both options and `set -w automatic-rename on` (target `$TMUX_PANE`).
  - Task 5 relies on the exact option names.
- Call: `tmux_window_mark "$workspace" "$($use_tmux && echo tmux || echo none)"`.

- [ ] **Step 1: Write `tests/test-window-mark.sh`.** Extract both functions with `extract_func` and `eval` them. Start a `tmux -L` server with window `w`. Set `TMUX="$(tmux -L s display -p '#{socket_path}'),1,0"` and `TMUX_PANE=<pane id>`.
  - `test_mark`: `tmux_window_mark "/tmp/my proj" tmux` → window name is `my proj`, `@agent_project` is `/tmp/my proj`, `@agent_mode` is `tmux`.
  - `test_unmark`: after mark+unmark, `show -wv @agent_project` is empty and `automatic-rename` is `on`.
  - `test_no_tmux_env`: `TMUX` unset → returns 0, prints nothing, the window name doesn't change.
  - `test_disabled`: `tmux_window_name=false` → no change.
  - `test_dead_server`: `TMUX` pointing at a nonexistent socket → returns 0 and prints nothing to stderr.
- [ ] **Step 2: Run `bash tests/test-window-mark.sh`.** Expected: FAIL (function not found).
- [ ] **Step 3: Implement** the functions, calls, default, validation, config comment and README.
- [ ] **Step 4: Run `bash tests/run.sh && shellcheck agent tests/*.sh`.** Expected: pass.
- [ ] **Step 5: Commit** `feat: name the outer tmux window after the project`.

## Part B — agent-tmux (`/workspace`, branch `agent-tmux`)

`tests/lib.sh` here is the same idea, minus the extractors (copy `tmux_srv`, `wait_for`, `pass`/`fail`). The script lives at `/workspace/agent-tmux`. Env hooks for tests: `AGENT_TMUX_AGENT` (the agent command, default `agent`), `XDG_CONFIG_HOME`, and `HOME`.

### Task 4: `agent-tmux list` — project discovery

**Files:**
- Create: `agent-tmux`, `tests/lib.sh`, `tests/run.sh`, `tests/test-list.sh`

**Interfaces:**
- Produces:
  - `load_config`: writes the default config with commented defaults on first run (like `agent`'s `write_default_config`), then sources it.
  - `find_projects`: prints project realpaths, one per line, unique, NUL-safe internally. Skips paths containing a newline or tab.
  - `open_projects`: prints the `@agent_project` of every window on the current server (`tmux list-windows -a -F '#{@agent_project}'`, non-empty, unique). Prints nothing when not in tmux.
  - `agent-tmux list`: prints `<marker>\t<display>\t<realpath>`. The marker is `●` or a space; display is the realpath with `$HOME` shown as `~`. Open entries come first, then the rest, each group sorted by display.
- `find_projects` algorithm: for each existing `project_dirs` entry, resolve it with `realpath "$dir"` (so symlinked entries work), then run `find "$real" -maxdepth "$((project_max_depth + 1))" -name .git -prune -printf '%h\0'`. That matches a `.git` dir *or* file, and the +1 is there because `.git` sits one level below the repo. Merge the results from all entries, dedupe them, and drop any result under another result (repos nested inside a repo).

- [ ] **Step 1: Write `tests/test-list.sh`.** Fixture under temp `HOME`: `src/a/.git/`, `src/b c/.git/`, `src/grp/d/.git/`, `src/a/vendor/x/.git/` (nested), `src/w/.git` as a *file*, `src/too/deep/1/2/3/e/.git/`, and the symlink `link → src`. Config: `project_dirs=("$HOME/src" "$HOME/src/grp" "$HOME/link" "$HOME/missing")`, `project_max_depth=4`.
  - `test_finds_repos`: column 3 is exactly `{a, b c, grp/d, w}` under `$HOME/src`.
  - `test_nested_pruned`: `vendor/x` is absent.
  - `test_depth_limit`: `e` is absent.
  - `test_dedupe`: each path appears once.
  - `test_display`: column 2 for `a` is `~/src/a`.
  - `test_open_marked_first`: with a `tmux -L` server, `TMUX` set and one window holding `@agent_project=$HOME/src/w`, line 1 is `●\t~/src/w\t…`.
  - `test_default_config_written`: with no config, `list` creates `$XDG_CONFIG_HOME/agent-tmux/config` containing `project_dirs=`.
- [ ] **Step 2: Run `bash tests/test-list.sh`.** Expected: FAIL (`agent-tmux` missing).
- [ ] **Step 3: Implement** `load_config`, `find_projects`, `open_projects` and the `list` subcommand (with a `case "$1"` dispatcher and a `usage`).
- [ ] **Step 4: Run `bash tests/run.sh && shellcheck agent-tmux tests/*.sh`.** Expected: pass.
- [ ] **Step 5: Commit** `feat: agent-tmux list finds git projects`.

### Task 5: `agent-tmux open`

**Files:**
- Modify: `agent-tmux`
- Create: `tests/test-open.sh`

**Interfaces:**
- Consumes: `@agent_project`/`@agent_mode` (Task 3 names), `load_config`.
- Produces: `agent-tmux open [--tmux|--no-tmux] <path>`.
  - It errors (exit 1, with a message) when `$TMUX` is unset or the path isn't a directory.
  - `p=$(realpath "$path")`. If a window has `@agent_project == $p` (`list-windows -a -F '#{session_name}:#{window_id} #{@agent_project}'`, compare after the first space), it runs `switch-client -t <session>` and `select-window -t <window_id>`.
  - Otherwise it runs `id=$(tmux new-window -P -F '#{window_id}' -n "${p##*/}" -c "$p" -- $AGENT_TMUX_AGENT [mode] "${agent_args[@]}" "$p")` and then `tmux set -w -t "$id" remain-on-exit failed`.
  - The mode flag is passed only when given.

- [ ] **Step 1: Write `tests/test-open.sh`.** The stub agent writes `printf '%s\n' "$@" > $tmp/args.<n>` and then sleeps. Use a `tmux -L` server with two sessions, `s1` and `s2`, and run the tests from a client context: `TMUX` set and target session `s1`.
  - `test_open_new`: `open --no-tmux "$HOME/src/b c"` → a new window named `b c`, its `pane_current_path` is the realpath, and the args file is `--no-tmux`, `agent_args…`, the realpath. `remain-on-exit` is `failed`.
  - `test_open_existing_switches`: set `@agent_project` on a window in `s2` and run `open` on that path → window count is unchanged and `s2`'s active window is the marked one. (`switch-client` needs a client; attach one with `script -qc "tmux -L … attach -t s1" /dev/null &` and check `#{client_session}` = `s2`.)
  - `test_open_missing_dir`: exit 1, stderr contains `not a directory`.
  - `test_open_outside_tmux`: `TMUX` unset → exit 1.
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement** `open`.
- [ ] **Step 4: Run `bash tests/run.sh && shellcheck agent-tmux tests/*.sh`** → pass.
- [ ] **Step 5: Commit** `feat: agent-tmux open switches to or opens a project window`.

### Task 6: `agent-tmux pick`, `tmux.conf.agent`, README

**Files:**
- Modify: `agent-tmux`
- Create: `tmux.conf.agent`, `README.md`, `tests/test-pick.sh`
- Modify: `docs/superpowers/specs/2026-12-17-agent-tmux-design.md`. Change "replaces the leftover sesh binding on t" to "t (free; the sesh binding is removed)".

**Interfaces:**
- Consumes: `list`, `open`.
- Produces:
  - `default_use_tmux`: prints `true`/`false` by running `( use_tmux=true; source "${XDG_CONFIG_HOME:-$HOME/.config}/agent-sandbox/config" 2>/dev/null; echo "$use_tmux" )`.
  - `agent-tmux pick`: pipes `list` into `fzf --delimiter=$'\t' --with-nth=1,2 --expect=ctrl-t --no-sort --reverse --header='<Global Constraints text>'`.
    - Empty list → print `no git repos under: <project_dirs>`, wait for Enter (it's in a popup) and exit 0.
    - Esc/empty selection → exit 0.
    - `ctrl-t` → `open` with the flag opposite to `default_use_tmux`.
    - Enter → `open` with no flag.
- `tmux.conf.agent`: exactly the block in spec §2b, with `bind t` as given.

- [ ] **Step 1: Write `tests/test-pick.sh`.** Put a stub `fzf` on `PATH`: it reads stdin into `$tmp/fzf.in` and prints `$FZF_STUB_OUT` (e.g. `$'ctrl-t\n●\t~/src/a\t/abs/a'`). Stub `agent-tmux open` through an env hook `AGENT_TMUX_OPEN_CMD` that defaults to calling the script itself; the stub records its args.
  - `test_enter_opens_default`: key line empty → open args are `/abs/a`.
  - `test_ctrl_t_flips`: agent-sandbox config `use_tmux=false` → open args are `--tmux /abs/a`; no config → `--no-tmux /abs/a`.
  - `test_cancel`: empty stub output → exit 0, `open` not called.
  - `test_conf_loads`: start a server with `-f tmux.conf.agent`, `HOME` set to a temp dir whose `.config/tmux/tmux.conf` is the user's (copy `dot_config/tmux/tmux.conf`). Then `list-keys -T prefix t` contains `agent-tmux pick`, and `list-keys -T prefix [` contains `C-F10`.
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement** `pick` and `default_use_tmux`, and write `tmux.conf.agent` and the README. The README covers:
  - install: the script on `PATH`; `tmux.conf.agent` → `~/.config/tmux/`; the desktop `Exec` line from spec §2c, including why `-L agent` is needed;
  - the kitty `mouse_map` lines from spec §2d;
  - the config keys;
  - the keys table from the spec;
  - "verify on your machine": wheel pass-through, the kitty lines, opencode Ctrl+Z.

  Update the spec line too.
- [ ] **Step 4: Run `bash tests/run.sh && shellcheck agent-tmux tests/*.sh`** → pass.
- [ ] **Step 5: Commit** `feat: agent-tmux pick, tmux.conf.agent and README`. Include this plan and the spec in the repo's first commit on the branch if they're not committed yet.

### Task 7: Export patches

- [ ] Run `git -C agent-sandbox format-patch 69bbf9e -o /output/agent-sandbox`. Expected: `0001-…` to `0003-…`.
- [ ] Run `git -C /workspace format-patch 658f497 -o /output/agent-tmux`. Expected: `0001-…` onward. Don't overwrite existing files: if any target name exists, stop and ask.
- [ ] Tell the user the host paths, and that wheel pass-through, kitty selection and opencode Ctrl+Z are unverified.
