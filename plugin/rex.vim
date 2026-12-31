vim9script
# vim-rex — Vim 9 inside Rex.
#
# This file defines commands, mappings and <Plug> targets only; everything else
# lives in autoload/rex/. The conflict probe runs before anything is defined:
# if another plugin owns one of our names, we define nothing and say why.

if exists('g:loaded_vim_rex')
  finish
endif

import autoload 'rex/agent.vim'
import autoload 'rex/cap.vim'
import autoload 'rex/cli.vim'
import autoload 'rex/comments.vim'
import autoload 'rex/ctx.vim'
import autoload 'rex/doctor.vim'
import autoload 'rex/events.vim'
import autoload 'rex/gate.vim'
import autoload 'rex/log.vim'
import autoload 'rex/nav.vim'
import autoload 'rex/pane.vim'
import autoload 'rex/status.vim'

g:rex_version = cap.version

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
command! -nargs=* -complete=custom,StatusComplete -bar RexStatus StatusCmd(<q-args>)
command! -bar RexInfo Info()
command! -nargs=? -complete=custom,LogComplete -bar RexLog LogCmd(<q-args>)

command! -nargs=1 -complete=custom,NavComplete -bar RexFocus nav.Focus(<q-args>)
command! -nargs=1 -complete=custom,NavComplete -bar RexResize nav.Resize(<q-args>)
command! -nargs=1 -complete=custom,NavComplete -bar RexSwap nav.Swap(<q-args>)
command! -bar RexClose nav.Close()
command! -bar RexBack nav.Back()
command! -nargs=* -bang -bar RexSplit pane.Split(<q-args>, <bang>0)
command! -nargs=+ -bar RexRun pane.Run(<q-args>)
command! -bar RexTerm pane.Term()
command! -nargs=? -complete=custom,NavComplete -bar RexCapture pane.Capture(<q-args>)
command! -bar RexFloat pane.Float()
command! -nargs=? -bar RexLabel pane.Label(<q-args>)

command! -nargs=? -complete=file -bar RexTarget agent.Target(<q-args>)
command! -nargs=+ -bang -bar RexSend agent.Send(<q-args>, <bang>0)
command! -range -bang -bar RexRef agent.Ref(<line1>, <line2>, <bang>0)
command! -range -bang -bar RexSnippet agent.Snippet(<line1>, <line2>, <bang>0)
command! -range -nargs=? -bar RexComment comments.Add(<q-args>, <line1>, <line2>)
command! -bar RexComments comments.Open()
command! -bang -bar RexCommentsSend comments.Send(<bang>0)
command! -bar RexZoom nav.Zoom()
command! -bar RexFocusLeft nav.Focus('left')
command! -bar RexFocusDown nav.Focus('down')
command! -bar RexFocusUp nav.Focus('up')
command! -bar RexFocusRight nav.Focus('right')
command! -bar RexResizeLeft nav.Resize('left')
command! -bar RexResizeDown nav.Resize('down')
command! -bar RexResizeUp nav.Resize('up')
command! -bar RexResizeRight nav.Resize('right')

for direction in ['left', 'down', 'up', 'right']
  execute printf('nnoremap <silent> <Plug>(rex-nav-%s) <ScriptCmd>nav.Focus("%s")<CR>', direction, direction)
  execute printf('nnoremap <silent> <Plug>(rex-resize-%s) <ScriptCmd>nav.Resize("%s")<CR>', direction, direction)
  execute printf('nnoremap <silent> <Plug>(rex-swap-%s) <ScriptCmd>nav.Swap("%s")<CR>', direction, direction)
endfor
nnoremap <silent> <Plug>(rex-close) <ScriptCmd>nav.Close()<CR>
nnoremap <silent> <Plug>(rex-back) <ScriptCmd>nav.Back()<CR>
nnoremap <silent> <Plug>(rex-target) <ScriptCmd>agent.Target('')<CR>
nnoremap <silent> <Plug>(rex-ref) <ScriptCmd>agent.Ref(line('.'), line('.'), false)<CR>
nnoremap <silent> <Plug>(rex-snippet) <ScriptCmd>agent.Snippet(line('.'), line('.'), false)<CR>
xnoremap <silent> <Plug>(rex-ref) <ScriptCmd>agent.Ref(line("'<"), line("'>"), false)<CR>
xnoremap <silent> <Plug>(rex-snippet) <ScriptCmd>agent.Snippet(line("'<"), line("'>"), false)<CR>
nnoremap <silent> <Plug>(rex-comment) <ScriptCmd>comments.Add('', line('.'), line('.'))<CR>
xnoremap <silent> <Plug>(rex-comment) <ScriptCmd>comments.Add('', line("'<"), line("'>"))<CR>
nnoremap <silent> <Plug>(rex-comments) <ScriptCmd>comments.Open()<CR>
nnoremap <silent> <Plug>(rex-zoom) <ScriptCmd>nav.Zoom()<CR>
nnoremap <silent> <Plug>(rex-split) <ScriptCmd>pane.Split('', false)<CR>
nnoremap <silent> <Plug>(rex-capture) <ScriptCmd>pane.Capture('')<CR>
nnoremap <silent> <Plug>(rex-float) <ScriptCmd>pane.Float()<CR>

# Opt-in: the keys vim-rex-navigator uses, so a migration is one setting.
if get(g:, 'rex_default_maps', 0)
  for [direction, suffix] in [['left', 'Left'], ['down', 'Down'], ['up', 'Up'], ['right', 'Right']]
    execute printf('nmap <silent> <M-T-%s> <Plug>(rex-nav-%s)', suffix, direction)
    execute printf('nmap <silent> <C-M-T-%s> <Plug>(rex-resize-%s)', suffix, direction)
    execute printf('nmap <silent> <S-M-T-%s> <Plug>(rex-swap-%s)', suffix, direction)
  endfor
  nmap <silent> <M-T-w> <Plug>(rex-close)
  nmap <silent> <M-T-z> <Plug>(rex-zoom)
endif

# Reports are only interesting inside a Rex pane, and the autocmds cost nothing
# when they do not fire, so install them once here.
if ctx.InRex()
  status.Enable()
  status.Report('idle')
  events.Start()
endif

def StatusCmd(args: string)
  var words = split(args)
  if empty(words)
    echomsg 'vim-rex: ' .. status.Describe()
    return
  endif
  var state = words[0]
  if state ==# 'clear'
    status.Clear()
    echomsg 'vim-rex: status cleared'
    return
  endif
  if index(status.States(), state) < 0
    echomsg printf('vim-rex: not a state: %s (use %s)', string(state),
      join(status.States(), ', '))
    return
  endif
  var reported = status.Report(state, join(words[1 :], ' '))
  if !reported
    echomsg printf('vim-rex: status %s was not sent to Rex (see :RexLog and :RexDoctor)', state)
  endif
enddef

def StatusComplete(_lead: string, _cmdline: string, _cursor: number): list<string>
  return status.States()
enddef

def NavComplete(_lead: string, _cmdline: string, _cursor: number): list<string>
  return ['left', 'down', 'up', 'right']
enddef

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
