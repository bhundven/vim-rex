vim9script
# Native lint for Vim script: source every file in a clean Vim and fail on any
# error. Vim is the authority for Vim9script: it compiles every :def body, which
# a language server that only reads the script cannot do.
#
# Usage: vim -u NONE -N -es -S test/lint-vim.vim
#
# Set $VIM_REX_LINT_ROOT to check another tree (tests use this).
# Set $VIM_REX_LINT_REPORT to write the result lines to a file instead of stderr.
# Exits non-zero on failures and reports every file it could not source.

var scriptdir = fnamemodify(resolve(expand('<sfile>:p')), ':h')
var root = scriptdir ==# '' ? getcwd() : fnamemodify(scriptdir, ':h')
if !empty($VIM_REX_LINT_ROOT) && isdirectory($VIM_REX_LINT_ROOT)
  root = resolve($VIM_REX_LINT_ROOT)
endif

# Our autoload files must be reachable for `import autoload 'rex/...'` to work.
execute 'set runtimepath^=' .. fnameescape(root)

def Discover(dir: string): list<string>
  if isdirectory(dir .. '/.git')
    var tracked = systemlist('git -C ' .. shellescape(dir)
      .. ' ls-files -co --exclude-standard "*.vim"')
    if v:shell_error == 0
      return filter(tracked, (_, f) => f !~# '^test/' && f !~# '^scripts/')
    endif
  endif
  # Fallback for a plain directory: everything but test/ and scripts/.
  var found: list<string> = []
  for name in globpath(dir, '**/*.vim', true, true)
    var rel = substitute(name, '^' .. escape(dir, '\/.*$^~[]') .. '/', '', '')
    if rel !~# '^test/' && rel !~# '^scripts/'
      add(found, rel)
    endif
  endfor
  return found
enddef

# Scripts Vim has already sourced or imported. Sourcing one of these again
# would redefine its exported items (E1041), so Fails() skips them.
def Loaded(): dict<bool>
  var loaded: dict<bool> = {}
  for line in split(execute('scriptnames'), "\n")
    var path = matchstr(line, '^\s*\d\+:\s*\zs.\+$')
    if !empty(path)
      loaded[fnamemodify(resolve(expand(path)), ':p')] = true
    endif
  endfor
  return loaded
enddef

def Fails(targets: list<string>, dir: string): list<string>
  var failures: list<string> = []
  var loaded = Loaded()
  for rel in targets
    var path = dir .. '/' .. rel
    if !filereadable(path)
      add(failures, rel .. ': missing')
      continue
    endif
    if has_key(loaded, fnamemodify(resolve(path), ':p'))
      continue
    endif
    var before = len(split(execute('messages'), "\n"))
    try
      execute 'source ' .. fnameescape(path)
    catch
      add(failures, rel .. ': ' .. v:exception)
      continue
    endtry
    loaded = Loaded()
    # Errors that do not throw still land in the message history.
    var history = execute('messages')
    for line in split(history, "\n")[before :]
      if line =~# '^E\d\+:'
        add(failures, rel .. ': ' .. line)
      endif
    endfor
  endfor
  return failures
enddef

var files = Discover(root)
if len(files) == 0
  echomsg 'lint-vim: no Vim scripts to check in ' .. root
  qall!
endif

# Entry points first: plugin/*.vim imports the modules, which compiles them and
# marks them loaded, so the loop below does not source those a second time.
var entries = filter(copy(files), (_, f) => f !~# '^autoload/')
var modules = filter(copy(files), (_, f) => f =~# '^autoload/')
files = entries + modules

var report = empty($VIM_REX_LINT_REPORT) ? '/dev/stderr' : $VIM_REX_LINT_REPORT
var failures = Fails(files, root)
if len(failures) > 0
  # `:echomsg` is invisible in silent Ex mode; write where CI can read it.
  writefile(mapnew(failures, (_, f) => 'lint-vim: ' .. f), report)
  cquit!
endif

writefile([printf('lint-vim: %d file(s) OK', len(files))], report)
qall!
