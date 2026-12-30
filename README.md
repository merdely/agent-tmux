# agent-tmux

A project picker for running [agent-sandbox](agent-sandbox/README.md)
sandboxes in tmux, one window per project.

- `prefix t` opens a picker listing the git repos under your project
  directories. Enter switches to the project's window if it's open,
  otherwise opens a new window named after the project running `agent`.
- `agent` names the window itself, so `agent --claude ~/src/proj` typed in
  any tmux window gets the same treatment.
- Two sandbox modes, chosen per launch:
  - **tmux mode** (`agent --tmux`, agent's default): the sandbox runs a
    tmux you never see: no prefix, no status bar. A popup shell lets you
    troubleshoot in the sandbox while the agent keeps working.
  - **no-tmux mode** (`agent --no-tmux`): no tmux in the sandbox at all.
- In both modes, **Ctrl+Z** suspends the agent and gives you a shell in
  the sandbox, `fg` goes back.

## Install

1. Put `agent-tmux` on the `PATH` the agent tmux server starts with (it needs `fzf` and `tmux` ≥ 3.2, and
   `agent` from agent-sandbox with the matching changes).
   If `prefix t` shows `command not found: agent-tmux`, the tmux server's
   `PATH` lacks it: see the `Exec` line in step 3, then restart the server
   (`tmux -L agent kill-server`). Esc closes the popup.
2. Copy `tmux.conf.agent` to `~/.config/tmux/tmux.conf.agent`. It sources
   your `~/.config/tmux/tmux.conf` and adds the bindings below. It also
   sets `extended-keys always`, so Ctrl+Return and Shift+Return reach
   Claude Code in no-tmux mode (with only `on`, tmux turns them into a
   plain Enter there). It applies to windows created after it's set:
   restart the server (`tmux -L agent kill-server`) after changing it.
3. Start the agent tmux from `term-agent.desktop`:

   ```
   Exec=kitty --config <your agent kitty conf> zsh -ic 'exec tmux -L agent -f ~/.config/tmux/tmux.conf.agent new -A -s agent'
   ```

   `zsh -ic` starts the tmux server with your interactive shell's `PATH`
   (a desktop launch usually lacks folders your `.zshrc` adds, like
   `~/.local/bin`), so it finds `agent-tmux` and the picker finds `agent`.
   `-L agent` gives it its own tmux server. tmux ignores `-f` when a
   server is already running on the socket, so without it your
   overrides wouldn't load whenever another tmux was open.
4. For selecting text with a plain mouse drag (kitty selects, not tmux),
   add to that kitty config:

   ```
   mouse_map left press grabbed mouse_selection normal
   mouse_map left doublepress grabbed mouse_selection word
   mouse_map left triplepress grabbed mouse_selection line
   mouse_map left click grabbed mouse_handle_click selection link
   ```

   kitty then keeps the left button even while tmux has the mouse; the
   wheel still goes to tmux. You lose tmux's left-click (focusing a pane,
   clicking a window in the status bar). Selected text goes to the primary
   selection; Ctrl+Shift+C copies it (or set `copy_on_select clipboard`).
   A selection across side-by-side panes takes text from both.

## Config

`~/.config/agent-tmux/config` (bash; `$XDG_CONFIG_HOME` is honoured),
written with commented defaults on first run:

```sh
project_dirs=("$HOME/src")  # searched for git repos
project_max_depth=4         # levels below each entry a repo may be
agent_args=()               # options for agent, e.g. (--claude)
git_init=true               # git init directories the picker creates
```

A repo is a directory with `.git` (a directory, or a file for worktrees
and submodules). Repos inside a repo aren't listed, and overlapping or
symlinked entries list each repo once.

The list starts with open projects (●), then recently used ones, both
newest first, then the rest by name. Once you type, fzf ranks the matches
best first; equally good matches keep that order. "Recently used" is
`~/.local/state/agent-tmux/recent` (`$XDG_STATE_HOME` is honoured) on the
machine running tmux: every open, or switch to an open window, from the
picker or `agent-tmux open`, with or without `--noagent`, moves the project
to the top. It keeps the last 100 directories that still exist; delete
it to start over.

