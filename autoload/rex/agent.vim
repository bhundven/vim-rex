vim9script
# The agent bridge: find the coding agent in a Rex pane, and hand it context.
#
# Discovery is measured, not guessed. Rex reports the foreground process as
# {name, argv0, script}, and node-based agents look like this:
#
#   pi        {name: "node", argv0: "pi"}          and program status app=pi
#   opencode  {name: "opencode.exe", argv0: "opencode"}   and no status at all
#
# So the label is the first of script, argv0 and name, and the program status
# `app` is a second opinion. Anything in g:rex_agents counts as an agent.

import autoload 'rex/cap.vim'
import autoload 'rex/cli.vim'
import autoload 'rex/ctx.vim'
import autoload 'rex/events.vim'
import autoload 'rex/log.vim'

const default_agents: list<string> = ['pi', 'opencode', 'claude', 'codex',
  'gemini', 'omp', 'amp', 'aider', 'crush', 'copilot', 'cursor-agent']

var pinned: string = ''
var chosen: string = ''
# Discovery in flight: {cb, blocks, pending, seen}.
var discovery: dict<any> = {}

export def Agents(): list<string>
  var configured = get(g:, 'rex_agents', default_agents)
  if type(configured) != v:t_list
    return copy(default_agents)
  endif
  var names: list<string> = []
  var items: list<any> = configured
  for item in items
    # string() would quote a string; only convert what is not one.
    var name: string = type(item) == v:t_string ? item : string(item)
    add(names, tolower(name))
  endfor
  return names
enddef

# The label Rex gives a foreground process: script, else argv0, else name,
# without a directory or a .exe suffix.
export def Label(process: dict<any>): string
  if type(process) != v:t_dict
    return ''
  endif
  for key in ['script', 'argv0', 'name']
    var value = get(process, key, '')
    if type(value) != v:t_string || empty(value)
      continue
    endif
    var name = tolower(fnamemodify(value, ':t'))
    # a login shell shows as "-bash", and Windows as "opencode.exe"
    name = substitute(name, '^[-]', '', '')
    name = substitute(name, '\.exe$', '', '')
    if !empty(name)
      return name
    endif
  endfor
  return ''
enddef

export def IsAgent(label: string, app: string): bool
  var agents = Agents()
  for name in [tolower(label), tolower(app)]
    if empty(name)
      continue
    endif
    if index(agents, name) >= 0
      return true
    endif
  endfor
  return false
enddef

# Text builders ---------------------------------------------------------

# The path as the agent's shell would see it: relative to the working directory
# when the file is under it, else with ~.
export def Path(): string
  var name = expand('%:p')
  if empty(name)
    return expand('%')
  endif
  var short = fnamemodify(name, ':~:.')
  return empty(short) ? name : short
enddef

export def RefText(path: string, first: number, last: number): string
  if first == last
    return printf('%s:%d', path, first)
  endif
  return printf('%s:%d-%d', path, first, last)
enddef

export def SnippetText(path: string, first: number, last: number,
  lines: list<string>, filetype: string): string
  var fence = '```'
  var opener = empty(filetype) ? fence : fence .. filetype
  return printf("%s %s\n%s\n%s", opener, RefText(path, first, last),
    join(lines, "\n"), fence)
enddef

# The target ------------------------------------------------------------

export def Pinned(): string
  return pinned
enddef

export def Chosen(): string
  return chosen
enddef

# Pin, unpin, or say who would get the next message.
export def Target(argument: string)
  var wanted = trim(argument)
  if wanted ==# 'clear'
    pinned = ''
    chosen = ''
    Notify('agent target cleared')
    return
  endif
  if empty(wanted)
    Discover((candidates: list<dict<any>>) => ShowTarget(candidates))
    return
  endif
  # A full block id needs no discovery, and pinning it must be usable in the
  # next command: the send that follows an :RexTarget in a script or a mapping
  # would otherwise race the scan.
  if wanted =~# '^block:'
    pinned = wanted
    chosen = wanted
    Notify(printf('target is %s', Short(pinned)))
    return
  endif
  Scan((blocks: list<dict<any>>) => PinFrom(blocks, wanted))
