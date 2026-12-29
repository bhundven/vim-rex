#!/usr/bin/env bash
# Self-test for test/lib/screen.sh. The other harnesses trust these helpers to
# fail when a pane is parked on a prompt or drawing an error, so prove they do
# rather than trusting them: a screen reader that silently returns nothing made
# agent.sh's "Press ENTER" check pass for weeks.
#
#   test/integration/screenlib.sh          run the suite
#   test/integration/screenlib.sh --help   show this text
#
# Skips with exit 0 when there is no rex CLI or no server.
set -uo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$root" || exit 2

for arg in "$@"; do
  case "$arg" in
    -h | --help)
      sed -n '2,10p' "${BASH_SOURCE[0]}"
      exit 0
      ;;
    *)
      echo "screenlib: unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

# A required dependency is not optional: fail instead of skipping when asked.
# shellcheck source=../lib/skip.sh
source "$root/test/lib/skip.sh"
require_rex screenlib

status=0
failures=0
passed() { printf 'screenlib: ok   %s\n' "$*"; }
failed() { failures=$((failures + 1)); status=1; printf 'screenlib: FAIL %s\n' "$*"; }

command -v rex >/dev/null 2>&1 || { echo "screenlib: skip (rex CLI not installed)"; exit 0; }
command -v python3 >/dev/null 2>&1 || { echo "screenlib: skip (python3 not installed)"; exit 0; }
rex api call session.list >/dev/null 2>&1 || {
  echo "screenlib: skip (no Rex server reachable at ${REX_SERVER:-the default socket})"
  exit 0
}

# shellcheck source=../lib/screen.sh
source "$root/test/lib/screen.sh"

json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)" 2>/dev/null; }

label="vim-rex-screen-$$"
session=""
block=""
err=$(mktemp)
cleanup() {
  rm -f "$err"
  [[ -n $session ]] && rex kill "$session" >/dev/null 2>&1
}
trap cleanup EXIT

created=$(rex new "$label" --json 2>"$err")
if [[ -z $created ]]; then
  failed "rex new $label: $(head -1 "$err")"
  exit "$status"
fi
session=$(printf '%s' "$created" | json 'd["session_id"]')
block=$(printf '%s' "$created" | json 'd["initial_windows"][0]["block_ids"][0]')
passed "created $session with $block"

say() {
  rex send -s "$session" -b "$block" "$1" >/dev/null 2>"$err"
  rex send-key -s "$session" -b "$block" enter >/dev/null 2>>"$err"
}

# 1. A plain shell is a clean screen --------------------------------------
say 'printf "marker-one\n"'
if screen_wait "$session" "$block" 'marker-one' 10; then
  passed "screen_wait saw text that was printed"
else
  failed "screen_wait never saw marker-one"
  screen_tail "$session" "$block" 6 | sed 's/^/  | /' >&2
fi

if screen_contains "$session" "$block" 'marker-one'; then
  passed "screen_contains matched"
else
  failed "screen_contains missed text that is on screen"
fi
if screen_lacks "$session" "$block" 'marker-absent-xyz'; then
  passed "screen_lacks is true for text that was never printed"
else
  failed "screen_lacks matched text that does not exist"
fi
if screen_wait "$session" "$block" 'marker-absent-xyz' 2; then
  failed "screen_wait returned for text that was never printed"
else
  passed "screen_wait gives up when the text never appears"
fi

if [[ -z $(screen_error "$session" "$block") && -z $(screen_prompt "$session" "$block") ]]; then
  passed "a fresh shell pane has no error and no prompt"
else
  failed "a fresh shell pane looked dirty: $(screen_error "$session" "$block") $(screen_prompt "$session" "$block")"
fi

# 2. Dirty it the way Vim does, and the checks must notice ----------------
# The error stays in scrollback from here on, so every clean-screen assertion
# is above this point on purpose.
say 'printf "E325: ATTENTION stale swap\nPress ENTER or type command to continue\n"'
screen_wait "$session" "$block" 'stale swap' 10 >/dev/null || true

if [[ $(screen_error "$session" "$block") == E325: ]]; then
  passed "screen_error found the drawn Vim error"
else
  failed "screen_error found '$(screen_error "$session" "$block")', wanted E325:"
fi
if [[ $(screen_prompt "$session" "$block") == 'Press ENTER' ]]; then
  passed "screen_prompt found the prompt a human has to dismiss"
else
  failed "screen_prompt found '$(screen_prompt "$session" "$block")', wanted Press ENTER"
fi

# check_screen must report a failure through the caller's failed().
reported=$(
  failures=0
  passed() { :; }
  failed() { failures=$((failures + 1)); }
  check_screen "dirty pane" "$session" "$block" >/dev/null 2>&1
  echo "$failures"
)
if [[ $reported == 1 ]]; then
  passed "check_screen fails a pane that shows an error and a prompt"
else
  failed "check_screen reported $reported failures on a dirty pane, wanted 1"
fi

# 3. Colours come from capture, not from terminal.format ------------------
say 'printf "\033[31mred-text\033[0m\n"'
screen_wait "$session" "$block" 'red-text' 10 >/dev/null || true
if [[ $(screen_text "$session" "$block" | tr -cd '\033' | wc -c) == 0 ]]; then
  passed "terminal.format returns no escape sequences"
else
  failed "terminal.format now emits escapes: screen_vt may be unnecessary"
fi
if screen_vt "$session" "$block" | tr -cd '\033' | grep -q .; then
  passed "rex capture --format=vt does carry escape sequences"
else
  failed "rex capture --format=vt returned no escape sequences"
fi

echo
if ((status == 0)); then
  echo "screenlib: all checks passed"
else
  echo "screenlib: $failures check(s) failed"
fi
exit "$status"
