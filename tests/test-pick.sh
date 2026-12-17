#!/usr/bin/env bash
# shellcheck disable=SC2329  # helpers are called through check
# agent-tmux pick: fzf over list; Enter opens in agent's default mode,
# Ctrl+T in the other one. And tmux.conf.agent's bindings.
# shellcheck source=tests/lib.sh disable=SC1091
. "$(dirname "$0")/lib.sh"
ROOT=$(dirname "$AGENT_TMUX")

export HOME=$TMPROOT/home XDG_CONFIG_HOME=$TMPROOT/home/.config
unset TMUX TMUX_PANE
mkdir -p "$XDG_CONFIG_HOME/agent-tmux" "$HOME/src/a/.git" "$TMPROOT/bin"
echo "project_dirs=(\"$HOME/src\")" > "$XDG_CONFIG_HOME/agent-tmux/config"
a=$(realpath "$HOME/src/a")

# fzf stub: keep its input, print FZF_STUB_OUT, exit FZF_STUB_RC
cat > "$TMPROOT/bin/fzf" <<S
#!/usr/bin/env bash
cat > "$TMPROOT/fzf.in"
printf '%s' "\$FZF_STUB_OUT"
exit "\${FZF_STUB_RC:-0}"
S
cat > "$TMPROOT/open-stub" <<S
#!/usr/bin/env bash
printf '%s\n' "\$@" > "$TMPROOT/open.args"
S
chmod +x "$TMPROOT/bin/fzf" "$TMPROOT/open-stub"
export PATH="$TMPROOT/bin:$PATH" AGENT_TMUX_OPEN_CMD=$TMPROOT/open-stub
line=$(printf ' \t~/src/a\t%s' "$a")
opened() { cat "$TMPROOT/open.args" 2>/dev/null; }

rm -f "$TMPROOT/open.args"
FZF_STUB_OUT=$(printf '\n%s\n' "$line") "$AGENT_TMUX" pick
check test_fzf_gets_list grep -qxF "$line" "$TMPROOT/fzf.in"
check test_enter_opens_default [ "$(opened)" = "$a" ]

rm -f "$TMPROOT/open.args"
FZF_STUB_OUT=$(printf 'ctrl-t\n%s\n' "$line") "$AGENT_TMUX" pick
check test_ctrl_t_flips_default_tmux [ "$(opened)" = "$(printf '%s\n' --no-tmux "$a")" ]

mkdir -p "$HOME/.config/agent-sandbox"
echo 'use_tmux=false' > "$HOME/.config/agent-sandbox/config"
rm -f "$TMPROOT/open.args"
FZF_STUB_OUT=$(printf 'ctrl-t\n%s\n' "$line") "$AGENT_TMUX" pick
check test_ctrl_t_flips_use_tmux_false [ "$(opened)" = "$(printf '%s\n' --tmux "$a")" ]

rm -f "$TMPROOT/open.args"
FZF_STUB_OUT='' FZF_STUB_RC=130 "$AGENT_TMUX" pick; rc=$?
check test_cancel_rc [ "$rc" = 0 ]
check test_cancel_no_open [ ! -e "$TMPROOT/open.args" ]

echo "project_dirs=(\"$HOME/none\")" > "$XDG_CONFIG_HOME/agent-tmux/config"
out=$("$AGENT_TMUX" pick < /dev/null 2>&1); rc=$?
check test_empty_list_message grep -qF "no git repos under: $HOME/none" <<< "$out"
check test_empty_list_names_config grep -qF "$XDG_CONFIG_HOME/agent-tmux/config" <<< "$out"
check test_empty_list_rc [ "$rc" = 0 ]

# No fzf: say so (the popup would otherwise just flash)
echo "project_dirs=(\"$HOME/src\")" > "$XDG_CONFIG_HOME/agent-tmux/config"
mkdir -p "$TMPROOT/nofzf"
for c in bash tmux realpath find xargs sort cut grep sed mkdir cat dirname; do
  ln -sf "$(command -v "$c")" "$TMPROOT/nofzf/$c"
done
out=$(PATH=$TMPROOT/nofzf "$AGENT_TMUX" pick < /dev/null 2>&1); rc=$?
check test_missing_fzf_message grep -q 'needs fzf' <<< "$out"
check test_missing_fzf_rc [ "$rc" = 1 ]

# tmux.conf.agent on top of the user's tmux.conf
mkdir -p "$HOME/.config/tmux"
cp "$ROOT/dot_config/tmux/tmux.conf" "$HOME/.config/tmux/tmux.conf"
srv=$(tmux_srv)
tmux -L "$srv" -f "$ROOT/tmux.conf.agent" new -d -s agent
keys() { tmux -L "$srv" list-keys -T prefix "$1"; }
check test_conf_picker_key grep -q 'agent-tmux pick' <<< "$(keys t)"
check test_conf_copy_key grep -q 'C-F10' <<< "$(keys '[')"
check test_conf_shell_key grep -q 'C-F11' <<< "$(keys a)"
check test_conf_user_config_loaded [ "$(tmux -L "$srv" show -gv base-index)" = 1 ]

# Pressing prefix t in a real client: when agent-tmux can't be found, the
# popup must stay open with the error instead of flashing shut
srv2=$(tmux_srv) term=$(tmux_srv)
PATH=/usr/bin:/bin tmux -L "$srv2" -f "$ROOT/tmux.conf.agent" new -d -s agent -x 120 -y 30
tmux -L "$term" -f /dev/null new -d -s term -x 120 -y 30 -- \
  env -u TMUX TERM=xterm-256color tmux -L "$srv2" attach -t agent
attached() { [ -n "$(tmux -L "$srv2" lsc -F x)" ]; }
wait_for 3 attached
tmux -L "$term" send -t term C-b t
popup_error() { tmux -L "$term" capturep -p -t term | grep -q 'agent-tmux.*not found'; }
# still there a second later (with -E alone it flashes and closes)
sleep 1
check test_picker_missing_command_visible popup_error

finish