enddef

def ShowTarget(candidates: list<dict<any>>)
  if empty(candidates)
    Warn('no agent pane found: start one, or name a block with :RexTarget {block}')
    return
  endif
  var lines: list<string> = []
  for candidate in candidates
    var marker = candidate.block ==# Effective() ? '*' : ' '
    add(lines, printf('%s %s  %s  %s', marker, Short(candidate.block),
      candidate.label, candidate.title))
  endfor
  Notify((empty(pinned) ? 'candidate agents' : 'pinned ' .. Short(pinned))
    .. ': ' .. join(lines, ' | '))
enddef

# Any pane can be a target: an agent is picked automatically, but :RexTarget can
# pin a shell or anything else too. Agent panes win when both match.
def PinFrom(blocks: list<dict<any>>, wanted: string)
  var matches: list<dict<any>> = []
  for candidate in blocks
    if candidate.block ==# wanted || BlockMatches(candidate, wanted)
      add(matches, candidate)
    endif
  endfor
  if empty(matches)
    Warn(printf('no pane matches %s', string(wanted)))
    return
  endif
  sort(matches, (a, b) => a.is_agent == b.is_agent ? 0 : a.is_agent ? -1 : 1)
  pinned = matches[0].block
  chosen = matches[0].block
  Notify(printf('target is %s (%s)', Short(pinned), matches[0].label))
enddef

def BlockMatches(candidate: dict<any>, wanted: string): bool
  var block = candidate.block
  var short = Short(block)
  var title = get(candidate, 'title', '')
  var label = get(candidate, 'label', '')
  if block ==# wanted || short ==# wanted || title ==# wanted
    return true
  endif
  if !empty(label) && label ==# tolower(wanted)
    return true
  endif
  return strpart(short, 0, len(wanted)) ==# wanted
enddef

# "block:01a2bf4d-72fb-..." is unreadable; the last 8 characters are enough.
export def Short(block: string): string
  if strpart(block, 0, 6) ==# 'block:'
    return strpart(block, 6)
  endif
  return block
enddef

# Every block in the session, with what it runs:
# {block, label, app, title, same_window, is_agent}.
export def Scan(Cb: func(list<dict<any>>))
  if !ctx.InRex()
    Cb([])
    return
  endif
  discovery = {cb: Cb, blocks: [], found: {}, pending: 0}
  EnsureSession(() => AskView())
enddef

# The agent panes only, which is what automatic choice and :RexTarget (without
# an argument) work from.
export def Discover(Cb: func(list<dict<any>>))
  Scan((blocks: list<dict<any>>) => DeliverAgents(blocks, Cb))
enddef

def DeliverAgents(blocks: list<dict<any>>, Cb: func(list<dict<any>>))
  var agents: list<dict<any>> = []
  for candidate in blocks
    if get(candidate, 'is_agent', false)
      add(agents, candidate)
    endif
  endfor
  Cb(agents)
enddef

def AskView()
  cli.Run(['api', 'call', '-s', ctx.Block(), 'session.view'],
    (r: cli.Result) => ViewArrived(r))
enddef

def ViewArrived(r: cli.Result)
  if !r.Ok()
    log.Fail(cli.Argv(['api', 'call', 'session.view']), r.code, r.err)
    Finish()
    return
  endif
  var view = ctx.Decode(r.out)
  var blocks = BlocksOf(view)
  discovery.blocks = blocks
  discovery.pending = len(blocks) * 2
  if discovery.pending == 0
    Finish()
    return
  endif
  for block in blocks
    AskProcess(block)
    AskStatus(block)
  endfor
enddef

def BlocksOf(view: dict<any>): list<string>
  var blocks: list<string> = []
  for window in get(view, 'windows', [])
    for layer in get(window, 'layers', [])
      for block in get(layer, 'blocks', [])
        var id = get(block, 'block_id', '')
        if type(id) == v:t_string && !empty(id)
          add(blocks, id)
          discovery.found[id] = {
            block: id,
            label: '',
            app: '',
            title: get(block, 'label', ''),
            same_window: ContainsOurs(window),
          }
        endif
      endfor
    endfor
  endfor
  return blocks
