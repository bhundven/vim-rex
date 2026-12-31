#!/usr/bin/env bash
# Navigation, tested inside a real Rex pane with a real Vim.
#
# Creates a scratch session, starts Vim in its first block, splits a shell
# beside it, and drives the Vim over `rex send`. Every assertion reads
# session.view: focus and split ratios, never timing alone.
#
#   test/integration/nav.sh          run the suite
#   test/integration/nav.sh --help   show this text
#
# Skips with exit 0 when there is no rex CLI or no server.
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
      echo "nav: unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

# A required dependency is not optional: fail instead of skipping when asked.
# shellcheck source=../lib/skip.sh
source "$root/test/lib/skip.sh"
require_rex nav

status=0
failures=0
passed() { printf 'nav: ok   %s\n' "$*"; }
failed() { failures=$((failures + 1)); status=1; printf 'nav: FAIL %s\n' "$*"; }

command -v rex >/dev/null 2>&1 || { echo "nav: skip (rex CLI not installed)"; exit 0; }
command -v python3 >/dev/null 2>&1 || { echo "nav: skip (python3 not installed)"; exit 0; }
command -v vim >/dev/null 2>&1 || { echo "nav: skip (vim not installed)"; exit 0; }
rex api call session.list >/dev/null 2>&1 || {
  echo "nav: skip (no Rex server reachable at ${REX_SERVER:-the default socket})"
  exit 0
}

# shellcheck source=../lib/screen.sh
source "$root/test/lib/screen.sh"
source "$root/test/lib/vimrun.sh"
source "$root/test/lib/shot.sh"

json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)" 2>/dev/null; }

label="vim-rex-nav-$$"
session=""
block=""
err=$(mktemp)
cleanup() {
  # On failure, the artifacts are the evidence; the screen is not.
  if ((status != 0)); then
    # What a human would see, from Rex rather than from Vim: the pane text
    # survives a hit-enter prompt and cannot be cancelled by a config.
    screen_tail_evidence "$session" "$block" nav 40 >&2
    shot=$(pane_shot "${VIMRUN_DIR:-/tmp/vim-rex-artifacts}/nav.png" "$session" "$block") && echo "  image: $shot" >&2
    vimrun_dump nav 20 >&2
  fi
  rm -f "$err"
  [[ -n $session ]] && rex kill "$session" >/dev/null 2>&1
}
trap cleanup EXIT

# The whole layout of the active window, as one line.
layout() {
  rex api call -s "$session" session.view 2>/dev/null | json \
    'json.dumps({"focused": d["windows"][0].get("focused_block_id"),
                 "zoomed": d["windows"][0].get("zoomed_block_id"),
                 "layout": d["windows"][0]["layers"][0]["layout"]})'
}

# wait_for <description> <python expression over v as the parsed layout> [timeout]
wait_for() {
  local what=$1 expr=$2 timeout=${3:-10}
  local deadline=$((SECONDS + timeout))
  local snapshot=""
  while ((SECONDS < deadline)); do
    snapshot=$(layout)
    if printf '%s' "$snapshot" | python3 -c "import json,sys; v=json.load(sys.stdin); sys.exit(0 if ($expr) else 1)" 2>/dev/null; then
      return 0
    fi
    sleep 0.2
  done
  echo "nav: waiting for [$what] never became true; wanted: $expr" >&2
  echo "nav: last view: $snapshot" >&2
  return 1
}

