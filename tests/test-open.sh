#!/usr/bin/env bash
# shellcheck disable=SC2329  # helpers are called through check/wait_for
# agent-tmux open: switch to the project's window (any session on the
# server), or open a new window running agent there.
# shellcheck source=tests/lib.sh disable=SC1091
. "$(dirname "$0")/lib.sh"

export HOME=$TMPROOT/home XDG_CONFIG_HOME=$TMPROOT/home/.config
mkdir -p "$XDG_CONFIG_HOME/agent-tmux" "$HOME/src/b c" "$HOME/src/other"
echo 'agent_args=(--claude --web)' > "$XDG_CONFIG_HOME/agent-tmux/config"
proj=$(realpath "$HOME/src/b c")
other=$(realpath "$HOME/src/other")

stub=$TMPROOT/agent-stub
cat > "$stub" <<S
#!/usr/bin/env bash
printf '%s\n' "\$@" > "$TMPROOT/args"
sleep 60
S
chmod +x "$stub"
export AGENT_TMUX_AGENT=$stub

srv=$(tmux_srv)
t() { tmux -L "$srv" "$@"; }
t -f /dev/null new -d -s s1 -x 100 -y 30
t new -d -s s2
t neww -d -t s2
sock=$(t display -p '#{socket_path}')
# A client attached to s1, as when the picker runs from a popup
script -qc "tmux -L $srv attach -t s1" /dev/null > /dev/null 2>&1 < /dev/null &
client_up() { [ -n "$(t lsc -F x)" ]; }
wait_for 3 client_up || { fail setup "no client"; finish; }
TMUX_PANE=$(t display -p -t s1 '#{pane_id}')
export TMUX="$sock,1,0" TMUX_PANE

windows() { t list-windows -a | wc -l; }

n0=$(windows)
"$AGENT_TMUX" open --no-tmux --pi "$HOME/src/b c"; rc=$?
check test_open_new_rc [ "$rc" = 0 ]
check test_open_new_window [ "$(windows)" = $((n0 + 1)) ]
win=$(t list-windows -t s1 -F '#{window_name}|#{window_id}' | grep '^b c|' | cut -d'|' -f2)
check test_open_new_name [ -n "$win" ]
args_written() { [ -s "$TMPROOT/args" ]; }
wait_for 3 args_written
# the chosen agent comes after agent_args, so it wins
check test_open_new_args [ "$(cat "$TMPROOT/args" 2>/dev/null)" = "$(printf '%s\n' --no-tmux --claude --web --pi "$proj")" ]
check test_open_new_cwd [ "$(t display -p -t "$win" '#{pane_current_path}')" = "$proj" ]
check test_open_new_remain [ "$(t show -wv -t "$win" remain-on-exit)" = failed ]

# Already open in another session: switch there, no new window
target=$(t display -p -t s2:1 '#{window_id}')
t set -w -t "$target" @agent_project "$other"
n1=$(windows)
"$AGENT_TMUX" open "$HOME/src/other"; rc=$?
check test_open_existing_rc [ "$rc" = 0 ]
check test_open_existing_no_new_window [ "$(windows)" = "$n1" ]
check test_open_existing_client_session [ "$(t lsc -F '#{client_session}')" = s2 ]
check test_open_existing_active_window [ "$(t display -p -t s2 '#{window_id}')" = "$target" ]

# --noagent: a shell window, marked @shell_project, switched to when open
n2=$(windows)
"$AGENT_TMUX" --noagent open "$HOME/src/other"; rc=$?
check test_noagent_open_rc [ "$rc" = 0 ]
check test_noagent_ignores_agent_window [ "$(windows)" = $((n2 + 1)) ]
shwin=$(t list-windows -a -F '#{window_id} #{@shell_project}' | grep " $other\$" | cut -d' ' -f1)
check test_noagent_marked [ -n "$shwin" ]
check test_noagent_name [ "$(t display -p -t "$shwin" '#{window_name}')" = other ]
check test_noagent_cwd [ "$(t display -p -t "$shwin" '#{pane_current_path}')" = "$other" ]
check test_noagent_runs_shell [ "$(t display -p -t "$shwin" '#{pane_start_command}')" = "" ]
check test_noagent_no_agent_mark [ -z "$(t show -wv -t "$shwin" @agent_project 2>/dev/null)" ]
t select-window -t s2:1
"$AGENT_TMUX" --noagent open "$HOME/src/other"
check test_noagent_existing_no_new_window [ "$(windows)" = $((n2 + 1)) ]
check test_noagent_existing_active [ "$(t display -p '#{window_id}')" = "$shwin" ]
# and agent open doesn't take the shell window for its own
t set -wu -t "$target" @agent_project
n3=$(windows)
"$AGENT_TMUX" open "$HOME/src/other"
check test_agent_ignores_shell_window [ "$(windows)" = $((n3 + 1)) ]

# Every open (new window or switch) moves the project to the top of the
# recent list, deduped, capped at 100, dropping directories that are gone
recent=$HOME/.local/state/agent-tmux/recent
check test_recent_written [ "$(head -1 "$recent" 2>/dev/null)" = "$other" ]
check test_recent_deduped [ "$(grep -cxF "$other" "$recent")" = 1 ]
check test_recent_has_earlier [ "$(sed -n 2p "$recent")" = "$proj" ]
{ for i in $(seq 1 150); do mkdir -p "$HOME/r/$i"; echo "$HOME/r/$i"; done; echo "$HOME/gone"; } > "$recent"
"$AGENT_TMUX" open "$HOME/src/b c"
check test_recent_top_after_switch [ "$(head -1 "$recent")" = "$proj" ]
check test_recent_capped [ "$(wc -l < "$recent")" = 100 ]
check test_recent_drops_missing bash -c '! grep -qx -- "$1" "$2"' _ "$HOME/gone" "$recent"

# --reset (with --yes: the picker toggle is the confirmation) goes to agent,
# after the chosen agent; not with --noagent
mkdir -p "$HOME/src/fresh"; rm -f "$TMPROOT/args"
"$AGENT_TMUX" open --tmux --claude --reset "$HOME/src/fresh"
wait_for 3 args_written
check test_open_reset_args [ "$(cat "$TMPROOT/args" 2>/dev/null)" = "$(printf '%s\n' --tmux --claude --web --claude --reset --yes "$(realpath "$HOME/src/fresh")")" ]
"$AGENT_TMUX" --noagent open --reset "$HOME/src/fresh" 2>/dev/null; rc=$?
check test_noagent_rejects_reset [ "$rc" = 2 ]

err=$("$AGENT_TMUX" open "$HOME/nope" 2>&1); rc=$?
check test_open_missing_dir_rc [ "$rc" = 1 ]
check test_open_missing_dir_msg grep -q 'not a directory' <<< "$err"

(unset TMUX; "$AGENT_TMUX" open "$HOME/src/other" 2>/dev/null); rc=$?
check test_open_outside_tmux [ "$rc" = 1 ]

finish