enddef

def ContainsOurs(window: dict<any>): bool
  for layer in get(window, 'layers', [])
    for block in get(layer, 'blocks', [])
      if get(block, 'block_id', '') ==# ctx.Block()
        return true
      endif
    endfor
  endfor
  return false
enddef

def AskProcess(block: string)
  var args = ['api', 'call', '-s', ctx.Block(), 'com.superlogical.terminal.process',
    json_encode({block_id: block})]
  cli.Run(args, (r: cli.Result) => ProcessArrived(r, block))
enddef

def ProcessArrived(r: cli.Result, block: string)
  var candidate = get(discovery.found, block, {})
  if r.Ok() && !empty(candidate)
    var answer = ctx.Decode(r.out)
    var foreground: dict<any> = get(answer, 'foreground', {})
    candidate.label = Label(foreground)
  endif
  Settle()
enddef

def AskStatus(block: string)
  var args = ['api', 'call', '-s', ctx.Block(), 'com.superlogical.terminal.program_status',
    json_encode({block_id: block})]
  cli.Run(args, (r: cli.Result) => StatusArrived(r, block))
enddef

def StatusArrived(r: cli.Result, block: string)
  var candidate = get(discovery.found, block, {})
  if r.Ok() && !empty(candidate)
    var answer = ctx.Decode(r.out)
    var records = get(answer, 'records', [])
    if type(records) == v:t_list && !empty(records)
      var record: dict<any> = records[0]
      var app = get(record, 'app', '')
      if type(app) == v:t_string
        candidate.app = app
      endif
      var state = get(record, 'state', '')
      if type(state) == v:t_string
        candidate.state = state
      endif
    endif
  endif
  Settle()
enddef

def Settle()
  discovery.pending -= 1
  if discovery.pending <= 0
    Finish()
  endif
enddef

def Finish()
  var Cb = discovery.cb
  var found: list<dict<any>> = []
  for block in discovery.blocks
    var candidate: dict<any> = discovery.found[block]
    candidate.is_agent = IsAgent(candidate.label, candidate.app)
    add(found, candidate)
  endfor
  discovery = {}
  sort(found, (a, b) => Compare(a, b))
  Cb(found)
enddef

def Compare(a: dict<any>, b: dict<any>): number
  if a.same_window != b.same_window
    return a.same_window ? -1 : 1
  endif
  return a.block < b.block ? -1 : a.block > b.block ? 1 : 0
enddef

# Cb gets the block that should receive context: the pinned one, the one we
# used last, or the only agent pane there is. With several, ask.
export def Resolve(Cb: func(string))
  if !empty(pinned)
    Cb(pinned)
    return
  endif
  Discover((candidates: list<dict<any>>) => Picked(candidates, Cb))
enddef

def Picked(candidates: list<dict<any>>, Cb: func(string))
  if empty(candidates)
    chosen = ''
    Cb('')
    return
  endif
  for candidate in candidates
    if candidate.block ==# chosen
      Cb(chosen)
      return
    endif
  endfor
  if len(candidates) == 1
    chosen = candidates[0].block
    Cb(chosen)
    return
  endif
  var picked = Ask(candidates)
  chosen = picked
  Cb(picked)
enddef

def Ask(candidates: list<dict<any>>): string
  var labels: list<string> = []
  for candidate in candidates
    add(labels, printf('%s  %s', candidate.label, Short(candidate.block)))
  endfor
  var index = inputlist(['vim-rex: which agent?'] + mapnew(labels, (i, label) =>
    printf('%d. %s', i + 1, label)))
  if index < 1 || index > len(candidates)
    return ''
  endif
  return candidates[index - 1].block
enddef

def Effective(): string
  return empty(pinned) ? chosen : pinned
enddef

# Sending ---------------------------------------------------------------

