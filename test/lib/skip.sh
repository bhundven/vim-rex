#!/usr/bin/env bash
# Skip policy for the suites that need Rex.
#
# A suite that cannot run because rex is missing exits 0, so a bare runner stays
# green. That is right for a hosted CI runner with no Rex, and wrong anywhere
# rex is supposed to be present, because then "green" cannot be told apart from
# "never ran". Set VIM_REX_REQUIRE_REX=1 in those places and the same condition
# fails instead.
#
#   source test/lib/skip.sh
#   require_rex nav
#
# Call it before the suite's own guards, so a required dependency is checked
# once and reported with the suite's name.

# The Rex this repository targets is Superlogical's (a session/terminal server
# with an `api:` revision), not the unrelated tools that share the name: the
# Perl RexOps framework is packaged as `rex` on Debian/Ubuntu, so an apt
# install satisfies `command -v rex` while being the wrong program entirely.
rex_is_ours() {
  rex version 2>/dev/null | grep -q '^api: revision [0-9]'
}

require_rex() {
  local name=${1:-suite} reason
  if ! command -v rex >/dev/null 2>&1; then
    [[ ${VIM_REX_REQUIRE_REX:-0} == 1 ]] || return 0
    printf '%s: FAIL cannot run (VIM_REX_REQUIRE_REX=1): the rex CLI is not installed\n' "$name" >&2
    exit 1
  fi
  # A different `rex` on PATH is a broken environment, never a skip: the
  # suites would drive the wrong binary and fail somewhere unrelated.
  if ! rex_is_ours; then
    printf '%s: FAIL this is not the Rex this plugin targets (%s).\n' \
      "$name" "$(command -v rex)" >&2
    printf '%s: expected Superlogical Rex with an "api: revision" line; got: %s\n' \
      "$name" "$(rex version 2>&1 | head -1)" >&2
    printf '%s: the Perl RexOps framework and the Go/Rust tools of the same name are different programs.\n' "$name" >&2
    exit 1
  fi
  [[ ${VIM_REX_REQUIRE_REX:-0} == 1 ]] || return 0
  if ! rex api call session.list >/dev/null 2>&1; then
    reason="no Rex server reachable at ${REX_SERVER:-the default socket}"
    printf '%s: FAIL cannot run (VIM_REX_REQUIRE_REX=1): %s\n' "$name" "$reason" >&2
    exit 1
  fi
}
