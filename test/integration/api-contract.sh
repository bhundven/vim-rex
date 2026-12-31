#!/usr/bin/env bash
# The Rex API contract: everything this plugin depends on, asserted against the
# server in front of it.
#
#   test/integration/api-contract.sh          run the suite
#   test/integration/api-contract.sh --help   show this text
#
# Every other suite fails in a confusing place when Rex renames a field or drops
# a method; this one fails first and names it. It checks four layers:
#
#   1. the API revision the plugin was measured against (31)
#   2. every API method we call answers `rex api describe`
#   3. every CLI subcommand we run answers `--help`
#   4. the reply shapes and the event envelope we parse, on a live session
#
# Layer 4 is the one that catches the changes that actually bit us before:
# `block_event` wrapped names, `records[]`, `windows[].layers[].layout`.
#
# Skips with exit 0 when there is no rex CLI or no server; export
# VIM_REX_REQUIRE_REX=1 to make that a failure instead.
set -uo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$root" || exit 2

for arg in "$@"; do
  case "$arg" in
    -h | --help)
      sed -n '2,18p' "${BASH_SOURCE[0]}"
      exit 0
      ;;
    *)
      echo "contract: unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

# shellcheck source=../lib/skip.sh
source "$root/test/lib/skip.sh"
require_rex contract

status=0
failures=0
passed() { printf 'contract: ok   %s\n' "$*"; }
failed() { failures=$((failures + 1)); status=1; printf 'contract: FAIL %s\n' "$*"; }

command -v rex >/dev/null 2>&1 || { echo "contract: skip (rex CLI not installed)"; exit 0; }
command -v python3 >/dev/null 2>&1 || { echo "contract: skip (python3 not installed)"; exit 0; }
rex api call session.list >/dev/null 2>&1 || {
  echo "contract: skip (no Rex server reachable at ${REX_SERVER:-the default socket})"
  exit 0
}

json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)" 2>/dev/null; }

# Bump this alongside a deliberate re-measure, never to silence a failure.
readonly MEASURED_API=31

# 1. The API revision ------------------------------------------------------
# `rex version` prints "rex 1.0.1", "commit: …", "api: revision 31 (supports 0
# to 31)". A server older than the measured revision may lack a method we use;
# a server that no longer supports 31 may have dropped one.
version=$(rex version 2>&1)
revision=$(sed -n 's/.*revision \([0-9][0-9]*\).*/\1/p' <<<"$version" | head -1)
range=$(sed -n 's/.*supports \([0-9][0-9]*\) to \([0-9][0-9]*\).*/\1 \2/p' <<<"$version" | head -1)
if [[ -z $revision ]]; then
  failed "could not read the API revision from rex version"
elif [[ -z $range ]]; then
  failed "could not read the supported API range from rex version"
else
  read -r low high <<<"$range"
  if ((revision >= MEASURED_API)); then
    passed "api revision $revision (measured against $MEASURED_API)"
  else
    failed "api revision $revision is older than the measured $MEASURED_API"
  fi
  if ((low <= MEASURED_API && MEASURED_API <= high)); then
    passed "the server still supports api $MEASURED_API (range $low-$high)"
  else
    failed "the server no longer supports api $MEASURED_API (range $low-$high): re-measure the plugin"
  fi
fi

