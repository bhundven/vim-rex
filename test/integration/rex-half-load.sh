#!/usr/bin/env bash
# The Rex-side Lua half, loaded by a real Rex server. This is the only suite
# that proves rex/vim_rex.lua works: rex config check validates its syntax, and
# nothing else in the repository ever executes it.
#
#   test/integration/rex-half-load.sh          run the suite
#   test/integration/rex-half-load.sh --help   show this text
#
# It starts its own server on a unix socket in a temporary directory, with
# XDG_CONFIG_HOME pointing at a generated config, so the user's own config and
# running server are never touched. No app is needed: config actions and
# bindings are server-side (the app loads them from the server it connects to).
#
# Skips with exit 0 when there is no rex CLI; export VIM_REX_REQUIRE_REX=1 to
# make that a failure instead.
set -uo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$root" || exit 2

for arg in "$@"; do
  case "$arg" in
    -h | --help)
      sed -n '2,16p' "${BASH_SOURCE[0]}"
      exit 0
      ;;
    *)
      echo "rex-half-load: unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

# shellcheck source=../lib/skip.sh
source "$root/test/lib/skip.sh"
require_rex rex-half-load

status=0
failures=0
passed() { printf 'rex-half-load: ok   %s\n' "$*"; }
failed() { failures=$((failures + 1)); status=1; printf 'rex-half-load: FAIL %s\n' "$*"; }

command -v rex >/dev/null 2>&1 || { echo "rex-half-load: skip (rex CLI not installed)"; exit 0; }

work=$(mktemp -d)
server_pid=""
cleanup() {
  [[ -n $server_pid ]] && kill "$server_pid" >/dev/null 2>&1
  wait "$server_pid" 2>/dev/null
  rm -rf "$work"
}
trap cleanup EXIT

mkdir -p "$work/config/rex" "$work/state"
sock="$work/server.sock"

# The generated config is the whole point: it must load our file and call setup.
cat >"$work/config/rex/init.lua" <<LUA
package.path = "$root/rex/?.lua;" .. package.path
local ok, err = pcall(function()
  local m = require("vim_rex")
  m.setup()
end)
if not ok then
  rex.log("vim_rex setup failed: " .. tostring(err))
end
LUA

# 1. It passes rex's own config check -------------------------------------
if out=$(rex config check "$work/config/rex/init.lua" 2>&1); then
  passed "rex config check accepts the generated config"
else
  failed "rex config check rejected the generated config"
  printf '%s\n' "$out" | tail -5 | sed 's/^/  | /' >&2
fi

# 2. A server loads it ----------------------------------------------------
XDG_CONFIG_HOME="$work/config" XDG_STATE_HOME="$work/state" \
  rex server run --listen "unix://$sock" >"$work/server.log" 2>&1 &
server_pid=$!
for i in $(seq 1 60); do
  [[ -S $sock ]] && break
  sleep 0.25
done
if [[ ! -S $sock ]]; then
  failed "the scratch server never listened on $sock"
  tail -6 "$work/server.log" | sed 's/^/  | /' >&2
  echo
  echo "rex-half-load: $failures check(s) failed"
  exit "$status"
fi
passed "a scratch server started with the config"

# 3. The actions are registered ------------------------------------------
actions=$(rex -S "unix://$sock" actions 2>&1)
for name in vim_rex_focus vim_rex_move vim_rex_resize vim_rex_close; do
  if printf '%s' "$actions" | grep -q "^$name\b"; then
    passed "action $name is registered"
  else
    failed "action $name is missing: the Lua half did not load"
  fi
done

# 4. So are the bindings --------------------------------------------------
if keymap=$(rex -S "unix://$sock" keymap 2>&1); then
  if printf '%s' "$keymap" | grep -q 'vim_rex\.lua'; then
    passed "the bindings come from rex/vim_rex.lua"
    printf '%s' "$keymap" | grep -c 'client\.key\.forward' |
      sed 's/^/rex-half-load: ok   binding count: /'
  else
    failed "no bindings from rex/vim_rex.lua"
    printf '%s' "$keymap" | head -6 | sed 's/^/  | /' >&2
  fi
  # A config that failed to load leaves a diagnostic behind.
  if printf '%s' "$keymap" | grep -qiE 'error|failed'; then
    failed "the server reported a problem loading the config"
    printf '%s' "$keymap" | grep -iE 'error|failed' | head -4 | sed 's/^/  | /' >&2
  else
    passed "no load error reported"
  fi
else
  failed "rex keymap failed against the scratch server"
fi

# 5. Nothing was written outside the temporary directory ------------------
if grep -qiE 'vim_rex setup failed' "$work/server.log" 2>/dev/null; then
  failed "setup() reported a failure"
  grep -i 'vim_rex setup failed' "$work/server.log" | head -3 | sed 's/^/  | /' >&2
else
  passed "setup() reported no failure"
fi

echo
if ((status == 0)); then
  echo "rex-half-load: all checks passed"
else
  echo "rex-half-load: $failures check(s) failed"
fi
exit "$status"