The picker's header shows what Enter will open with, e.g.
`mode: no-tmux · agent: claude`. Every `prefix t` starts from agent's own
config (`use_tmux` and `default_agent` in `~/.config/agent-sandbox/config`).
**Ctrl+T** toggles the mode and **Ctrl+O** cycles the agent (claude →
opencode → pi) for that picker only. With fzf 0.45 or newer, these keys
(and Alt+G, Alt+R below) just update the header: what you typed and the
highlighted project stay put. Older fzf restarts with what you typed, back
at the top of the list. The chosen
agent wins over one in `agent_args`. A project that is already open is
just switched to (its sandbox is running already). Ctrl+J/Ctrl+K move
down/up, like Ctrl+N/Ctrl+P, even if `FZF_DEFAULT_OPTS` rebinds them.

To open something outside your project directories, type its path and
press **Alt+Enter**: `~/scratch/idea`, `/srv/thing`, or a path relative to
your home. It doesn't have to be a git repo, and a missing directory is
created. Plain Enter opens a typed path only when nothing in the list
matches and the directory already exists (a typo never creates one).

A directory Alt+Enter creates is also `git init`'ed while the header says
`git init: on`, so it is listed as a project from then on. That starts from
`git_init` in the config (default `true`); **Alt+G** toggles it for that
picker only. An existing directory is never touched.

**Alt+R** turns on `reset: on` for that picker only: the project opens
with `agent --reset`, which discards the sandbox's saved changes to the
workspace (export what you want first). It always starts off, and has no
effect on a project that is already open: that window is just switched to
(its sandbox is running). Shell windows (`--noagent`) have no reset.

## Keys

| Where | Key | Does |
|---|---|---|
| outer tmux | `prefix t` | project picker (Ctrl+J/K or Ctrl+N/P move, Enter open, Alt+Enter open typed path, Ctrl+T toggle mode, Ctrl+O cycle agent, Alt+G toggle git init, Alt+R toggle reset, Esc cancel) |
| outer, tmux-mode window | `prefix [` | the sandbox tmux's copy mode (it has the scrollback) |
| outer, tmux-mode window | `prefix a` | toggle the popup shell in the sandbox |
| tmux mode, directly | `C-F10` / `C-F11` | copy mode / popup shell |
| tmux mode, directly | `C-F12` | the sandbox tmux's emergency prefix |
| both modes | Ctrl+Z, then `fg` | shell in the sandbox (agent paused), then back to the agent |
| mouse | wheel | scroll (in tmux mode, the sandbox tmux's scrollback) |
| mouse | drag | kitty selection (with the kitty lines above) |

In other windows, `prefix [` is plain copy mode and `prefix a` does nothing.

## Commands

```
agent-tmux pick                         the picker (run in a tmux popup)
agent-tmux open [--tmux|--no-tmux] [--claude|--opencode|--pi] [--reset] DIR
                                        switch to DIR's window, or open one
agent-tmux list                         the picker's lines
agent-tmux --noagent pick|open DIR|list the same with plain shell windows
agent-tmux --version
```

## Shell windows (--noagent)

`agent-tmux --noagent pick` is the same picker for non-agent work: no
mode or agent in the header (git init and Alt+G work the same), and Enter (or Alt+Enter for a typed path)
opens a window named after the project running your shell in it, or
switches to that project's shell window when one is open. Shell windows
are tracked apart from agent windows (`@shell_project` instead of
`@agent_project`), so a project can have one of each. It works in any
tmux, e.g. in your everyday `~/.config/tmux/tmux.conf`:

```tmux
bind T display-popup -EE -w 80% -h 70% "agent-tmux --noagent pick"
```

## Check on your machine

These couldn't be tested where agent-tmux was built (no kitty, podman or
krun there):

- mouse-wheel scrolling reaching the sandbox's tmux through the outer one;
- the kitty `mouse_map` lines;
- Ctrl+Z in opencode (Claude Code and pi were tested);
- the picker with the real fzf (tests use a stand-in).

## Tests

```
bash tests/run.sh
```
