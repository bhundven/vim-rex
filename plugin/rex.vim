vim9script

import autoload 'rex/cli.vim'

if exists('g:loaded_vim_rex')
  finish
endif
g:loaded_vim_rex = 1

command! RexInfo RexInfo()
command! -nargs=* RexLog RexLog(<q-args>)

nnoremap <silent> <Plug>(rex-nav-left) <ScriptCmd>RexInfo()<CR>

def RexInfo()
  var r = cli.Run(['whoami', '--json'])
  echo r.code
enddef

def RexLog(args: string)
  echo args
enddef
