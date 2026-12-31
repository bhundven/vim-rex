#!/usr/bin/env bash
# Program status, tested end to end: a Vim in a real Rex pane reports through
# OSC 7501 and the server records it.
#
#   test/integration/status.sh          run the suite
#   test/integration/status.sh --help   show this text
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
      echo "status: unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

# A required dependency is not optional: fail instead of skipping when asked.
# shellcheck source=../lib/skip.sh
source "$root/test/lib/skip.sh"
require_rex status

status=0
failures=0
passed() { printf 'status: ok   %s\n' "$*"; }
failed() { failures=$((failures + 1)); status=1; printf 'status: FAIL %s\n' "$*"; }

command -v rex >/dev/null 2>&1 || { echo "status: skip (rex CLI not installed)"; exit 0; }
command -v python3 >/dev/null 2>&1 || { echo "status: skip (python3 not installed)"; exit 0; }
command -v vim >/dev/null 2>&1 || { echo "status: skip (vim not installed)"; exit 0; }
rex api call session.list >/dev/null 2>&1 || {
  echo "status: skip (no Rex server reachable at ${REX_SERVER:-the default socket})"
  exit 0
}

# shellcheck source=../lib/screen.sh
source "$root/test/lib/screen.sh"
source "$root/test/lib/vimrun.sh"
source "$root/test/lib/shot.sh"

json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)" 2>/dev/null; }

label="vim-rex-status-$$"
session=""
block=""
err=$(mktemp)
cleanup() {
  # On failure, the artifacts are the evidence; the screen is not.
  if ((status != 0)); then
    # What a human would see, from Rex rather than from Vim: the pane text
    # survives a hit-enter prompt and cannot be cancelled by a config.
    screen_tail_evidence "$session" "$block" status 40 >&2
    shot=$(pane_shot "${VIMRUN_DIR:-/tmp/vim-rex-artifacts}/status.png" "$session" "$block") && echo "  image: $shot" >&2
    vimrun_dump status 20 >&2
  fi
  rm -f "$err"
  [[ -n $session ]] && rex kill "$session" >/dev/null 2>&1
}
trap cleanup EXIT

record() {
  rex api call -s "$session" com.superlogical.terminal.program_status \
    "{\"block_id\":\"$block\"}" 2>/dev/null | json 'json.dumps(d["records"][0]) if d.get("records") else "{}"'
}

# wait_for <what> <python expression over r, the newest record> [timeout]
wait_for() {
  local what=$1 expr=$2 timeout=${3:-10}
  local deadline=$((SECONDS + timeout))
  local snapshot="{}"
  while ((SECONDS < deadline)); do
    snapshot=$(record)
    if printf '%s' "$snapshot" | python3 -c "import json,sys; r=json.load(sys.stdin); sys.exit(0 if ($expr) else 1)" 2>/dev/null; then
      return 0
    fi
    sleep 0.2
  done
  echo "status: waiting for [$what] never became true; wanted: $expr" >&2
  echo "status: last record: $snapshot" >&2
  return 1
}

vim_cmd() {
  rex send -s "$session" -b "$block" "$1" >/dev/null 2>"$err" ||
    failed "rex send to $block: $(head -1 "$err")"
  rex send-key -s "$session" -b "$block" enter >/dev/null 2>>"$err" ||
    failed "rex send-key to $block: $(head -1 "$err")"
}

# 1. Scratch session with Vim running the plugin ------------------------------
created=$(rex new "$label" --json 2>"$err")
if [[ -z $created ]]; then
  failed "rex new $label: $(head -1 "$err")"
  exit "$status"
fi
session=$(printf '%s' "$created" | json 'd["session_id"]')
block=$(printf '%s' "$created" | json 'd["initial_windows"][0]["block_ids"][0]')
passed "created $session with $block"

# shortmess+=at keeps a chatty :make from parking Vim on "Press ENTER", which
# would block the quickfix events this suite is about (and is rude to look at).
rex send -s "$session" -b "$block" "vim -u NONE -N $(vimrun_prelude status) --cmd 'set rtp^=$root' --cmd 'runtime plugin/rex.vim' --cmd 'set shortmess+=at' --cmd 'set noswapfile'" >/dev/null 2>"$err"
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

# 2. Loading the plugin inside a pane reports idle ---------------------------
if wait_for "idle on load" 'r.get("state") == "idle" and r.get("app") == "vim"'; then
  passed "the plugin reports idle when it loads in a pane"
else
  failed "no idle record after loading the plugin"
fi

# 3. :RexStatus sends the state and the message -----------------------------
vim_cmd ':RexStatus working building the thing'
if wait_for "working" 'r.get("state") == "working" and r.get("msg") == "building the thing"'; then
  passed "RexStatus working carried the message"
else
  failed "RexStatus working did not arrive"
fi

# 4. An error state, with a message -----------------------------------------
vim_cmd ':RexStatus error the build failed'
if wait_for "error" 'r.get("state") == "error" and r.get("msg") == "the build failed"'; then
  passed "RexStatus error carried the message"
else
  failed "RexStatus error did not arrive"
fi

# 5. :make reports error when the quickfix list has errors -------------------
# A real error line, so the quickfix list has an entry to count; stderr alone is
# not an error as far as :make is concerned.
vim_cmd ':let &errorformat = "%f:%l:%m"'
vim_cmd ':let &makeprg = "sh -c \"echo a.c:1:boom; exit 1\""'
vim_cmd ':silent make'
if wait_for "make error" 'r.get("state") == "error" and r.get("msg") == "make: 1 error"' 15; then
  passed ":make reported one error through the quickfix events"
else
  failed ":make did not report the error count"
fi

# 6. A clean make is done, not error ----------------------------------------
vim_cmd ':let &makeprg = "true"'
vim_cmd ':silent make'
if wait_for "make done" 'r.get("state") == "done" and "make" in r.get("msg", "")' 15; then
  passed ":make without errors reported done"
else
  failed ":make without errors did not report done"
fi

# 7. Manual clear removes the record ---------------------------------------
vim_cmd ':RexStatus clear'
if wait_for "cleared" 'r == {}' 5; then
  passed "RexStatus clear removed the record"
else
  failed "RexStatus clear left a record behind"
fi

check_screen "after the status checks" "$session" "$block"

echo
if ((status == 0)); then
  echo "status: all checks passed"
else
  echo "status: $failures check(s) failed"
fi
exit "$status"
