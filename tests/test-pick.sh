#!/usr/bin/env bash
# shellcheck disable=SC2329,SC2088  # helpers run via check; literal ~ is typed input
# agent-tmux pick: fzf over list. Mode and agent start from agent's config;
# Ctrl+T toggles the mode, Ctrl+O cycles the agent. And tmux.conf.agent.
# shellcheck source=tests/lib.sh disable=SC1091
. "$(dirname "$0")/lib.sh"
ROOT=$(dirname "$AGENT_TMUX")

export HOME=$TMPROOT/home XDG_CONFIG_HOME=$TMPROOT/home/.config
unset TMUX TMUX_PANE
mkdir -p "$XDG_CONFIG_HOME/agent-tmux" "$HOME/src/a/.git" "$TMPROOT/bin"
echo "project_dirs=(\"$HOME/src\")" > "$XDG_CONFIG_HOME/agent-tmux/config"
a=$(realpath "$HOME/src/a")

# fzf stub: --version prints $FZF_STUB_VERSION (default 0.60.0). Call N
# records its arguments (args.N) and input (in.N); then, for each key in
# keys.N, runs that key's --bind=KEY:transform-header:CMD and appends the
# new header to headers.N (as fzf would, without restarting); then prints
# out.N and exits with rc.N (default 0)
cat > "$TMPROOT/bin/fzf" <<S
#!/usr/bin/env bash
if [[ "\$1" == --version ]]; then echo "\${FZF_STUB_VERSION:-0.60.0} (stub)"; exit 0; fi
d=$TMPROOT/fzf; n=\$(( \$(cat "\$d/count" 2>/dev/null || echo 0) + 1 )); echo "\$n" > "\$d/count"
printf '%s\n' "\$@" > "\$d/args.\$n"; cat > "\$d/in.\$n"
if [[ -r "\$d/keys.\$n" ]]; then
  while read -r k; do
    for a in "\$@"; do
      if [[ "\$a" == "--bind=\$k:transform-header:"* ]]; then
        sh -c "\${a#"--bind=\$k:transform-header:"}" >> "\$d/headers.\$n"
        printf '\n---\n' >> "\$d/headers.\$n"
      fi
    done
  done < "\$d/keys.\$n"
fi
cat "\$d/out.\$n" 2>/dev/null
exit "\$(cat "\$d/rc.\$n" 2>/dev/null || echo 0)"
S
cat > "$TMPROOT/open-stub" <<S
#!/usr/bin/env bash
printf '%s\n' "\$@" > "$TMPROOT/open.args"
S
chmod +x "$TMPROOT/bin/fzf" "$TMPROOT/open-stub"
export PATH="$TMPROOT/bin:$PATH" AGENT_TMUX_OPEN_CMD=$TMPROOT/open-stub
export TMPDIR=$TMPROOT/tmpdir; mkdir -p "$TMPDIR"   # the picker's state file
line=$(printf ' \t~/src/a\t%s' "$a")
opened() { cat "$TMPROOT/open.args" 2>/dev/null; }
# fzf_says OUT...: the outputs of successive fzf calls (query, key, selection)
fzf_says() {
  local n=0 o
  rm -rf "$TMPROOT/fzf" "$TMPROOT/open.args"; mkdir -p "$TMPROOT/fzf"
  for o in "$@"; do n=$((n + 1)); printf '%s\n' "$o" > "$TMPROOT/fzf/out.$n"; done
}
calls() { cat "$TMPROOT/fzf/count"; }
# presses N KEY...: keys pressed during fzf call N (bound in place)
presses() { local n=$1; shift; printf '%s\n' "$@" > "$TMPROOT/fzf/keys.$n"; }
# hdr N I: the header after the I-th in-place key press of call N
hdr() { awk -v i="$2" '/^---$/{c++; next} c==i-1' "$TMPROOT/fzf/headers.$1"; }
header() { grep -A2 -x -- '--header' "$TMPROOT/fzf/args.$1" | tail -2; }  # two lines
query_arg() { grep -x -- '--query=.*' "$TMPROOT/fzf/args.$1"; }
asb=$HOME/.config/agent-sandbox; mkdir -p "$asb"

