#!/usr/bin/env bash
# Headless Rex integration harness.
#
# Creates a scratch session on the running Rex server, checks what the API
# answers, and destroys it again. The user's own sessions are never touched:
# everything happens inside a session named vim-rex-test-<pid>.
#
#   test/integration/run.sh          run the suite
#   test/integration/run.sh --help   show this text
#
# Skips with exit 0 when there is no rex CLI or no server to talk to, so CI can
# run it on a machine without Rex.
set -uo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$root" || exit 2

for arg in "$@"; do
  case "$arg" in
    -h | --help)
      sed -n '2,14p' "${BASH_SOURCE[0]}"
      exit 0
      ;;
    *)
      echo "integration: unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

# A required dependency is not optional: fail instead of skipping when asked.
# shellcheck source=../lib/skip.sh
source "$root/test/lib/skip.sh"
require_rex integration

status=0
failures=0
passed() { printf 'integration: ok   %s\n' "$*"; }
failed() { failures=$((failures + 1)); status=1; printf 'integration: FAIL %s\n' "$*"; }

command -v rex >/dev/null 2>&1 || {
  echo "integration: skip (rex CLI not installed)"
  exit 0
}
command -v python3 >/dev/null 2>&1 || {
  echo "integration: skip (python3 not installed, needed to read rex JSON)"
  exit 0
}
rex api call session.list >/dev/null 2>&1 || {
  echo "integration: skip (no Rex server reachable at ${REX_SERVER:-the default socket})"
  exit 0
}

json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)" 2>/dev/null; }

label="vim-rex-test-$$"
session=""
err=$(mktemp)
trap 'rm -f "$err"; [[ -n $session ]] && rex kill "$session" >/dev/null 2>&1' EXIT

# 1. Create a scratch session -------------------------------------------------
created=$(rex new "$label" --json 2>"$err")
if [[ -z $created ]]; then
  failed "rex new $label: $(head -1 "$err")"
  echo "integration: giving up, no scratch session"
  exit "$status"
fi
session=$(printf '%s' "$created" | json 'd["session_id"]')
if [[ $session == session:* ]]; then
  passed "created scratch session $session ($label)"
else
  failed "rex new returned no session id"
  echo "integration: giving up, no scratch session"
  exit "$status"
fi

# 2. It is listed, with the label we asked for --------------------------------
list=$(rex api call session.list 2>"$err")
if printf '%s' "$list" | grep -qF "$session"; then
  passed "session.list contains the scratch session"
else
  failed "session.list does not contain $session"
fi
if printf '%s' "$list" | grep -qF "$label"; then
  passed "session.list reports the label $label"
else
  failed "session.list does not report the label"
fi

# 3. session.view names the session, a window and a block ---------------------
view=$(rex api call -s "$session" session.view 2>"$err")
if [[ -z $view ]]; then
  failed "session.view: $(head -1 "$err")"
else
  view_session=$(printf '%s' "$view" | json 'd["session_id"]')
  [[ $view_session == "$session" ]] &&
    passed "session.view names the session" ||
    failed "session.view returned $view_session"

  window=$(printf '%s' "$view" | json 'd.get("active_window_id","")')
  [[ $window == window:* ]] &&
    passed "session.view has an active window" ||
    failed "session.view has no active window"

  blocks=$(printf '%s' "$view" | json 'sum(len(l.get("blocks",[])) for w in d.get("windows",[]) for l in w.get("layers",[]))')
  [[ ${blocks:-0} -ge 1 ]] &&
    passed "session.view has $blocks block(s)" ||
    failed "session.view has no blocks"
fi

# 4. Destroy it, and make sure it is gone -------------------------------------
rex kill "$session" 2>"$err"
killed=$?
if [[ $killed -eq 0 ]]; then
  passed "rex kill $session"
  session=""
else
  failed "rex kill $session: $(head -1 "$err")"
fi
if rex api call session.list 2>/dev/null | grep -qF "$label"; then
  failed "the scratch session survived rex kill"
else
  passed "the scratch session is gone"
fi

echo
if ((status == 0)); then
  echo "integration: all checks passed"
else
  echo "integration: $failures check(s) failed"
fi
exit "$status"
