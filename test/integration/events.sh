#!/usr/bin/env bash
# The inbound half: a Vim in one Rex pane shows the program status of another.
#
# A Vim runs in the first block with the plugin loaded; a second block runs a
# script that emits an OSC 7501 record, like an agent would. The Vim's
# rex#statusline() is written to a file and read back here.
#
#   test/integration/events.sh          run the suite
#   test/integration/events.sh --help   show this text
#
# Skips with exit 0 when there is no rex CLI or no server.
set -uo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$root" || exit 2

for arg in "$@"; do
  case "$arg" in
    -h | --help)
      sed -n '2,11p' "${BASH_SOURCE[0]}"
      exit 0
      ;;
    *)
      echo "events: unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

# A required dependency is not optional: fail instead of skipping when asked.
# shellcheck source=../lib/skip.sh
source "$root/test/lib/skip.sh"
require_rex events

status=0
failures=0
passed() { printf 'events: ok   %s\n' "$*"; }
failed() { failures=$((failures + 1)); status=1; printf 'events: FAIL %s\n' "$*"; }

command -v rex >/dev/null 2>&1 || { echo "events: skip (rex CLI not installed)"; exit 0; }
command -v python3 >/dev/null 2>&1 || { echo "events: skip (python3 not installed)"; exit 0; }
command -v vim >/dev/null 2>&1 || { echo "events: skip (vim not installed)"; exit 0; }
rex api call session.list >/dev/null 2>&1 || {
  echo "events: skip (no Rex server reachable at ${REX_SERVER:-the default socket})"
  exit 0
}

# shellcheck source=../lib/screen.sh
source "$root/test/lib/screen.sh"
source "$root/test/lib/vimrun.sh"
source "$root/test/lib/shot.sh"

json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)" 2>/dev/null; }

label="vim-rex-events-$$"
session=""
block=""
err=$(mktemp)
out=$(mktemp)
cleanup() {
  if ((status != 0)) && [[ -n $session && -n $block ]]; then
    # What a human would see, from Rex rather than from Vim: the pane text
    # survives a hit-enter prompt and cannot be cancelled by a config.
    screen_tail_evidence "$session" "$block" events 40 >&2
    shot=$(pane_shot "${VIMRUN_DIR:-/tmp/vim-rex-artifacts}/events.png" "$session" "$block") && echo "  image: $shot" >&2
    vimrun_dump events 20 >&2
  fi
  rm -f "$err" "$out"
  [[ -n $session ]] && rex kill "$session" >/dev/null 2>&1
}
trap cleanup EXIT

vim_cmd() {
  rex send -s "$session" -b "$block" "$1" >/dev/null 2>"$err" ||
    failed "rex send to $block: $(head -1 "$err")"
  rex send-key -s "$session" -b "$block" enter >/dev/null 2>>"$err" ||
    failed "rex send-key to $block: $(head -1 "$err")"
}

# wait_for_statusline <pattern> [timeout]
wait_for_statusline() {
  local pattern=$1 timeout=${2:-10}
  local deadline=$((SECONDS + timeout))
  local last=""
  while ((SECONDS < deadline)); do
    rm -f "$out"
    vim_cmd ":call writefile([rex#statusline()], '$out')"
    sleep 0.7
    if [[ -s $out ]]; then
      last=$(cat "$out")
      if [[ $last =~ $pattern ]]; then
        return 0
      fi
    fi
    sleep 0.2
  done
  echo "events: last statusline was [$last], wanted /$pattern/" >&2
  return 1
}

# 1. Scratch session with Vim in its only block ------------------------------
created=$(rex new "$label" --json 2>"$err")
if [[ -z $created ]]; then
  failed "rex new $label: $(head -1 "$err")"
  exit "$status"
fi
session=$(printf '%s' "$created" | json 'd["session_id"]')
block=$(printf '%s' "$created" | json 'd["initial_windows"][0]["block_ids"][0]')
passed "created $session with $block"

# redir is live before the vimrc, so startup errors land in a file that a
# "Press ENTER" prompt cannot block; see test/lib/vimrun.sh.
rex send -s "$session" -b "$block" "vim -u NONE -N $(vimrun_prelude events) --cmd 'set rtp^=$root' --cmd 'runtime plugin/rex.vim' --cmd 'set shortmess+=at' --cmd 'set noswapfile'" >/dev/null 2>"$err"
rex send-key -s "$session" -b "$block" enter >/dev/null 2>>"$err"

foreground=""
for _ in $(seq 1 100); do
  foreground=$(rex api call -s "$session" com.superlogical.terminal.process \
    "{\"block_id\":\"$block\"}" 2>/dev/null | json 'd.get("foreground",{}).get("name","")')
  [[ $foreground == vim || $foreground == vim.* ]] && break
  sleep 0.1
done
if [[ $foreground == vim || $foreground == vim.* ]]; then
  passed "vim started in the pane"
else
  failed "vim did not start (foreground=${foreground:-?}): $(head -1 "$err")"
  exit "$status"
fi

# 2. The event stream is running, and the doctor says so --------------------
vim_cmd ":call writefile(split(execute('RexDoctor'), \"\\n\"), '$out')"
sleep 1
if [[ -s $out ]]; then
  if grep -q '^events: running' "$out"; then
    passed "the event stream is running"
  else
    failed "RexDoctor does not report a running event stream ($(grep -c . "$out") lines)"
  fi
else
  failed "RexDoctor wrote nothing"
fi

# 3. Another pane's program status reaches the statusline -------------------
# A shell reports working, then done, the way an agent would: the record is
# written to its own terminal, which is where the server reads it from.
probe="printf '\\033]7501;state=working:app=pi:msg=c3RhcnRlZA\\033\\\\'; sleep 2; printf '\\033]7501;state=done:app=pi:msg=ZmluaXNoZWQ=\\033\\\\'; sleep 30"
rex split -s "$session" -b "$block" --split=right --ratio 50 -- sh -c "$probe" >/dev/null 2>"$err" ||
  failed "rex split: $(head -1 "$err")"

if wait_for_statusline 'working'; then
  passed "the other pane's working state reached the statusline"
else
  failed "the statusline never showed the working state"
fi

# 4. done replaces working, in place ---------------------------------------
if wait_for_statusline 'done' 12; then
  passed "the done record replaced working in the statusline"
else
  failed "the statusline never showed done"
fi

# 5. Our own pane is not in our own statusline -----------------------------
vim_cmd ':RexStatus working self-report'
if wait_for_statusline 'self-report' 5; then
  failed "our own status leaked into the statusline"
else
  passed "our own status is left to Rex, not the statusline"
fi

check_screen "after the event checks" "$session" "$block"

# The real assertion: what Vim recorded, not what fits on the screen.
if errs=$(vimrun_errors events) && [[ -n $errs ]]; then
  failed "Vim recorded errors: $(printf '%s' "$errs" | head -2 | tr '\n' ' ')"
  vimrun_dump events 20 >&2
else
  passed "Vim recorded no errors in its messages"
fi

echo
if ((status == 0)); then
  echo "events: all checks passed"
else
  echo "events: $failures check(s) failed"
fi
exit "$status"
