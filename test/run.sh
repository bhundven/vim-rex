#!/usr/bin/env bash
# Run the unit tests and show the report.
#
#   test/run.sh             run everything
#   test/run.sh --help      show this text
#
# The Vim script alone is fine on a terminal; this wrapper also works where
# stdout is a pipe, which is every CI runner.
set -uo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root" || exit 2

for arg in "$@"; do
  case "$arg" in
    -h | --help)
      sed -n '2,9p' "${BASH_SOURCE[0]}"
      exit 0
      ;;
    *)
      echo "run: unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

command -v vim >/dev/null 2>&1 || {
  echo "run: skip (vim not installed)"
  exit 2
}

report=$(mktemp)
err=$(mktemp)
trap 'rm -f "$report" "$err"' EXIT

# The unit suite declares it needs no Rex, so do not leak this shell's Rex
# environment into it: with $REX_BLOCK set, capability probes see a pane that
# the tests assert is absent.
rex_env=(env -u REX_BLOCK -u REX_SERVER -u REX_CLIENT)

VIM_REX_TEST_REPORT=$report "${rex_env[@]}" vim -u NONE -N -es -S test/run.vim </dev/null 2>"$err"
status=$?

# A script that fails to compile never reaches the report and says nothing on
# stderr; one verbose run is enough to name the file and line.
if [[ ! -s $report ]]; then
  VIM_REX_TEST_REPORT=$report "${rex_env[@]}" vim -u NONE -N -es -V1 -S test/run.vim \
    </dev/null >/dev/null 2>"$err"
fi

if [[ -s $report ]]; then
  cat "$report"
fi

# Vim writes load and compile errors to stderr, and a script that fails to
# compile never reaches the report: say so instead of exiting silently.
if [[ -s $err ]] || [[ ! -s $report ]]; then
  [[ -s $report ]] && echo
  echo "run: vim exited $status" >&2
  if [[ -s $err ]]; then
    sed 's/^/  /' "$err" | tail -20 >&2
  else
    echo "  and wrote no report and no error; this should not happen" >&2
  fi
fi
exit "$status"
