#!/usr/bin/env bash
# Screen assertions: read what a terminal pane is showing, from the Rex server.
#
# Sourced by the harnesses in test/integration/, never executed. It needs rex
# and python3 but no Rex app: a pane's screen is emulator state on the server,
# so these calls work with no client attached and with Remote Control off.
#
#   screen_text SESSION BLOCK             what the pane is showing, text
#   screen_tail SESSION BLOCK LINES       the last LINES lines of it
#   screen_contains SESSION BLOCK TEXT    fixed-string match
#   screen_lacks SESSION BLOCK TEXT       the inverse
#   screen_wait SESSION BLOCK TEXT [SECS] poll until TEXT appears
#   screen_wait_lacks SESSION BLOCK TEXT [SECS]
#   screen_error SESSION BLOCK            first E123:/W123: drawn, if any
#   screen_prompt SESSION BLOCK           "Press ENTER", "-- More --", ...
#   screen_vt SESSION BLOCK               escape sequences, colours included
#   wait_for_process SESSION BLOCK NAME   poll until NAME owns the pty
#   check_screen WHAT SESSION BLOCK        report an error/prompt through
#                                          the caller's passed()/failed()
#
# Measured against rex 1.0.1, api revision 31:
#
#   * com.superlogical.terminal.format ignores `format`, `trim` and every
#     `extra_*` flag. The reply is identical for text/html/vt and keeps its
#     trailing spaces, so trim here and take colours from `rex capture
#     --format=vt`, which does emit them.
#   * the reply is the screen *and* its scrollback, so a match can come from
#     history rather than from what is on screen now. Prefer unique markers,
#     and use screen_tail when history could confuse the answer.
#   * every read is a 20-30 ms CLI call. Poll with a deadline; never put one in
#     a per-keystroke path.
#   * with $REX_BLOCK set, rex scopes `-b` to that pane's session, so SESSION
#     is not optional when the pane lives in a scratch session.

# A pane's text, trailing whitespace stripped, one line per row.
screen_text() {
  local session=$1 block=$2 reply
  reply=$(rex api call -s "$session" com.superlogical.terminal.format \
    "{\"block_id\":\"$block\"}" 2>/dev/null) || return 1
  [[ -n $reply ]] || return 1
  printf '%s' "$reply" | python3 -c '
import json, sys
try:
    content = json.load(sys.stdin).get("content", "")
except Exception:
    sys.exit(1)
sys.stdout.write("\n".join(line.rstrip() for line in content.splitlines()) + "\n")
'
}

screen_tail() {
  local text
  text=$(screen_text "$1" "$2") || return 1
  tail -n "${3:-10}" <<<"$text"
}

# Capture into a variable before matching: `screen_text | grep -q` would fail
# the pipeline under `set -o pipefail` as soon as grep exits early.
screen_contains() {
  local text
  text=$(screen_text "$1" "$2") || return 1
  grep -qF -- "$3" <<<"$text"
}

screen_lacks() {
  ! screen_contains "$@"
}

screen_wait() {
  local session=$1 block=$2 needle=$3 timeout=${4:-10}
  local deadline=$((SECONDS + timeout)) text
  while ((SECONDS < deadline)); do
    if text=$(screen_text "$session" "$block") && grep -qF -- "$needle" <<<"$text"; then
      return 0
    fi
    sleep 0.2
  done
  return 1
}

screen_wait_lacks() {
  local session=$1 block=$2 needle=$3 timeout=${4:-10}
  local deadline=$((SECONDS + timeout)) text
  while ((SECONDS < deadline)); do
    if text=$(screen_text "$session" "$block") && ! grep -qF -- "$needle" <<<"$text"; then
      return 0
    fi
    sleep 0.2
  done
  return 1
}

screen_error() {
  local text match
  text=$(screen_text "$1" "$2") || return 1
  match=$(grep -oE '[EW][0-9]+:' <<<"$text")
  sed -n '1p' <<<"$match"
}

screen_prompt() {
  local text match
  text=$(screen_text "$1" "$2") || return 1
  match=$(grep -oE 'Press ENTER|-- More --|\[No write since last change\]' <<<"$text")
  sed -n '1p' <<<"$match"
}

# check_screen WHAT SESSION BLOCK: report through the caller's passed/failed.
# A Vim parked on "Press ENTER" silently swallows every later command, and no
# buffer read can show it, so this belongs after every driving step.
check_screen() {
  local what=$1 session=$2 block=$3 text err_line prompt
  if ! text=$(screen_text "$session" "$block"); then
    failed "$what: could not read the pane's screen"
    return 1
  fi
  # One read, then match in place: three separate reads could each catch a
  # different frame.
  err_line=$(grep -oE '[EW][0-9]+:' <<<"$text")
  prompt=$(grep -oE 'Press ENTER|-- More --|\[No write since last change\]' <<<"$text")
  err_line=${err_line%%$'\n'*}
  prompt=${prompt%%$'\n'*}
  if [[ -n $err_line || -n $prompt ]]; then
    failed "$what: the pane draws ${err_line}${err_line:+ }${prompt}"
    tail -n 6 <<<"$text" | sed 's/^/  | /' >&2
    return 1
  fi
  passed "$what: the pane draws no error and no prompt"
}

# The whole pane, unwrapped, saved to a file: what a human sees, including the
# error context that a hit-enter prompt hides from the keyboard and that a
# cancelled `redir` never records. This is the evidence channel for a failure;
# the screen itself is only for assertions about drawing.
#
# `unwrap` joins the lines the terminal wrapped at pane width, so a long
# "Error detected while processing ..." line can be grepped whole.
screen_evidence() { # SESSION BLOCK TAG -> prints the file it wrote
  local session=$1 block=$2 tag=${3:-pane}
  local dir=${VIMRUN_DIR:-/tmp/vim-rex-artifacts}
  mkdir -p "$dir" 2>/dev/null
  local out="$dir/$tag.screen.txt"
  rex api call -s "$session" com.superlogical.terminal.format \
    "{\"block_id\":\"$block\",\"unwrap\":true,\"trim\":true}" 2>/dev/null |
    python3 -c 'import json,sys
try:
    content = json.load(sys.stdin).get("content", "")
except Exception:
    content = ""
sys.stdout.write(content if content.endswith("\n") else content + "\n")' >"$out"
  printf '%s\n' "$out"
}

# The last LINES of that evidence, for a failure dump.
screen_tail_evidence() { # SESSION BLOCK TAG [LINES]
  local file
  file=$(screen_evidence "${1:-}" "${2:-}" "${3:-pane}") || return 1
  [[ -s $file ]] && tail -n "${4:-30}" "$file" | sed 's/^/  | /'
}

# Colours and attributes: the one path that still emits escape sequences.
screen_vt() {
  rex capture -s "$1" -b "$2" --format=vt 2>/dev/null
}

# The program that owns the pty, e.g. vim, sh, node.
wait_for_process() {
  local session=$1 block=$2 want=$3 timeout=${4:-10}
  local deadline=$((SECONDS + timeout)) name
  while ((SECONDS < deadline)); do
    name=$(rex api call -s "$session" com.superlogical.terminal.process \
      "{\"block_id\":\"$block\"}" 2>/dev/null |
      python3 -c 'import json,sys; print(json.load(sys.stdin).get("foreground",{}).get("name",""))' 2>/dev/null)
    [[ $name == "$want" ]] && return 0
    sleep 0.1
  done
  return 1
}