# Paste {text} into the target pane, and press Enter when {submit} is set.
export def Send(text: string, submit: bool)
  if empty(text)
    Warn('nothing to send')
    return
  endif
  Resolve((block: string) => DoSend(block, text, submit))
enddef

# Send to a named block, for callers that already know where it goes.
export def SendTo(block: string, text: string, submit: bool)
  DoSend(block, text, submit)
enddef

def DoSend(block: string, text: string, submit: bool)
  if empty(block)
    Warn('no agent pane: start one, or pin it with :RexTarget {block}')
    return
  endif
  var body = text
  if submit
    # Enter is sent as its own key event, so trailing newlines are noise.
    body = substitute(body, '\n\+$', '', '')
  elseif body =~# '\n'
    CheckPaste(block)
  endif
  Paste(block, body, submit)
enddef

def CheckPaste(block: string)
  var args = ['api', 'call', '-s', ctx.Block(), 'com.superlogical.terminal.modes',
    json_encode({block_id: block})]
  cli.Run(args, (r: cli.Result) => PasteModes(r, block))
enddef

# Without bracketed paste a newline in the text is a submit, so a multi-line
# paste can be cut short. Say so once; the paste still happens.
def PasteModes(r: cli.Result, block: string)
  if !r.Ok()
    return
  endif
  var answer = ctx.Decode(r.out)
  for mode in get(answer, 'modes', [])
    if get(mode, 'name', '') ==# 'bracketed_paste' && !get(mode, 'set', false)
      Warn(printf('%s has bracketed paste off: a multi-line paste may submit early',
        Short(block)))
      return
    endif
  endfor
enddef

def Paste(block: string, text: string, submit: bool)
  EnsureSession(() => DoPaste(block, text, submit))
enddef

def DoPaste(block: string, text: string, submit: bool)
  var session = ctx.Session()
  if empty(session)
    Warn('no session id yet: :RexDoctor explains why')
    return
  endif
  var event = {
    session_id: session,
    block_id: block,
    event: {type: 'paste', payload: {text: text}},
  }
  var args = ['api', 'call', '-s', session, 'block.event', json_encode(event)]
  cli.Run(args, (r: cli.Result) => Pasted(r, block, submit, args))
enddef

def Pasted(r: cli.Result, block: string, submit: bool, args: list<string>)
  if !r.Ok()
    log.Fail(cli.Argv(args), r.code, r.err)
    return
  endif
  if !submit
    return
  endif
  SendKey(block, 'enter')
enddef

def SendKey(block: string, key: string)
  var args = ['send-key', '-b', block, key]
  cli.Run(args, (r: cli.Result) => Keyed(r, args))
enddef

def Keyed(r: cli.Result, args: list<string>)
  if !r.Ok()
    log.Fail(cli.Argv(args), r.code, r.err)
  endif
enddef

# The session id is needed to address block.event; the first view call finds it.
export def EnsureSession(Cb: func(): void)
  if !empty(ctx.Session())
    Cb()
    return
  endif
  if !ctx.InRex()
    Cb()
    return
  endif
  PendingSession = Cb
  ctx.Refresh(AfterSession)
enddef

var PendingSession: func(): void = null_function

def AfterSession(_view: dict<any>)
  var Cb = PendingSession
  PendingSession = null_function
  if Cb != null_function
    Cb()
  endif
enddef

# Context from the buffer -----------------------------------------------

export def Ref(first: number, last: number, submit: bool)
  Send(RefText(Path(), first, last), submit)
enddef

export def Snippet(first: number, last: number, submit: bool)
  var lines = getline(first, last)
  Send(SnippetText(Path(), first, last, lines, &filetype), submit)
enddef

# Test seam -------------------------------------------------------------

export def Reset()
  pinned = ''
  chosen = ''
  discovery = {}
  PendingSession = null_function
enddef

def Notify(message: string)
  log.Add('info', message)
  echomsg 'vim-rex: ' .. message
enddef

def Warn(message: string)
  log.Add('warn', message)
  echomsg 'vim-rex: ' .. message
enddef