# Defaults from agent's config: tmux and claude when unset
rm -f "$asb/config"
fzf_says "$(printf '\n\n%s' "$line")"
"$AGENT_TMUX" pick
check test_fzf_gets_list grep -qxF "$line" "$TMPROOT/fzf/in.1"
check test_header_defaults grep -qF 'mode: tmux · agent: claude · git init: on · reset: off' <<< "$(header 1)"
check test_header_keys grep -qF 'enter open · alt-enter open typed path · ctrl-t mode · ctrl-o agent · alt-g git init · alt-r reset · esc cancel' <<< "$(header 1)"
# fzf ranks matches (with no query it keeps list order: open projects first)
check test_fzf_ranks_matches bash -c '! grep -qx -- --no-sort "$1"' _ "$TMPROOT/fzf/args.1"
# equal scores: list order wins, so recent projects come first
check test_tiebreak_index grep -qx -- '--tiebreak=index' "$TMPROOT/fzf/args.1"
check test_binds_ctrl_j_k grep -qx -- '--bind=ctrl-j:down,ctrl-k:up' "$TMPROOT/fzf/args.1"
check test_enter_passes_mode_and_agent [ "$(opened)" = "$(printf '%s\n' --tmux --claude "$a")" ]

printf 'use_tmux=false\ndefault_agent=pi\n' > "$asb/config"
fzf_says "$(printf '\n\n%s' "$line")"
"$AGENT_TMUX" pick
check test_header_from_config grep -qF 'mode: no-tmux · agent: pi' <<< "$(header 1)"
check test_enter_uses_config [ "$(opened)" = "$(printf '%s\n' --no-tmux --pi "$a")" ]

# Toggles change the header in place (fzf isn't restarted, so the cursor
# and query stay); the choice is read back when a project is opened
check test_inplace_expect grep -qx -- '--expect=alt-enter' "$TMPROOT/fzf/args.1"
for k in ctrl-t ctrl-o alt-g alt-r; do
  check "test_inplace_binds_$k" grep -q -- "^--bind=$k:transform-header:" "$TMPROOT/fzf/args.1"
done

# Ctrl+T toggles the mode for this picker session
printf 'use_tmux=false\ndefault_agent=pi\n' > "$asb/config"
fzf_says "$(printf 'qq\n\n%s' "$line")"; presses 1 ctrl-t ctrl-t ctrl-t
"$AGENT_TMUX" pick
check test_ctrl_t_no_restart [ "$(calls)" = 1 ]
check test_ctrl_t_header_tmux grep -qF 'mode: tmux · agent: pi' <<< "$(hdr 1 1)"
check test_ctrl_t_header_back grep -qF 'mode: no-tmux · agent: pi' <<< "$(hdr 1 2)"
check test_ctrl_t_header_keys grep -qF 'ctrl-t mode · ctrl-o agent' <<< "$(hdr 1 1)"
check test_toggle_header_no_blank_line bash -c '! grep -qx "" "$1"' _ "$TMPROOT/fzf/headers.1"
check test_state_file_removed [ -z "$(ls -A "$TMPDIR")" ]
check test_ctrl_t_opens_toggled [ "$(opened)" = "$(printf '%s\n' --tmux --pi "$a")" ]

# Ctrl+O cycles claude -> opencode -> pi -> claude
rm -f "$asb/config"
fzf_says "$(printf '\n\n%s' "$line")"; presses 1 ctrl-o ctrl-o ctrl-o
"$AGENT_TMUX" pick
check test_ctrl_o_opencode grep -qF 'agent: opencode' <<< "$(hdr 1 1)"
check test_ctrl_o_pi grep -qF 'agent: pi' <<< "$(hdr 1 2)"
check test_ctrl_o_wraps grep -qF 'agent: claude' <<< "$(hdr 1 3)"
check test_ctrl_o_opens_chosen [ "$(opened)" = "$(printf '%s\n' --tmux --claude "$a")" ]

# A default_agent outside the cycle (bash) starts the picker at claude
echo 'default_agent=bash' > "$asb/config"
fzf_says "$(printf '\n\n%s' "$line")"
"$AGENT_TMUX" pick
check test_agent_outside_cycle grep -qF 'agent: claude' <<< "$(header 1)"

# Alt+R: reset (agent --reset) for this picker only; always starts off
rm -f "$asb/config"
fzf_says "$(printf '\n\n%s' "$line")"; presses 1 alt-r
"$AGENT_TMUX" pick
check test_alt_r_header_on grep -qF 'reset: on' <<< "$(hdr 1 1)"
check test_alt_r_opens_with_reset [ "$(opened)" = "$(printf '%s\n' --tmux --claude --reset "$a")" ]
fzf_says "$(printf '\n\n%s' "$line")"; presses 1 alt-r alt-r
"$AGENT_TMUX" pick
check test_alt_r_header_off grep -qF 'reset: off' <<< "$(hdr 1 2)"
check test_alt_r_twice_no_reset [ "$(opened)" = "$(printf '%s\n' --tmux --claude "$a")" ]
fzf_says "$(printf '\n\n%s' "$line")"
"$AGENT_TMUX" pick
check test_reset_off_by_default [ "$(opened)" = "$(printf '%s\n' --tmux --claude "$a")" ]

