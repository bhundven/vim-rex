vim9script
# vim-rex — Vim 9 inside Rex.
#
# This file defines commands, mappings and <Plug> targets only; everything else
# lives in autoload/rex/. The conflict probe runs before anything is defined:
# if another plugin owns one of our names, we define nothing and say why.

if exists('g:loaded_vim_rex')
  finish
endif

import autoload 'rex/cap.vim'
import autoload 'rex/cli.vim'
import autoload 'rex/ctx.vim'
import autoload 'rex/doctor.vim'
import autoload 'rex/gate.vim'
import autoload 'rex/log.vim'

g:rex_version = '0.1.0' # x-release-please-version

if v:version < 901
  g:loaded_vim_rex = 1
  echoerr printf('vim-rex needs Vim 9.1 or newer, this is %s', cap.VimVersion())
  finish
endif

if !gate.Allowed()
  # Not a permanent condition: fixing the clash, or setting
  # g:vim_rex_conflict_policy = 'warn', and reloading will get us in.
  echoerr 'vim-rex: not loaded, ' .. gate.Refusal()
    .. ' (see :messages; g:vim_rex_conflict holds the details)'
  finish
endif

g:loaded_vim_rex = 1

var caps = cap.Get()

if !caps.unix
  echoerr 'vim-rex: not loaded, this platform has no unix sockets for Rex'
  finish
endif

for note in cap.Notes(caps)
  log.Once('info', note)
endfor

command! -bar RexDoctor doctor.Run()
command! -bar RexInfo Info()
command! -nargs=? -complete=custom,LogComplete -bar RexLog LogCmd(<q-args>)

def Info()
  var caps_now = cap.Get()
  var parts = [printf('vim-rex %s', g:rex_version)]
  add(parts, printf('vim %s', caps_now.version))
  add(parts, caps_now.rex ? 'rex found' : 'rex missing')
  if ctx.InRex()
    add(parts, 'pane ' .. ctx.Block())
    add(parts, empty(ctx.Session()) ? 'session unknown (see :RexDoctor)' : 'session ' .. ctx.Session())
  else
    add(parts, 'outside Rex')
  endif
  echomsg join(parts, ', ')
enddef

def LogCmd(args: string)
  var arg = trim(args)
  if arg ==# 'clear'
    log.Clear()
    echomsg 'vim-rex: log cleared'
  elseif arg == ''
    log.Show(20)
  elseif arg =~# '^\d\+$'
    log.Show(str2nr(arg))
  else
    echomsg printf('vim-rex: RexLog takes a count or "clear", not %s', string(arg))
  endif
enddef

def LogComplete(_lead: string, _cmdline: string, _cursor: number): list<string>
  return ['clear']
enddef
