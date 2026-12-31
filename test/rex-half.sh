#!/usr/bin/env bash
# Validate the Rex half (rex/vim_rex.lua).
#
#   test/rex-half.sh            run everything; the Lua syntax check gates
#   test/rex-half.sh --help     show this text
#
# Two independent checks:
#   1. Lua syntax, with luac or lua. Always runs when a Lua is installed.
#   2. Rex itself: `rex config check` on a generated config that loads the file
#      and calls setup() in three shapes. Skips when there is no rex CLI, and
#      never touches the user's own configuration.
set -uo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root" || exit 2

for arg in "$@"; do
  case "$arg" in
    -h | --help)
      sed -n '2,12p' "${BASH_SOURCE[0]}"
      exit 0
      ;;
    *)
      echo "rex-half: unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

# A required dependency is not optional: fail instead of skipping when asked.
# shellcheck source=../lib/skip.sh
source "$root/test/lib/skip.sh"
require_rex rex-half

status=0
failed() { status=1; printf 'rex-half: FAIL %s\n' "$*"; }
passed() { printf 'rex-half: ok   %s\n' "$*"; }

file=rex/vim_rex.lua
if [[ ! -f $file ]]; then
  echo "rex-half: skip (no $file)"
  exit 0
fi

# 1. Lua syntax ---------------------------------------------------------------
# Distributions ship the versioned names only, so try the usual suspects.
compiled=""
for candidate in luac luac5.4 luac5.3 luac5.1; do
  command -v "$candidate" >/dev/null 2>&1 || continue
  if "$candidate" -p "$file" 2>/tmp/rex-half-lua; then
    passed "lua syntax ($candidate -p)"
    compiled=yes
  else
    cat /tmp/rex-half-lua
    failed "lua syntax ($candidate -p $file)"
    compiled=yes
  fi
  break
done
if [[ -z $compiled ]]; then
  for candidate in lua lua5.4 lua5.3 lua5.1 luajit; do
    command -v "$candidate" >/dev/null 2>&1 || continue
    if "$candidate" -e "assert(loadfile('$file'))" 2>/tmp/rex-half-lua; then
      passed "lua syntax ($candidate loadfile)"
    else
      cat /tmp/rex-half-lua
      failed "lua syntax ($candidate loadfile $file)"
    fi
    compiled=yes
    break
  done
fi
rm -f /tmp/rex-half-lua
[[ -z $compiled ]] && echo "rex-half: skip lua syntax (no luac or lua installed)"


# 2. Rex loads it -------------------------------------------------------------
if ! command -v rex >/dev/null 2>&1; then
  echo "rex-half: skip rex config check (rex CLI not installed)"
else
  config=$(mktemp --suffix=.lua)
  report=$(mktemp)
  cat >"$config" <<LUA
local ok, M = pcall(dofile, '$root/rex/vim_rex.lua')
if not ok then error('vim_rex.lua did not load: ' .. tostring(M)) end

-- everything off: the actions must still be registered
local off_ok, off_err = pcall(M.setup, { focus = false, move = false, resize = false, close = false })
if not off_ok then error('setup(off) failed: ' .. tostring(off_err)) end

-- everything on: the bindings must be made without raising
local on_ok, on_err = pcall(M.setup, {})
if not on_ok then error('setup(on) failed: ' .. tostring(on_err)) end

-- the other policy and a different step
local warn_ok, warn_err = pcall(M.setup, { on_conflict = 'warn', resize_amount = 10, focus_wrap = true })
if not warn_ok then error('setup(warn) failed: ' .. tostring(warn_err)) end

-- the geometry helpers must be pure and not raise
local view = {
  windows = { {
    layers = { {
      layout = {
        rect = { 0, 0, 1, 1 },
        split = {
          split_id = 'split:probe',
          direction = 'horizontal',
          ratio = 0.5,
          before = { rect = { 0, 0, 0.5, 1 }, block_id = 'block:a' },
          after = { rect = { 0.5, 0, 0.5, 1 }, block_id = 'block:b' },
        },
      },
    } },
  } },
}
local split = M._divider(view.windows[1].layers[1].layout, 'block:b', 'horizontal')
if split == nil or split.split_id ~= 'split:probe' then error('_divider did not find the split') end
if M._first_block(split.after) ~= 'block:b' then error('_first_block is wrong') end
if not M._contains(split.before, 'block:a') then error('_contains is wrong') end
LUA

  if rex config check "$config" >"$report" 2>&1; then
    passed "rex config check"
  else
    grep -vE "^(resume rules|  )" "$report" | head -20
    failed "rex config check ($config)"
  fi
  rm -f "$config" "$report"
fi

echo
if ((status == 0)); then
  echo "rex-half: all gating checks passed"
else
  echo "rex-half: FAILED"
fi
exit "$status"