# fzf older than 0.45 (no transform-header): toggles restart fzf with the
# same query, as in 1.0
export FZF_STUB_VERSION=0.44.1
fzf_says "$(printf 'qq\nctrl-t\n')" "$(printf 'qq\nalt-r\n')" "$(printf 'qq\nctrl-o\n')" "$(printf 'qq\n\n%s' "$line")"
"$AGENT_TMUX" pick
check test_old_fzf_expect grep -qx -- '--expect=ctrl-t,ctrl-o,alt-g,alt-r,alt-enter' "$TMPROOT/fzf/args.1"
check test_old_fzf_no_transform bash -c '! grep -q transform-header "$1"' _ "$TMPROOT/fzf/args.1"
check test_old_fzf_restarts [ "$(calls)" = 4 ]
check test_old_fzf_keeps_query [ "$(query_arg 2)" = '--query=qq' ]
check test_old_fzf_header grep -qF 'mode: no-tmux · agent: claude · git init: on · reset: on' <<< "$(header 3)"
check test_old_fzf_opens [ "$(opened)" = "$(printf '%s\n' --no-tmux --opencode --reset "$a")" ]
fzf_says "$(printf 'new/oldfzf\nalt-g\n')" "$(printf 'new/oldfzf\nalt-enter\n')"
"$AGENT_TMUX" pick
check test_old_fzf_alt_g [ "$(calls)" = 2 ]
check test_old_fzf_alt_g_off [ ! -e "$HOME/new/oldfzf/.git" ]
unset FZF_STUB_VERSION

# Alt+Enter: open the typed path, whatever is highlighted
rm -f "$asb/config"
mkdir -p "$HOME/elsewhere/proj"
fzf_says "$(printf '~/elsewhere/proj\nalt-enter\n%s' "$line")"
"$AGENT_TMUX" pick
check test_alt_enter_tilde [ "$(opened)" = "$(printf '%s\n' --tmux --claude "$HOME/elsewhere/proj")" ]

fzf_says "$(printf '%s\nalt-enter\n' "$HOME/elsewhere/proj")"
"$AGENT_TMUX" pick
check test_alt_enter_absolute [ "$(opened)" = "$(printf '%s\n' --tmux --claude "$HOME/elsewhere/proj")" ]

fzf_says "$(printf ' new/dir \nalt-enter\n')"
"$AGENT_TMUX" pick
check test_alt_enter_creates_missing [ -d "$HOME/new/dir" ]
check test_alt_enter_relative_to_home [ "$(opened)" = "$(printf '%s\n' --tmux --claude "$HOME/new/dir")" ]
check test_alt_enter_git_init_default [ -d "$HOME/new/dir/.git" ]
# an existing directory is never git init'ed
check test_alt_enter_existing_no_git_init [ ! -e "$HOME/elsewhere/proj/.git" ]

# git_init=false in agent-tmux's config: off by default; Alt+G toggles it
cfg=$XDG_CONFIG_HOME/agent-tmux/config
cp "$cfg" "$cfg.bak"; echo 'git_init=false' >> "$cfg"
fzf_says "$(printf 'new/plain\nalt-enter\n')"
"$AGENT_TMUX" pick
check test_git_init_off_header grep -qF 'git init: off' <<< "$(header 1)"
check test_git_init_off_creates [ -d "$HOME/new/plain" ]
check test_git_init_off_no_repo [ ! -e "$HOME/new/plain/.git" ]
fzf_says "$(printf 'new/toggled\nalt-enter\n')"; presses 1 alt-g
"$AGENT_TMUX" pick
check test_alt_g_no_restart [ "$(calls)" = 1 ]
check test_alt_g_header_on grep -qF 'git init: on' <<< "$(hdr 1 1)"
check test_alt_g_inits [ -d "$HOME/new/toggled/.git" ]
mv "$cfg.bak" "$cfg"

fzf_says "$(printf '\nalt-enter\n%s' "$line")" "$(printf '\n\n%s' "$line")"
"$AGENT_TMUX" pick
check test_alt_enter_empty_query_reshows [ "$(calls)" = 2 ]

# Enter with no match: an existing directory opens; anything else doesn't,
# and nothing is created
fzf_says "$(printf '~/elsewhere/proj\n\n')"; echo 1 > "$TMPROOT/fzf/rc.1"
"$AGENT_TMUX" pick
check test_enter_no_match_existing_dir [ "$(opened)" = "$(printf '%s\n' --tmux --claude "$HOME/elsewhere/proj")" ]

fzf_says "$(printf 'typo\n\n')"; echo 1 > "$TMPROOT/fzf/rc.1"
"$AGENT_TMUX" pick
check test_enter_no_match_missing_not_opened [ ! -e "$TMPROOT/open.args" ]
check test_enter_no_match_missing_not_created [ ! -e "$HOME/typo" ]