# 2. The API methods we call ----------------------------------------------
# method:caller. Keep this list in step with the autoload/ sources; test/lint.sh
# catches a missing entry when a new method appears in the Vim side.
methods=(
  "session.view:ctx, nav, agent, pane"
  "session.focus_block:nav"
  "focus_history.reverse:nav"
  "session.resize_pane:nav"
  "session.float_block:pane"
  "session.set_block_label:pane"
  "com.superlogical.terminal.process:agent, ctx"
  "com.superlogical.terminal.program_status:status, agent"
  "com.superlogical.terminal.modes:agent"
  "com.superlogical.terminal.format:test/lib/screen.sh"
  "client.keymap:doctor (read only, needs an attached app)"
)
for entry in "${methods[@]}"; do
  method=${entry%%:*}
  caller=${entry#*:}
  if rex api describe "$method" >/dev/null 2>&1; then
    passed "api $method ($caller)"
  else
    failed "api $method is gone or renamed (used by $caller)"
  fi
done

# 3. The CLI subcommands we run -------------------------------------------
commands=(
  "focus" "move" "swap" "zoom" "split" "capture" "send" "send-key"
  "block" "events" "api" "client" "version" "new" "kill" "do"
)
for command in "${commands[@]}"; do
  if rex "$command" --help >/dev/null 2>&1; then
    passed "rex $command"
  else
    failed "rex $command is gone or renamed"
  fi
done

# 4. Reply shapes and the event envelope, on a live session ---------------
label="vim-rex-contract-$$"
session=""
block=""
err=$(mktemp)
events=$(mktemp)
split_block=""
cleanup() {
  rm -f "$err" "$events"
  [[ -n $session ]] && rex kill "$session" >/dev/null 2>&1
}
trap cleanup EXIT

created=$(rex new "$label" --json 2>"$err")
if [[ -z $created ]]; then
  failed "rex new $label: $(head -1 "$err")"
  echo
  echo "contract: $failures check(s) failed"
  exit "$status"
fi
session=$(printf '%s' "$created" | json 'd["session_id"]')
block=$(printf '%s' "$created" | json 'd["initial_windows"][0]["block_ids"][0]')

# The event stream we parse: start it before poking the session.
rex events -s "$session" --json >"$events" 2>>"$err" &
listener=$!
sleep 1

split_block=$(rex split -s "$session" -b "$block" --split=right --ratio=40 \
  --json -- sleep 5 2>>"$err" | json 'd["block_ids"][0]')
sleep 2
kill "$listener" 2>/dev/null
wait "$listener" 2>/dev/null

# session.view: the fields every layout assertion reads.
view=$(rex api call -s "$session" session.view 2>"$err")
if [[ -n $view ]]; then
  for field in 'd.get("session_id")' 'd.get("active_window_id")' 'd.get("windows")'; do
    if printf '%s' "$view" | python3 -c "import json,sys; d=json.load(sys.stdin); sys.exit(0 if $field else 1)" 2>/dev/null; then
      passed "session.view has $field"
    else
      failed "session.view lost $field"
    fi
  done
  if printf '%s' "$view" | json 'any("layout" in l for w in d["windows"] for l in w["layers"])' | grep -qx True; then
    passed "session.view windows[].layers[].layout is present"
  else
    failed "session.view lost windows[].layers[].layout"
  fi
else
  failed "session.view returned nothing: $(head -1 "$err")"
fi

# program_status: records[] with a state per record, which is what the
# statusline and :RexDoctor read.
ps=$(rex api call -s "$session" com.superlogical.terminal.program_status \
  "{\"block_id\":\"$block\"}" 2>"$err")
if printf '%s' "$ps" | json 'isinstance(d.get("records"), list)' >/dev/null; then
  passed "terminal.program_status has records[]"
else
  failed "terminal.program_status lost records[]"
fi

# terminal.process: foreground.name is how agents and Vim are detected.
proc=$(rex api call -s "$session" com.superlogical.terminal.process \
  "{\"block_id\":\"$block\"}" 2>"$err")
if printf '%s' "$proc" | json 'bool(d.get("foreground",{}).get("name"))' >/dev/null; then
  passed "terminal.process has foreground.name (agent discovery depends on it)"
else
  failed "terminal.process lost foreground.name"
fi

# The event envelope: session events are named directly, block events are
# wrapped with their real name in payload.name. Both spellings bit us before.
shape=$(python3 - "$events" <<'PY'
import json
import sys

names = set()
wrapped = 0
envelope = True
for line in open(sys.argv[1]):
    line = line.strip()
    if not line:
        continue
    try:
        d = json.loads(line)
    except ValueError:
        continue
    if d.get("type") != "session_event":
        continue
    payload = d.get("payload") or {}
    if "session_id" not in payload:
        envelope = False
    event = payload.get("event") or {}
    names.add(event.get("type", ""))
    if event.get("type") == "block_event":
        if "name" in (event.get("payload") or {}):
            wrapped += 1
print("%d %d %s" % (1 if envelope else 0, wrapped, ",".join(sorted(n for n in names if n))))
PY
)
read -r has_envelope wrapped names <<<"$shape"
if [[ $has_envelope == 1 ]]; then
  passed "the event envelope carries payload.session_id and event.type"
else
  failed "the event envelope lost payload.session_id"
fi
if [[ $wrapped -gt 0 ]]; then
  passed "block events carry their name in event.payload.name ($wrapped seen)"
else
  failed "no block_event with event.payload.name arrived; the wrapper may have changed"
fi
for name in session_view_changed; do
  if [[ ,$names, == *",$name,"* ]]; then
    passed "the stream emits $name"
  else
    failed "the stream did not emit $name in 2s"
  fi
done

echo
if ((status == 0)); then
  echo "contract: all checks passed"
else
  echo "contract: $failures check(s) failed"
fi
exit "$status"