# Send a command to the Vim in the first block: the text, then Enter.
vim_cmd() {
  rex send -s "$session" -b "$block" "$1" >/dev/null 2>"$err" ||
    failed "rex send to $block: $(head -1 "$err")"
  rex send-key -s "$session" -b "$block" enter >/dev/null 2>>"$err" ||
    failed "rex send-key to $block: $(head -1 "$err")"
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

vim_argv="vim -u NONE -N $(vimrun_prelude nav) --cmd 'set rtp^=$root' --cmd 'runtime plugin/rex.vim' --cmd 'set shortmess+=at' --cmd 'set noswapfile'"
rex send -s "$session" -b "$block" "$vim_argv" >/dev/null 2>"$err"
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

# 2. A shell pane beside Vim -------------------------------------------------
if rex split -s "$session" -b "$block" --split=right --ratio 50 -- sh >/dev/null 2>"$err"; then
  passed "split a shell pane to the right"
else
  failed "rex split: $(head -1 "$err")"
  exit "$status"
fi

if wait_for "50/50 split" 'abs(v["layout"]["split"]["ratio"] - 0.5) < 0.01'; then
  passed "the split starts at 50/50"
else
  failed "the split did not start at 50/50"
fi

# Splitting moves focus to the new pane; put it back on the Vim.
rex api call -s "$session" session.focus_block "{\"block_id\":\"$block\"}" >/dev/null 2>&1
if wait_for "vim focused" 'v["focused"] == "'"$block"'"' 5; then
  passed "vim has focus in its pane"
else
  failed "could not give the Vim pane focus"
  exit "$status"
fi

# 3. Resize at the pane edge moves the Rex divider ---------------------------
vim_cmd ':let g:rex_resize_amount = 10'
vim_cmd ':RexResize right'
if wait_for "ratio 0.6" 'abs(v["layout"]["split"]["ratio"] - 0.6) < 0.02'; then
  passed "RexResize right moved the divider to 0.6"
else
  failed "RexResize right did not move the divider ($(layout))"
fi

# 4. Focus at the pane edge leaves Vim --------------------------------------
right=$(layout | json 'd["layout"]["split"]["after"]["block_id"]')
vim_cmd ':RexFocus right'
if wait_for "focus right" 'v["focused"] == "'"$right"'"'; then
  passed "RexFocus right moved Rex focus to the shell pane"
else
  failed "RexFocus right did not move focus ($(layout))"
fi

# 5. Inside Vim, a Vim window wins ------------------------------------------
rex api call -s "$session" session.focus_block "{\"block_id\":\"$block\"}" >/dev/null 2>&1
wait_for "vim focused again" 'v["focused"] == "'"$block"'"' 5
vim_cmd ':split'
vim_cmd ':RexFocus down'
sleep 0.5
if wait_for "focus stays in vim" 'v["focused"] == "'"$block"'"' 3; then
  passed "RexFocus down stayed inside Vim: two Vim windows were moved between"
else
  failed "RexFocus down left the Vim pane while a Vim window was below"
fi

# 6. Zoom flips session.view ------------------------------------------------
vim_cmd ':RexZoom'
if wait_for "zoomed" 'v["zoomed"] == "'"$block"'"' 5; then
  passed "RexZoom zoomed the pane"
else
  failed "RexZoom did not zoom ($(layout))"
fi
vim_cmd ':RexZoom'
if wait_for "unzoomed" 'v["zoomed"] is None' 5; then
  passed "RexZoom zoomed back out"
else
  failed "RexZoom left the pane zoomed ($(layout))"
fi

# 7. RexBack returns to the pane that had focus before ----------------------
# Give the shell focus, so the most recent focus change points back at Vim.
rex api call -s "$session" session.focus_block "{\"block_id\":\"$right\"}" >/dev/null 2>&1
if wait_for "shell focused" 'v["focused"] == "'"$right"'"' 5; then
  # The command reaches the Vim pane whether or not it has focus; the assertion
  # is about where Rex focus ends up, not about the send.
  vim_cmd ':RexBack'
  if wait_for "back to vim" 'v["focused"] == "'"$block"'"' 5; then
    passed "RexBack moved focus back to the Vim pane"
  else
    failed "RexBack did not move focus back ($(layout))"
  fi
else
  failed "could not give the shell pane focus for RexBack"
fi

check_screen "after the navigation" "$session" "$block"

echo
if ((status == 0)); then
  echo "nav: all checks passed"
else
  echo "nav: $failures check(s) failed"
fi
exit "$status"