# Esc: nothing opened
fzf_says ''; echo 130 > "$TMPROOT/fzf/rc.1"
"$AGENT_TMUX" pick; rc=$?
check test_cancel_rc [ "$rc" = 0 ]
check test_cancel_no_open [ ! -e "$TMPROOT/open.args" ]

# No match + Enter: fzf prints the query and exits 1; nothing opened
fzf_says "$(printf 'zz\n\n')"; echo 1 > "$TMPROOT/fzf/rc.1"
"$AGENT_TMUX" pick; rc=$?
check test_no_match_rc [ "$rc" = 0 ]
check test_no_match_no_open [ ! -e "$TMPROOT/open.args" ]

echo "project_dirs=(\"$HOME/none\")" > "$XDG_CONFIG_HOME/agent-tmux/config"
out=$("$AGENT_TMUX" pick < /dev/null 2>&1); rc=$?
check test_empty_list_message grep -qF "no git repos under: $HOME/none" <<< "$out"
check test_empty_list_names_config grep -qF "$XDG_CONFIG_HOME/agent-tmux/config" <<< "$out"
check test_empty_list_rc [ "$rc" = 0 ]

# --version
out=$("$AGENT_TMUX" --version); rc=$?
check test_version_rc [ "$rc" = 0 ]
check test_version_output [ "$out" = 'agent-tmux 1.1.0' ]
check test_version_with_noagent [ "$("$AGENT_TMUX" --noagent --version 2>&1)" = 'agent-tmux 1.1.0' ]
check test_usage_mentions_version grep -q -- '--version' <<< "$("$AGENT_TMUX" 2>&1)"

# No fzf: say so (the popup would otherwise just flash)
echo "project_dirs=(\"$HOME/src\")" > "$XDG_CONFIG_HOME/agent-tmux/config"
mkdir -p "$TMPROOT/nofzf"
for c in bash tmux realpath find xargs sort cut grep sed mkdir cat dirname; do
  ln -sf "$(command -v "$c")" "$TMPROOT/nofzf/$c"
done
out=$(PATH=$TMPROOT/nofzf "$AGENT_TMUX" pick < /dev/null 2>&1); rc=$?
check test_missing_fzf_message grep -q 'needs fzf' <<< "$out"
check test_missing_fzf_rc [ "$rc" = 1 ]

# --noagent: no mode or agent; Enter opens a shell window
printf 'use_tmux=false\ndefault_agent=pi\n' > "$asb/config"
fzf_says "$(printf '\n\n%s' "$line")"
"$AGENT_TMUX" --noagent pick
check test_noagent_header [ "$(header 1)" = "$(printf '%s\n' 'git init: on' 'enter open · alt-enter open typed path · alt-g git init · esc cancel')" ]
check test_noagent_expect grep -qx -- '--expect=alt-enter' "$TMPROOT/fzf/args.1"
check test_noagent_binds_alt_g grep -q -- '^--bind=alt-g:transform-header:' "$TMPROOT/fzf/args.1"
check test_noagent_no_reset bash -c '! grep -q "reset\|ctrl-t\|ctrl-o" "$1"' _ "$TMPROOT/fzf/args.1"
check test_noagent_opens_shell [ "$(opened)" = "$(printf '%s\n' --noagent "$a")" ]
fzf_says "$(printf 'qq\nctrl-t\n')"; presses 1 ctrl-t
"$AGENT_TMUX" --noagent pick
check test_noagent_ignores_ctrl_t [ "$(calls)" = 1 ]
check test_noagent_ctrl_t_unbound [ ! -s "$TMPROOT/fzf/headers.1" ]
fzf_says "$(printf 'new/shell\nalt-enter\n')"
"$AGENT_TMUX" --noagent pick
check test_noagent_alt_enter [ "$(opened)" = "$(printf '%s\n' --noagent "$HOME/new/shell")" ]
check test_noagent_git_init [ -d "$HOME/new/shell/.git" ]
fzf_says "$(printf 'new/shell2\nalt-enter\n')"; presses 1 alt-g
"$AGENT_TMUX" --noagent pick
check test_noagent_alt_g_off [ "$(hdr 1 1)" = "$(printf '%s\n' 'git init: off' 'enter open · alt-enter open typed path · alt-g git init · esc cancel')" ]
check test_noagent_alt_g_no_repo [ ! -e "$HOME/new/shell2/.git" ]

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
# Ctrl/Shift+Return reach no-tmux agents (panes that never ask for them)
check test_conf_extended_keys_always [ "$(tmux -L "$srv" show -sv extended-keys)" = always ]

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
