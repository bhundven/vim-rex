#!/usr/bin/env bash
# Panes from Vim: split, run in one reusable runner, capture it back, float,
# label and close. Everything is asserted against session.view.
#
#   test/integration/pane.sh          run the suite
#   test/integration/pane.sh --help   show this text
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
      echo "pane: unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

# A required dependency is not optional: fail instead of skipping when asked.
# shellcheck source=../lib/skip.sh
source "$root/test/lib/skip.sh"
require_rex pane

status=0
failures=0
passed() { printf 'pane: ok   %s\n' "$*"; }
failed() { failures=$((failures + 1)); status=1; printf 'pane: FAIL %s\n' "$*"; }

command -v rex >/dev/null 2>&1 || { echo "pane: skip (rex CLI not installed)"; exit 0; }
command -v python3 >/dev/null 2>&1 || { echo "pane: skip (python3 not installed)"; exit 0; }
command -v vim >/dev/null 2>&1 || { echo "pane: skip (vim not installed)"; exit 0; }
rex api call session.list >/dev/null 2>&1 || {
  echo "pane: skip (no Rex server reachable at ${REX_SERVER:-the default socket})"
  exit 0
}

# shellcheck source=../lib/screen.sh
source "$root/test/lib/screen.sh"
source "$root/test/lib/vimrun.sh"
source "$root/test/lib/shot.sh"

json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)" 2>/dev/null; }

label="vim-rex-pane-$$"
session=""
block=""
err=$(mktemp)
workdir=$(mktemp -d)
msgs=$(mktemp)
cleanup() {
  # On failure, the artifacts are the evidence; the screen is not.
  if ((status != 0)); then
    # What a human would see, from Rex rather than from Vim: the pane text
    # survives a hit-enter prompt and cannot be cancelled by a config.
    screen_tail_evidence "$session" "$block" pane 40 >&2
    shot=$(pane_shot "${VIMRUN_DIR:-/tmp/vim-rex-artifacts}/pane.png" "$session" "$block") && echo "  image: $shot" >&2
    vimrun_dump pane 20 >&2
  fi
  rm -rf "$err" "$msgs" "$workdir"
  [[ -n $session ]] && rex kill "$session" >/dev/null 2>&1
}
trap cleanup EXIT

vim_cmd() {
  rex send -s "$session" -b "$block" "$1" >/dev/null 2>"$err" ||
    failed "rex send to $block: $(head -1 "$err")"
  rex send-key -s "$session" -b "$block" enter >/dev/null 2>>"$err" ||
    failed "rex send-key to $block: $(head -1 "$err")"
}

view() {
  rex api call -s "$session" session.view 2>/dev/null
}

# wait_for <what> <python expression over v, the parsed view> [timeout]
wait_for() {
  local what=$1 expr=$2 timeout=${3:-10}
  local deadline=$((SECONDS + timeout))
  local snapshot=""
  while ((SECONDS < deadline)); do
    snapshot=$(view)
    if [[ -n $snapshot ]] &&
      printf '%s' "$snapshot" | python3 -c "import json,sys; v=json.load(sys.stdin); sys.exit(0 if ($expr) else 1)" 2>/dev/null; then
      return 0
    fi
    sleep 0.2
  done
  echo "pane: [$what] never became true; wanted: $expr" >&2
  echo "pane: last view: $(printf '%s' "$snapshot" | head -c 300)" >&2
  return 1
}

check_messages() {
  local what=$1
  rm -f "$msgs"
  vim_cmd ":call writefile(split(execute('messages'), \"\\n\"), '$msgs')"
  sleep 0.6
  if [[ ! -s $msgs ]]; then
    failed "$what: could not read Vim's messages"
    return
  fi
  local errors
  errors=$(grep -E '^(E|W)[0-9]+:' "$msgs" || true)
  if [[ -n $errors ]]; then
    failed "$what: Vim reported: $(printf '%s' "$errors" | head -2 | tr '\n' ' ')"
  else
    passed "$what: no errors in Vim"
  fi
}

