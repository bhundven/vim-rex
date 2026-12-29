vim9script
# Panes from Vim: split, run, capture, float and label.
#
# The CLI covers almost all of it (`rex split`, `rex capture`, `rex swap`); what
# is missing (labels, floating) goes through the server API, which is a single
# `rex api call` away. Nothing here blocks: every call goes through cli.Run.

import autoload 'rex/agent.vim'
import autoload 'rex/cli.vim'
import autoload 'rex/ctx.vim'
import autoload 'rex/log.vim'

const capture_buffer = '[rex-capture]'
const float_bounds: list<float> = [0.08, 0.08, 0.84, 0.84]

# The runner: one labelled pane, reused by :RexRun. Set per Vim, not per call.
var runner: string = ''
# The command waiting for the runner pane, when one had to be created.
var pending_command: string = ''

export def RunnerLabel(): string
  var label = get(g:, 'rex_runner_label', 'rex-runner')
  return type(label) == v:t_string && !empty(label) ? label : 'rex-runner'
enddef

export def SplitRatio(): number
  var ratio = get(g:, 'rex_split_ratio', 40)
  if type(ratio) == v:t_string
    var text: string = ratio
    ratio = str2nr(text)
  endif
  if type(ratio) != v:t_number
    return 40
  endif
  var number: number = ratio
  return number < 10 || number > 90 ? 40 : number
enddef

# :RexSplit [command]  -- a pane below ours, or to the right with a bang.
export def Split(command: string, horizontal: bool)
  var args = ['split', '-b', ctx.Block(), '--split=' .. (horizontal ? 'right' : 'below'),
    '--ratio=' .. SplitRatio(), '--json']
  if !empty(command)
    # The command is the one the user typed: one shell, no argv guessing.
    args += ['--', 'sh', '-c', command]
  endif
  cli.Run(args, (r: cli.Result) => SplitDone(r, args))
enddef

def SplitDone(r: cli.Result, args: list<string>)
  if !r.Ok()
    log.Fail(cli.Argv(args), r.code, r.err)
    return
  endif
  var answer = ctx.Decode(r.out)
  for block in get(answer, 'block_ids', [])
    Notify(printf('started %s', Short(string(block))))
  endfor
enddef

# :RexRun {command}  -- in the runner pane, created on first use.
export def Run(command: string)
  if empty(trim(command))
    Warn('nothing to run')
    return
  endif
  pending_command = command
  FindRunner(RunIn)
enddef

# :RexTerm  -- the runner pane itself, without running anything.
export def Term()
  pending_command = ''
  FindRunner(TermIn)
enddef

def RunIn(block: string)
  var command = pending_command
  pending_command = ''
  if empty(block)
    StartRunner(command)
    return
  endif
  runner = block
  Submit(block, command)
enddef

def TermIn(block: string)
  if empty(block)
    StartRunner('')
    return
  endif
  runner = block
  Focus(block)
enddef

# A freshly created shell needs a moment before it reads a line.
def Submit(block: string, command: string)
  if empty(command)
    return
  endif
  var delay = RunnerDelay()
  if delay > 0
    timer_start(delay, (_) => SendLine(block, command))
  else
    SendLine(block, command)
  endif
enddef

def RunnerDelay(): number
  var delay = get(g:, 'rex_runner_delay', 300)
  if type(delay) == v:t_string
    var text: string = delay
    delay = str2nr(text)
  endif
  return type(delay) == v:t_number ? delay : 300
enddef

def SendLine(block: string, text: string)
  agent.SendTo(block, text, true)
enddef

def Focus(block: string)
  var args = ['api', 'call', '-s', ctx.Block(), 'session.focus_block',
    json_encode({block_id: block})]
  cli.Run(args, (r: cli.Result) => Reported(r, args))
enddef

# The runner is found by label, the way a user would name it.
def FindRunner(Cb: func(string))
  var label = RunnerLabel()
  cli.Run(['api', 'call', '-s', ctx.Block(), 'session.view'],
    (r: cli.Result) => RunnerFromView(r, label, Cb))
enddef

def RunnerFromView(r: cli.Result, label: string, Cb: func(string))
  if !r.Ok()
    log.Fail(cli.Argv(['api', 'call', 'session.view']), r.code, r.err)
    StartRunner(pending_command)
    return
  endif
  var view = ctx.Decode(r.out)
  for window in get(view, 'windows', [])
    for layer in get(window, 'layers', [])
      for block in get(layer, 'blocks', [])
        var id: string = get(block, 'block_id', '')
        if get(block, 'label', '') ==# label && !empty(id)
          Cb(id)
          return
        endif
      endfor
    endfor
  endfor
  StartRunner(pending_command)
