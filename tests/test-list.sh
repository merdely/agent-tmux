#!/usr/bin/env bash
# shellcheck disable=SC2329  # helpers are called through check
# agent-tmux list: git repos under project_dirs, open ones marked and first.
# shellcheck source=tests/lib.sh disable=SC1091
. "$(dirname "$0")/lib.sh"

export HOME=$TMPROOT/home XDG_CONFIG_HOME=$TMPROOT/home/.config
unset TMUX TMUX_PANE
s=$HOME/src
mkdir -p "$s/a/.git" "$s/b c/.git" "$s/grp/d/.git" "$s/a/vendor/x/.git" \
  "$s/w" "$s/too/deep/1/2/3/e/.git"
echo "gitdir: elsewhere" > "$s/w/.git"
ln -s src "$HOME/link"

# No config yet: list writes the default one
"$AGENT_TMUX" list > /dev/null 2>&1
check test_default_config_written grep -q '^#* *project_dirs=' "$XDG_CONFIG_HOME/agent-tmux/config"

cat > "$XDG_CONFIG_HOME/agent-tmux/config" <<C
project_dirs=("\$HOME/src" "\$HOME/src/grp" "\$HOME/link" "\$HOME/missing")
project_max_depth=4
C
out=$("$AGENT_TMUX" list); rc=$?
paths=$(cut -f3 <<< "$out" | sort)
want=$(printf '%s\n' "$s/a" "$s/b c" "$s/grp/d" "$s/w" | sort)
check test_list_rc [ "$rc" = 0 ]
check test_finds_repos [ "$paths" = "$want" ]
check test_nested_pruned bash -c "! grep -q vendor <<< \"\$1\"" _ "$out"
check test_depth_limit bash -c "! grep -q deep <<< \"\$1\"" _ "$out"
check test_dedupe [ "$(wc -l <<< "$out")" = 4 ]
check test_display grep -qxF "$(printf ' \t~/src/a\t%s' "$s/a")" <<< "$out"

srv=$(tmux_srv)
tmux -L "$srv" -f /dev/null new -d -s x
tmux -L "$srv" neww -d -t x
tmux -L "$srv" set -w -t x:1 @agent_project "$s/w"
sock=$(tmux -L "$srv" display -p '#{socket_path}')
out=$(TMUX="$sock,1,0" "$AGENT_TMUX" list)
check test_open_marked_first [ "$(head -1 <<< "$out")" = "$(printf '●\t~/src/w\t%s' "$s/w")" ]
# shellcheck disable=SC2088  # a literal ~ is what list prints
check test_rest_sorted [ "$(sed 1d <<< "$out" | cut -f2 | tr '\n' '|')" = '~/src/a|~/src/b c|~/src/grp/d|' ]

# --noagent marks the projects open in shell windows instead
tmux -L "$srv" neww -d -t x
tmux -L "$srv" set -w -t x:2 @shell_project "$s/a"
out=$(TMUX="$sock,1,0" "$AGENT_TMUX" --noagent list)
check test_noagent_marks_shell_windows [ "$(head -1 <<< "$out")" = "$(printf '●\t~/src/a\t%s' "$s/a")" ]
check test_noagent_one_marked [ "$(grep -c '^●' <<< "$out")" = 1 ]

# Recently used (state file, newest first) come after open ones; a listed
# path that isn't a project here (or no longer exists) isn't added
st=$HOME/.local/state/agent-tmux
mkdir -p "$st"
printf '%s\n' "$s/grp/d" "$HOME/elsewhere" "$s/b c" > "$st/recent"
out=$(TMUX="$sock,1,0" "$AGENT_TMUX" list)
# shellcheck disable=SC2088
check test_recent_after_open [ "$(cut -f2 <<< "$out" | tr '\n' '|')" = '~/src/w|~/src/grp/d|~/src/b c|~/src/a|' ]
check test_recent_unmarked [ "$(grep -c '^●' <<< "$out")" = 1 ]
# open ones are ordered by recency too
printf '%s\n' "$s/a" > "$st/recent"
out=$(TMUX="$sock,1,0" "$AGENT_TMUX" --noagent list)
# shellcheck disable=SC2088
check test_open_by_recency [ "$(cut -f2 <<< "$out" | head -1)" = '~/src/a' ]
XDG_STATE_HOME=$TMPROOT/xs; mkdir -p "$XDG_STATE_HOME/agent-tmux"
printf '%s\n' "$s/b c" > "$XDG_STATE_HOME/agent-tmux/recent"
out=$(XDG_STATE_HOME=$XDG_STATE_HOME "$AGENT_TMUX" list)
# shellcheck disable=SC2088
check test_recent_xdg_state_home [ "$(cut -f2 <<< "$out" | head -1)" = '~/src/b c' ]
rm -rf "$st"

finish
