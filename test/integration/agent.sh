#!/usr/bin/env bash
# The agent bridge, end to end: a Vim sends text into a real `cat` pane.
#
# The receiving pane runs `cat > file`, so whatever arrives is on disk, byte for
# byte. That is how the paste path and the bang submit are checked.
#
#   test/integration/agent.sh          run the suite
#   test/integration/agent.sh --help   show this text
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
      echo "agent: unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

# A required dependency is not optional: fail instead of skipping when asked.
# shellcheck source=../lib/skip.sh
source "$root/test/lib/skip.sh"
require_rex agent

status=0
failures=0
passed() { printf 'agent: ok   %s\n' "$*"; }
failed() { failures=$((failures + 1)); status=1; printf 'agent: FAIL %s\n' "$*"; }

command -v rex >/dev/null 2>&1 || { echo "agent: skip (rex CLI not installed)"; exit 0; }
command -v python3 >/dev/null 2>&1 || { echo "agent: skip (python3 not installed)"; exit 0; }
command -v vim >/dev/null 2>&1 || { echo "agent: skip (vim not installed)"; exit 0; }
rex api call session.list >/dev/null 2>&1 || {
  echo "agent: skip (no Rex server reachable at ${REX_SERVER:-the default socket})"
  exit 0
}

# shellcheck source=../lib/screen.sh
source "$root/test/lib/screen.sh"
source "$root/test/lib/vimrun.sh"
source "$root/test/lib/shot.sh"

json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)" 2>/dev/null; }

label="vim-rex-agent-$$"
session=""
block=""
err=$(mktemp)
file=$(mktemp)
workdir=$(mktemp -d)
msgs=$(mktemp)
cleanup() {
  # On failure, the artifacts are the evidence; the screen is not.
  if ((status != 0)); then
    # What a human would see, from Rex rather than from Vim: the pane text
    # survives a hit-enter prompt and cannot be cancelled by a config.
    screen_tail_evidence "$session" "$block" agent 40 >&2
    shot=$(pane_shot "${VIMRUN_DIR:-/tmp/vim-rex-artifacts}/agent.png" "$session" "$block") && echo "  image: $shot" >&2
    vimrun_dump agent 20 >&2
  fi
  rm -rf "$err" "$file" "$msgs" "$workdir"
  [[ -n $session ]] && rex kill "$session" >/dev/null 2>&1
}
trap cleanup EXIT

# Any error Vim writes to its message area is a failure here too: that is what a
# user would see at the bottom of the pane.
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

vim_cmd() {
  rex send -s "$session" -b "$block" "$1" >/dev/null 2>"$err" ||
    failed "rex send to $block: $(head -1 "$err")"
  rex send-key -s "$session" -b "$block" enter >/dev/null 2>>"$err" ||
    failed "rex send-key to $block: $(head -1 "$err")"
}

# wait_for_file <description> <expected content> [timeout]
# Command substitution drops trailing newlines, so the expectation is trimmed
# the same way before comparing.
wait_for_file() {
  local what=$1 want timeout=${3:-10}
  want=$(printf '%s' "$2")
  local deadline=$((SECONDS + timeout))
  local got=""
  while ((SECONDS < deadline)); do
    if [[ -f $file ]]; then
      got=$(cat "$file")
      if [[ $got == "$want" ]]; then
        return 0
      fi
    fi
    sleep 0.2
  done
  echo "agent: [$what] wanted [$want], file holds [$got]" >&2
  if [[ -f $file ]]; then
    echo "agent: raw bytes (head): $(od -c "$file" | head -3 | tr '\n' ' ')" >&2
    echo "agent: raw bytes (tail): $(tail -c 160 "$file" | od -c | tr '\n' ' ')" >&2
  else
    echo "agent: $file does not exist" >&2
  fi
  return 1
}

# 1. Scratch session: our Vim in the first block, a cat in a new one ---------
created=$(rex new "$label" --json 2>"$err")
if [[ -z $created ]]; then
  failed "rex new $label: $(head -1 "$err")"
  exit "$status"
fi
session=$(printf '%s' "$created" | json 'd["session_id"]')
block=$(printf '%s' "$created" | json 'd["initial_windows"][0]["block_ids"][0]')
passed "created $session with $block"

rex send -s "$session" -b "$block" "vim -u NONE -N $(vimrun_prelude agent) --cmd 'set rtp^=$root' --cmd 'runtime plugin/rex.vim' --cmd 'set shortmess+=at' --cmd 'set noswapfile' --cmd 'cd $workdir'" >/dev/null 2>"$err"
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

# The receiver: cat writing to a file, so the bytes are on disk.
# stdbuf -o0: cat's own buffering would hide everything until it exits, and the
# point is to read what arrived after each step.
cat_block=$(rex split -s "$session" -b "$block" --split=right --ratio 40 --json -- sh -c "stdbuf -o0 cat > '$file'" 2>"$err" |
  json 'd["block_ids"][0]')
