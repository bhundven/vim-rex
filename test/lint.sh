#!/usr/bin/env bash
# Lint the repository: markdown, Vim9-only purity, and Vim script.
#
#   test/lint.sh            run everything; the Vim9 compiler check gates
#   test/lint.sh --help     show this text
#
# Exit status is 0 when everything that gates passed. Missing optional tools
# (markdownlint-cli2, vim) are reported and skipped so a bare CI image can
# still run the parts it has.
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
      echo "lint: unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

status=0
failed() { status=1; printf 'lint: FAIL %s\n' "$*"; }
passed() { printf 'lint: ok   %s\n' "$*"; }

# 1. Markdown ----------------------------------------------------------------
if command -v markdownlint-cli2 >/dev/null 2>&1; then
  if markdownlint-cli2 >/dev/null 2>&1; then
    passed "markdown"
  else
    markdownlint-cli2 || true
    failed "markdown (run: markdownlint-cli2)"
  fi
else
  echo "lint: skip markdown (markdownlint-cli2 not installed)"
fi

# 2. Vim9script only ---------------------------------------------------------
# The plugin does not support Neovim and does not embed Lua. Keep it that way.
mapfile -t vim_files < <(
  git ls-files -co --exclude-standard -- '*.vim' 2>/dev/null ||
    find . -name '*.vim' -not -path './.git/*'
)
if ((${#vim_files[@]} == 0)); then
  echo "lint: skip vim9 purity (no Vim scripts yet)"
else
  forbidden='has\(["'\'']nvim["'\'']\)|nvim_[a-z_]+|vim\.(api|cmd|keymap|ui|opt)\b|(^|[^a-z_])require\(|(^|[[:space:]])lua[[:space:]]*<<|:lua[[:space:]]'
  hits=$(grep -nE "$forbidden" -- "${vim_files[@]}" 2>/dev/null)
  if [[ -n $hits ]]; then
    printf '%s\n' "$hits" | sed 's/^/  /'
    failed "vim9 purity (Neovim/Lua constructs in a Vim script)"
  else
    passed "vim9 purity"
  fi
fi

if [[ -d $root/lua ]]; then
  failed "vim9 purity (a top-level lua/ directory means Neovim support)"
fi
if [[ -n $(find "$root" -name '*.nvim' -not -path '*/.git/*' -print -quit 2>/dev/null) ]]; then
  failed "vim9 purity (.nvim entrypoint found)"
fi

# 3. Vim compiles it ---------------------------------------------------------
# The authoritative Vim9 check: Vim itself. It catches syntax errors, type
# errors, bad imports, and errors that Vim reports without throwing.
if ! command -v vim >/dev/null 2>&1; then
  echo "lint: skip vim script (vim not installed)"
else
  # Vim writes screen-clearing noise to stderr in silent Ex mode; the report
  # file is the readable part.
  report=$(mktemp)
  if VIM_REX_LINT_REPORT=$report vim -u NONE -N -es -S test/lint-vim.vim 2>/dev/null; then
    cat "$report"
    passed "vim script"
  else
    cat "$report"
    failed "vim script (see the errors above)"
  fi
  rm -f "$report"
fi

echo
if ((status == 0)); then
  echo "lint: all gating checks passed"
else
  echo "lint: FAILED"
fi
exit "$status"
