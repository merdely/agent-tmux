# shellcheck shell=bash
# Test helpers: plain bash, no framework. Source from a test script.
set -u
TESTS_FAILED=0
TMPROOT=$(mktemp -d)
_srvs=()
# shellcheck disable=SC2034  # used by the test scripts
AGENT_TMUX=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/agent-tmux

# A fresh tmux -L socket name, killed at exit
tmux_srv() {
  local n="t$$-$RANDOM"
  _srvs+=("$n")
  printf '%s\n' "$n"
}

# wait_for TIMEOUT CMD...: poll CMD every 0.1s
wait_for() {
  local t=$(( $1 * 10 )); shift
  while (( t-- > 0 )); do "$@" && return 0; sleep 0.1; done
  return 1
}

pass() { printf 'ok   %s\n' "$1"; }
fail() { printf 'FAIL %s: %s\n' "$1" "${2-}"; TESTS_FAILED=1; }
# check NAME CMD...: pass if CMD succeeds
check() { local n=$1; shift; if "$@"; then pass "$n"; else fail "$n"; fi; }

_cleanup() {
  local s
  for s in "${_srvs[@]}"; do tmux -L "$s" kill-server 2>/dev/null; done
  rm -rf -- "$TMPROOT"
}
trap _cleanup EXIT

finish() { exit "$TESTS_FAILED"; }