if [[ -n $cat_block ]]; then
  passed "started a cat pane ($(printf '%s' "$cat_block" | cut -c1-20)…)"
else
  failed "rex split: $(head -1 "$err")"
  exit "$status"
fi

# 2. A paste and a submit, in one line --------------------------------------
# A pty only hands complete lines to the program, so a paste without a bang is
# checked after the next submit flushes the line.
expected=''
cmd_end=$'\n'

vim_cmd ":RexTarget $cat_block"
vim_cmd ':RexSend hello world'
vim_cmd ':RexSend! end'
expected="hello worldend${cmd_end}"
if wait_for_file "paste then submit" "$expected"; then
  passed "RexSend pasted and RexSend! submitted"
else
  failed "the paste and submit did not arrive"
  dump_screen
fi
check_messages "after the first send"

# 3. :RexRef sends path:line at the cursor, :RexRef! submits -----------------
vim_cmd ':edit src/sample.vim'
vim_cmd ':set filetype=vim'
vim_cmd ':call setline(1, ["one", "two", "three", "four"])'
vim_cmd ':3'
vim_cmd ':RexRef'
vim_cmd ':2,4RexRef!'
expected="${expected}src/sample.vim:3src/sample.vim:2-4${cmd_end}"
if wait_for_file "refs" "$expected"; then
  passed "RexRef sent path:line and RexRef! sent a submitted range"
else
  failed "the references did not arrive"
  dump_screen
fi
check_messages "after the refs"

# 4. :RexSnippet sends a fenced block --------------------------------------
vim_cmd ':2,3RexSnippet'
vim_cmd ':RexSend! after'
expected="${expected}\`\`\`vim src/sample.vim:2-3${cmd_end}two${cmd_end}three${cmd_end}\`\`\`after${cmd_end}"
if wait_for_file "snippet" "$expected"; then
  passed "RexSnippet sent a fenced snippet"
else
  failed "the snippet did not arrive"
  dump_screen
fi
check_messages "after the snippet"

# 5. A byte-exact multi-line paste -----------------------------------------
# Typed text cannot carry a newline (it would act as Enter), so source a small
# script instead: this is also how a user's own function would call it.
script=$(mktemp --suffix=.vim)
printf '%s\n' 'call rex#agent#Send("first\nsecond with\ta tab", 0)' >"$script"
vim_cmd ":source $script"
vim_cmd ':RexSend! tail'
expected="${expected}first${cmd_end}second with"$'\t'"a tabtail${cmd_end}"
if wait_for_file "multiline" "$expected"; then
  passed "a multi-line paste with a tab arrived byte exact"
else
  failed "the multi-line paste was mangled"
  dump_screen
fi
rm -f "$script"
check_messages "after the multi-line paste"

# 6. Comments: a list in a scratch buffer, sent as one message ------------
vim_cmd ':RexComments'
check_messages "opening the comments list with none"

vim_cmd ':1,2RexComment this needs a test'
vim_cmd ':4RexComment and a comment here'
vim_cmd ':RexComments'
expected="${expected}1. src/sample.vim:1-2${cmd_end}\`\`\`vim${cmd_end}one${cmd_end}two${cmd_end}\`\`\`${cmd_end}this needs a test${cmd_end}${cmd_end}2. src/sample.vim:4${cmd_end}\`\`\`vim${cmd_end}four${cmd_end}\`\`\`${cmd_end}and a comment here"
vim_cmd ':RexCommentsSend!'
expected="${expected}${cmd_end}"
if wait_for_file "comments" "$expected"; then
  passed "the comment list was sent as one message"
else
  failed "the comment list did not arrive"
  dump_screen
fi
check_messages "after the comments"

# 7. The list renders path:range and the snippet in a scratch buffer -------
vim_cmd ':RexComments'
vim_cmd ":call writefile(getbufline(rex#comments#Buffer(), 1, '\$'), '$workdir/list.txt')"
if [[ -f $workdir/list.txt ]] && grep -q '^src/sample.vim:1-2$' "$workdir/list.txt" \
  && grep -q '^    one$' "$workdir/list.txt" && grep -q '^note: ' "$workdir/list.txt"; then
  passed "the list shows path:range, the snippet and the note"
else
  failed "the list does not render as documented"
  [[ -f $workdir/list.txt ]] && sed 's/^/  | /' "$workdir/list.txt" >&2
fi

# 8. The pane never parks on "Press ENTER" ---------------------------------
check_screen "after the comments" "$session" "$block"

echo
if ((status == 0)); then
  echo "agent: all checks passed"
else
  echo "agent: $failures check(s) failed"
fi
exit "$status"
