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
trap 'rm -f "$report"' EXIT

VIM_REX_TEST_REPORT=$report vim -u NONE -N -es -S test/run.vim </dev/null
status=$?

if [[ -s $report ]]; then
  cat "$report"
else
  echo "run: no report was written; vim exited $status" >&2
fi
exit "$status"
