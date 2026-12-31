vim9script
# :RexDoctor: one page that says what works, what does not, and why. This is the
# only module besides :RexInfo allowed to call rex synchronously.

import autoload 'rex/cap.vim'
import autoload 'rex/cli.vim'
import autoload 'rex/ctx.vim'
import autoload 'rex/events.vim'
import autoload 'rex/gate.vim'
import autoload 'rex/log.vim'

export def Run()
  for line in Lines()
    echomsg line
  endfor
enddef

export def Lines(): list<string>
  var caps = cap.Get()
  var lines: list<string> = []
  add(lines, printf('vim-rex %s on Vim %s', Version(), caps.version))
  add(lines, 'capabilities: ' .. join(cap.Enabled(caps), ' '))
  for note in cap.Notes(caps)
    add(lines, 'note: ' .. note)
  endfor
  add(lines, RexLine(caps))
  lines += PaneLines()
  add(lines, ClientLine())
  add(lines, EventLine())
  lines += ConflictLines()
  add(lines, 'settings: ' .. Settings())
  return lines
enddef

export def Version(): string
  return cap.version
enddef

def RexLine(caps: dict<any>): string
  if !caps.rex
    return printf('rex: not found (g:rex_bin = %s)', cap.RexBin())
  endif
  var result: cli.Result = cli.RunSync(['version'])
  if !result.Ok()
    return printf('rex: %s failed (%s)', cap.RexBin(), FirstLine(result.err, result.code))
  endif
  return printf('rex: %s (%s)', cap.RexBin(), get(split(result.out, "\n", true), 0, ''))
enddef

def PaneLines(): list<string>
  if !ctx.InRex()
    return ['pane: not inside a Rex pane (REX_BLOCK is unset)']
  endif
  var lines = ['pane: ' .. ctx.Block()]
  var view = ctx.View()
  if empty(view)
    add(lines, 'session: unavailable (session.view failed, see :RexLog)')
  else
    add(lines, printf('session: %s (%s)', ctx.Session(), get(view, 'label', 'unnamed')))
    add(lines, 'window: ' .. ctx.ActiveWindow())
  endif
  return lines
enddef

def ClientLine(): string
  var client = ctx.Client()
  if empty(client)
    return 'client: no Rex app attached, server API only'
  endif
  return printf('client: %s %s on %s (%s)', client.name, client.version,
    client.platform, client.label)
enddef

def EventLine(): string
  if !ctx.InRex()
    return 'events: not in a pane'
  endif
  return printf('events: %s', events.Running() ? 'running' : 'stopped')
enddef

def ConflictLines(): list<string>
  var clashes = gate.Clashes()
  if empty(clashes)
    return ['conflicts: none']
  endif
  var lines: list<string> = []
  for clash in clashes
    var source = clash.source == '' ? '' : ' [' .. clash.source .. ']'
    add(lines, printf('conflict: %s %s%s%s', clash.kind, clash.name, source,
      clash.hard ? '' : ' (overlap, not a clash)'))
  endfor
  return lines
enddef

def Settings(): string
  var parts: list<string> = []
  for name in ['rex_bin', 'rex_args', 'rex_debug', 'rex_default_maps',
    'rex_status_report']
    if exists('g:' .. name)
      add(parts, printf('g:%s=%s', name, string(g:[name])))
    endif
  endfor
  add(parts, 'g:vim_rex_conflict_policy=' .. gate.Policy())
  return join(parts, ' ')
enddef

def FirstLine(text: string, code: number): string
  var line = trim(get(split(text, "\n", true), 0, ''))
  return line == '' ? printf('exit %d', code) : line
enddef