enddef

# Creating is its own call, so the new block id comes from the answer, never
# from a guess. Nothing here waits.
def StartRunner(command: string)
  var label = RunnerLabel()
  var args = ['split', '-b', ctx.Block(), '--split=below', '--ratio=' .. SplitRatio(),
    '--label=' .. label, '--keep-open', '--json', '--', 'sh']
  cli.Run(args, (r: cli.Result) => RunnerCreated(r, args, command))
enddef

def RunnerCreated(r: cli.Result, args: list<string>, command: string)
  if !r.Ok()
    log.Fail(cli.Argv(args), r.code, r.err)
    Warn('could not start the runner pane')
    return
  endif
  var answer = ctx.Decode(r.out)
  var blocks = get(answer, 'block_ids', [])
  if empty(blocks)
    Warn('the runner pane was created but has no id')
    return
  endif
  var block: string = blocks[0]
  runner = block
  Notify(printf('started the runner pane %s', Short(block)))
  Submit(block, command)
enddef

# :RexCapture [target]  -- the scrollback, in a scratch buffer.
export def Capture(target: string)
  var block = empty(trim(target)) ? ctx.Block() : trim(target)
  if empty(block)
    Warn('nothing to capture: name a pane, or run this inside one')
    return
  endif
  var args = ['capture', '-b', block, '--trim', '--format=text']
  cli.Run(args, (r: cli.Result) => Captured(r, args, block))
enddef

def Captured(r: cli.Result, args: list<string>, block: string)
  if !r.Ok()
    log.Fail(cli.Argv(args), r.code, r.err)
    return
  endif
  var lines = split(r.out, "\n", true)
  var header = ['# captured from ' .. Short(block)]
  Show(capture_buffer, header + lines)
enddef

# :RexFloat  -- out of the layout and into a floating layer.
export def Float()
  var payload = {
    session_id: ctx.Session(),
    block_id: ctx.Block(),
    bounds: float_bounds,
  }
  var args = ['api', 'call', '-s', ctx.Block(), 'session.float_block', json_encode(payload)]
  cli.Run(args, (r: cli.Result) => Reported(r, args))
enddef

# :RexLabel {name}  -- name our own pane.
export def Label(name: string)
  var label = trim(name)
  var block = ctx.Block()
  if empty(block)
    Warn('this Vim is not in a Rex pane')
    return
  endif
  var payload = {session_id: ctx.Session(), block_id: block, label: label}
  var args = ['api', 'call', '-s', block, 'session.set_block_label', json_encode(payload)]
  cli.Run(args, (r: cli.Result) => Labelled(r, args, label))
enddef

def Labelled(r: cli.Result, args: list<string>, label: string)
  if !r.Ok()
    log.Fail(cli.Argv(args), r.code, r.err)
    return
  endif
  Notify(empty(label) ? 'pane label cleared' : 'pane labelled ' .. label)
enddef

# A scratch buffer with fixed lines: one buffer per name, reused.
export def Show(name: string, lines: list<string>)
  var buf = bufnr(name)
  if buf == -1
    execute 'silent noswapfile sbuffer'
    buf = bufnr('%')
    setbufvar(buf, '&buftype', 'nofile')
    setbufvar(buf, '&bufhidden', 'hide')
    setbufvar(buf, '&swapfile', false)
    setbufvar(buf, '&buflisted', false)
    execute 'silent file ' .. fnameescape(name)
  else
    execute 'silent sbuffer ' .. buf
  endif
  setbufvar(buf, '&modifiable', true)
  deletebufline(buf, 1, '$')
  setbufline(buf, 1, lines)
  setbufvar(buf, '&modified', false)
  setbufvar(buf, '&readonly', true)
enddef

export def Buffer(name: string): number
  return bufnr(name)
enddef

# Test seam: forget the runner and anything waiting on one.
export def Reset()
  runner = ''
  pending_command = ''
enddef

export def Short(block: string): string
  return agent.Short(block)
enddef

def Reported(r: cli.Result, args: list<string>)
  if !r.Ok()
    log.Fail(cli.Argv(args), r.code, r.err)
  endif
enddef

def Notify(message: string)
  log.Add('info', message)
  echomsg 'vim-rex: ' .. message
enddef

def Warn(message: string)
  log.Add('warn', message)
  echomsg 'vim-rex: ' .. message
enddef