# The blocks of the active window, one id per line.
blocks() {
  view | json '"\n".join(b["block_id"] for w in d["windows"] for l in w["layers"] for b in l["blocks"])'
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

rex send -s "$session" -b "$block" "vim -u NONE -N $(vimrun_prelude pane) --cmd 'set rtp^=$root' --cmd 'runtime plugin/rex.vim' --cmd 'set shortmess+=at' --cmd 'set noswapfile' --cmd 'cd $workdir'" >/dev/null 2>"$err"
rex send-key -s "$session" -b "$block" enter >/dev/null 2>>"$err"
foreground=""
for _ in $(seq 1 100); do
  foreground=$(rex api call -s "$session" com.superlogical.terminal.process \
    "{\"block_id\":\"$block\"}" 2>/dev/null | json 'd.get("foreground",{}).get("name","")')
  [[ $foreground == vim || $foreground == vim.* ]] && break
  sleep 0.1
done
if [[ $foreground == vim || $foreground == vim.* ]]; then
  passed "vim started with the plugin"
else
  failed "vim did not start (foreground=${foreground:-?}): $(head -1 "$err")"
  exit "$status"
fi

# 2. :RexSplit starts a pane below, running what it was given ---------------
vim_cmd ':RexSplit sh -c "echo from-the-split"'
if wait_for "split appeared" 'len([b for w in v["windows"] for l in w["layers"] for b in l["blocks"]]) == 2'; then
  passed "RexSplit created a pane"
else
  failed "RexSplit did not create a pane"
fi

# 3. :RexRun creates one runner and reuses it ------------------------------
runners() {
  view | json 'sum(1 for w in d["windows"] for l in w["layers"] for b in l["blocks"] if b.get("label") == "rex-runner")'
}

vim_cmd ':RexRun echo first-run'
if wait_for "runner created" 'sum(1 for w in v["windows"] for l in w["layers"] for b in l["blocks"] if b.get("label") == "rex-runner") == 1'; then
  passed "RexRun created one labelled runner"
else
  failed "RexRun did not create a runner"
fi

vim_cmd ':RexRun echo second-run'
sleep 1.5
if [[ $(runners) == 1 ]]; then
  passed "a second RexRun reused the runner"
else
  failed "a second RexRun left $(runners) runners"
fi

# 4. :RexCapture brings the runner's output back ---------------------------
# Capture our own pane, whose Vim echoed nothing; capture the runner instead.
runner=$(view | json 'next((b["block_id"] for w in d["windows"] for l in w["layers"] for b in l["blocks"] if b.get("label") == "rex-runner"), "")')
vim_cmd ":RexCapture $runner"
sleep 1.5
vim_cmd ":call writefile(getbufline(rex#pane#Buffer('[rex-capture]'), 1, '\$'), '$workdir/capture.txt')"
sleep 1
if [[ -s $workdir/capture.txt ]]; then
  if grep -q 'second-run' "$workdir/capture.txt" && grep -q '^# captured from ' "$workdir/capture.txt"; then
    passed "RexCapture put the runner's output in a scratch buffer"
  else
    failed "the capture does not hold the runner's output"
    sed 's/^/  | /' "$workdir/capture.txt" | tail -5 >&2
  fi
else
  failed "RexCapture wrote nothing"
fi

# 4b. The same capture, seen the way a human sees it -----------------------
# The buffer check above proves the text arrived; this proves Vim is drawing it
# and is not parked on a prompt, which no buffer read can show. Reading the
# screen needs no app: it is the server's emulator state.
if screen_wait "$session" "$block" 'second-run' 10; then
  passed "the captured output is drawn in the Vim pane"
else
  failed "the captured output never appeared on screen"
  screen_tail "$session" "$block" 8 | sed 's/^/  | /' >&2
fi
check_screen "after the capture" "$session" "$block"
check_messages "after split, run and capture"

# 5. :RexLabel renames our pane ------------------------------------------
vim_cmd ':RexLabel editor'
if wait_for "label set" 'any(b.get("label") == "editor" for w in v["windows"] for l in w["layers"] for b in l["blocks"])'; then
  passed "RexLabel named the pane"
else
  failed "RexLabel did not rename the pane"
fi
check_messages "after the label"

# 6. :RexFloat moves our pane into a floating layer -----------------------
vim_cmd ':RexFloat'
if wait_for "floating layer" 'any(l.get("kind") == "floating" for w in v["windows"] for l in w["layers"])'; then
  passed "RexFloat created a floating layer"
else
  failed "RexFloat did not float the pane"
fi
check_messages "after the float"

echo
if ((status == 0)); then
  echo "pane: all checks passed"
else
  echo "pane: $failures check(s) failed"
fi
exit "$status"
