vim9script
# Headless unit test runner: vim -u NONE -N -es -S test/run.vim
#
# Runs every test/unit/*.vim in a clean Vim with the repository on
# 'runtimepath'. No Rex, no app, no network: unit tests inject the pieces that
# would talk to Rex. Set $VIM_REX_TEST_REPORT to also keep the report.

var here = fnamemodify(resolve(expand('<sfile>:p')), ':h')
var root = fnamemodify(here, ':h')

execute 'set runtimepath^=' .. fnameescape(root)
execute 'set runtimepath^=' .. fnameescape(here)

import autoload 'rex_test.vim' as t

var files = sort(globpath(here .. '/unit', '*.vim', true, true))
if len(files) == 0
  writefile(['no unit tests found in ' .. here .. '/unit'], '/dev/stdout')
endif
for file in files
  execute 'source ' .. fnameescape(file)
endfor

var lines = t.Report()
if !empty($VIM_REX_TEST_REPORT)
  # A caller (test/run.sh, CI) shows the report itself, which is the only thing
  # that works when stdout is not a terminal.
  writefile(lines, $VIM_REX_TEST_REPORT)
else
  # `:echo` is invisible in silent Ex mode; a one-shot cat is not.
  var report = tempname()
  writefile(lines, report)
  execute 'silent !cat ' .. shellescape(report)
  delete(report)
endif

execute 'cquit ' .. (t.Failed() > 0 ? 1 : 0)
