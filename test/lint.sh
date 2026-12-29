#!/usr/bin/env bash
# Lint the repository: markdown, Vim9-only purity, shell syntax, client actions,
# and Vim script.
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

# 3. Workflow YAML -----------------------------------------------------------
# A YAML error in .github/workflows leaves the job list empty and the run red
# without a single step, so check it here where the message is readable.
if compgen -G ".github/workflows/*.yml" >/dev/null; then
  if command -v python3 >/dev/null 2>&1 && python3 -c 'import yaml' 2>/dev/null; then
    if python3 - <<'PY'
import glob
import re
import sys

import yaml

failed = False
for path in sorted(glob.glob('.github/workflows/*.yml')):
    try:
        document = yaml.safe_load(open(path))
    except Exception as error:  # noqa: BLE001 - any parse failure is the finding
        print('  ' + path + ': ' + str(error))
        failed = True
        continue
    document = document or {}
    jobs = document.get('jobs') or {}
    if not jobs:
        print('  ' + path + ': no jobs')
        failed = True

    # The repository is public, so anything that runs on a pull request is code
    # an outsider wrote. Three things must never appear in one.
    on = document.get('on') or document.get(True) or {}
    if isinstance(on, dict):
        triggers = set(on)
    elif isinstance(on, list):
        triggers = set(on)
    else:
        triggers = {on}
    text = open(path).read()
    if 'pull_request_target' in triggers:
        print('  ' + path + ': pull_request_target runs fork code with the base'
              ' repository token and secrets; use pull_request')
        failed = True
    if 'pull_request' in triggers and re.search(r'secrets\.', text):
        print('  ' + path + ': a pull_request workflow references secrets,'
              ' which fork pull requests must never see')
        failed = True
    if re.search(r'^\s*runs-on:.*self-hosted', text, re.M):
        print('  ' + path + ': a self-hosted runner on a public repository lets'
              ' any fork pull request run code on that machine')
        failed = True
sys.exit(1 if failed else 0)
PY
    then
      passed "workflow yaml"
    else
      failed "workflow yaml (see above)"
    fi
  else
    echo "lint: skip workflow yaml (python3 with PyYAML not installed)"
  fi
fi

# 4. Shell syntax ------------------------------------------------------------
# The harnesses are bash and a syntax error there reads as a test failure.
mapfile -t shell_files < <(
  git ls-files -co --exclude-standard -- '*.sh' 2>/dev/null ||
    find . -name '*.sh' -not -path './.git/*'
)
if ((${#shell_files[@]} == 0)); then
  echo "lint: skip shell syntax (no shell scripts)"
else
  shell_bad=""
  for file in "${shell_files[@]}"; do
    if ! message=$(bash -n "$file" 2>&1); then
      shell_bad+="  $file: $(printf '%s' "$message" | head -1)"$'\n'
    fi
  done
  if [[ -n $shell_bad ]]; then
    printf '%s' "$shell_bad"
    failed "shell syntax"
  else
    passed "shell syntax (${#shell_files[@]} scripts)"
  fi
fi

# 5. No client actions in the plugin -----------------------------------------
# Client actions need Remote Control, which is off by default in the app, so
# neither the plugin nor its tests may depend on one: they would pass here and
# fail on a secured machine. Reads are fine (`rex -C C api call client.keymap`
# works with it off); `rex do` and `rex -C` are the writes. Only the doctor may
# look at a client, and only behind ctx.has_client().
if ((${#vim_files[@]} == 0)); then
  echo "lint: skip client actions (no Vim scripts yet)"
else
  client_re="(Run|RunSync)\([[:space:]]*\[[[:space:]]*['\"](do|-C)['\"]|client\.perform"
  hits=$(grep -nE "$client_re" -- "${vim_files[@]}" 2>/dev/null |
    grep -vE '^autoload/rex/doctor\.vim:')
  if [[ -n $hits ]]; then
    printf '%s\n' "$hits" | sed 's/^/  /'
    failed "client actions (needs Remote Control; only doctor.vim may, behind ctx.has_client())"
  else
    passed "no client actions in core paths"
  fi
fi

# 6. Vim compiles it ---------------------------------------------------------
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
