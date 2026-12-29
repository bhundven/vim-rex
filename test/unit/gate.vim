vim9script
# The startup conflict probe: probe first, then load or stop.

import autoload 'rex_test.vim' as t
import autoload 'rex/gate.vim'
import autoload 'rex/log.vim'

t.Suite('gate')

const here = fnamemodify(resolve(expand('<sfile>:p')), ':h')

def Clean()
  gate.Reset()
  log.Reset()
  for name in ['Rex', 'RexInfo', 'RexLog', 'RexDoctor']
    if exists(':' .. name) == 2
      execute 'delcommand ' .. name
    endif
  endfor
  for name in ['<Plug>(rex-nav-left)']
    for mode in ['n', 'x']
      if !empty(maparg(name, mode))
        execute mode .. 'unmap ' .. name
      endif
    endfor
  endfor
  if exists('#vim_rex')
    execute 'autocmd! vim_rex'
    execute 'augroup! vim_rex'
  endif
  for variable in ['g:loaded_rex', 'g:loaded_vim_rex_navigator',
        'g:loaded_rex_navigator', 'g:loaded_rex_nvim', 'g:vim_rex_conflict']
    if exists(variable)
      execute 'unlet ' .. variable
    endif
  endfor
  if exists('g:vim_rex_conflict_policy')
    unlet g:vim_rex_conflict_policy
  endif
  if exists('*rex#statusline')
    execute 'delfunction rex#statusline'
  endif
enddef

def CleanEnvironmentLoads()
  Clean()
  t.True(gate.Allowed(), 'a clean Vim loads')
  t.Eq([], gate.Clashes(), 'nothing is reported')
  t.False(exists('g:vim_rex_conflict'), 'no conflict variable is left behind')
enddef

def ForeignGuardAborts()
  Clean()
  g:loaded_rex = 1
  t.False(gate.Allowed(), 'another plugin with our old guard stops the load')
  t.Match('g:loaded_rex', gate.Refusal(), 'the reason names the guard')
  t.True(exists('g:vim_rex_conflict'), 'the clash is left for inspection')
  t.Eq(1, len(g:vim_rex_conflict), 'one clash is reported')
  t.Eq('guard', g:vim_rex_conflict[0].kind)
  log.Reset()
  Clean()
enddef

def ForeignCommandAborts()
  Clean()
  execute 'command! -nargs=* RexInfo echo 1'
  t.False(gate.Allowed(), 'an existing command stops the load')
  t.Match(':RexInfo', gate.Refusal(), 'the reason names the command')
  t.Match('gate.vim', gate.Refusal(), 'the reason carries the source')
  log.Reset()
  Clean()
enddef

# Another plugin's autoload namespace: Vim requires rex#functions to live in
# autoload/rex.vim, so the fixture is a throwaway runtimepath.
def ForeignFunctionAborts()
  Clean()
  var dir = tempname()
  mkdir(dir .. '/autoload', 'p')
  writefile(['function! rex#statusline()', '  return ""', 'endfunction'],
    dir .. '/autoload/rex.vim')
  var saved = &runtimepath
  execute 'set runtimepath^=' .. fnameescape(dir)
  execute 'source ' .. fnameescape(dir .. '/autoload/rex.vim')
  t.True(exists('*rex#statusline'), 'the fixture defined the foreign function')
  t.False(gate.Allowed(), 'an existing autoload function stops the load')
  t.Match('rex#statusline', gate.Refusal())
  execute 'delfunction rex#statusline'
  &runtimepath = saved
  delete(dir, 'rf')
  log.Reset()
  Clean()
enddef

def ForeignPlugMapAborts()
  Clean()
  execute 'nnoremap <silent> <Plug>(rex-nav-left) :echo 1<CR>'
  t.False(gate.Allowed(), 'an existing <Plug> mapping stops the load')
  t.Match('<Plug>(rex-nav-left)', gate.Refusal())
  log.Reset()
  Clean()
enddef

def ForeignAugroupAborts()
  Clean()
  execute 'augroup vim_rex'
  execute 'augroup END'
  t.False(gate.Allowed(), 'someone else owning our augroup stops the load')
  t.Match('vim_rex', gate.Refusal())
  log.Reset()
  Clean()
enddef

def WarnPolicyLoadsAnyway()
  Clean()
  g:vim_rex_conflict_policy = 'warn'
  g:loaded_rex = 1
  t.True(gate.Allowed(), 'policy warn loads over a hard clash')
  t.Eq(1, log.Count(), 'the warning is logged')
  t.Match('loading over .*g:loaded_rex', log.Lines(1)[0], 'the warning names the clash')
  log.Reset()
  Clean()
enddef

def IgnorePolicyLoadsQuietly()
  Clean()
  g:vim_rex_conflict_policy = 'ignore'
  g:loaded_rex = 1
  t.True(gate.Allowed(), 'policy ignore loads over a hard clash')
  t.Eq('info', log.Lines(1)[0] =~# 'info' ? 'info' : log.Lines(1)[0],
    'policy ignore only records the clash')
  log.Reset()
  Clean()
enddef

def UnknownPolicyIsAbort()
  Clean()
  g:vim_rex_conflict_policy = 'yolo'
  t.Eq('abort', gate.Policy(), 'an unknown policy falls back to abort')
  g:vim_rex_conflict_policy = 42
  t.Eq('abort', gate.Policy(), 'a non-string policy falls back to abort')
  Clean()
enddef

def OverlapWarnsOnce()
  Clean()
  g:loaded_vim_rex_navigator = 1
  t.True(gate.Allowed(), 'another navigation plugin does not stop the load')
  t.Eq(1, log.Count(), 'the overlap is noted')
  t.Match('pankrashin/vim-rex-navigator', log.Lines(1)[0])
  t.Eq(1, len(gate.Clashes()), 'the overlap is reported to the doctor')
  t.False(gate.Clashes()[0].hard, 'an overlap is not a clash')
  gate.Reset()
  t.True(gate.Allowed(), 'the second load still succeeds')
  t.Eq(1, log.Count(), 'the overlap is not announced twice')
  t.Eq(1, len(gate.Clashes()), 'the overlap is still reported')
  log.Reset()
  Clean()
enddef

t.Test('gate: a clean Vim loads', CleanEnvironmentLoads)
t.Test('gate: another plugin guard aborts', ForeignGuardAborts)
t.Test('gate: an existing command aborts', ForeignCommandAborts)
t.Test('gate: an existing autoload function aborts', ForeignFunctionAborts)
t.Test('gate: an existing <Plug> map aborts', ForeignPlugMapAborts)
t.Test('gate: an existing augroup aborts', ForeignAugroupAborts)
t.Test('gate: policy warn loads over a clash', WarnPolicyLoadsAnyway)
t.Test('gate: policy ignore loads quietly', IgnorePolicyLoadsQuietly)
t.Test('gate: an unknown policy is abort', UnknownPolicyIsAbort)
t.Test('gate: an overlap warns once', OverlapWarnsOnce)
