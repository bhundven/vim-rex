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
  lines += KeymapLines()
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

def KeymapLines(): list<string>
  var client = ctx.Client()
  if empty(client)
    return []
  endif
  # Reading a client's keymap is not a client action: it works with Remote
  # Control off. Writing one, or `rex -C CLIENT do`, would not.
  var args = ['-C', client.id, 'api', 'call', 'client.keymap', '{}']
  var result: cli.Result = cli.RunSync(args)
  if !result.Ok()
    return ['client keymap: unavailable (' .. FirstLine(result.err, result.code) .. ')']
  endif
  var answer = ctx.Decode(result.out)
  var bindings = Entries(answer, 'bindings')
  var actions = Entries(answer, 'actions')
  var diagnostics = Entries(answer, 'diagnostics')
  var from_half = 0
  for binding in bindings
    var source = get(ctx.Dict(binding), 'source', '')
    if type(source) == v:t_string && source =~# 'vim_rex'
      from_half += 1
    endif
  endfor
  var half_actions = 0
  for action in actions
    var name = get(ctx.Dict(action), 'name', '')
    if type(name) == v:t_string && name =~# '^vim_rex_'
      half_actions += 1
    endif
  endfor
  var parts = [Count(len(bindings), 'binding')]
  if from_half > 0
    add(parts, printf('%d from vim_rex.lua', from_half))
  endif
  add(parts, Count(len(actions), 'action'))
  add(parts, Count(len(diagnostics), 'diagnostic'))
  var line = 'client keymap: ' .. join(parts, ', ')
  if half_actions == 0
    line ..= '; the Rex half is not loaded (see :help rex-nav)'
  endif
  return [line]
enddef

def Entries(answer: dict<any>, key: string): list<any>
  var value = get(answer, key, [])
  return type(value) == v:t_list ? value : []
enddef

# "1 binding", "3 bindings".
def Count(n: number, word: string): string
  return printf('%d %s%s', n, word, n == 1 ? '' : 's')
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
