vim9script
# The event stream from Rex: one long-lived `rex events` job, and the cache the
# statusline reads.
#
# Every line is a session event:
#
#   {"type":"session_event","payload":{"session_id":S,"event":{
#      "type":"block_event","payload":{"block_id":B,"name":"program_status_changed",
#        "payload":{"id":"","record":{...},"reason":"report"}}}}}
#
# Block events (program_status_changed, process_changed, title_changed) carry
# their own name inside; session events (session_view_changed, block_closed,
# window_closed, session_destroyed) do not. Measured against Rex 1.0.1.

import autoload 'rex/cap.vim'
import autoload 'rex/cli.vim'
import autoload 'rex/ctx.vim'
import autoload 'rex/log.vim'

# Block id -> {state, app, msg, kind} from program_status_changed.
var statuses: dict<dict<any>> = {}
# Block id -> the program in the foreground, from process_changed.
var programs: dict<string> = {}
# Block id -> title, from title_changed.
var titles: dict<string> = {}

var job: job = null_job
var layout_timer: number = -1
var announced_exit: bool = false

export def Running(): bool
  return job_status(job) ==# 'run'
enddef

export def Start()
  if Running() || !ctx.InRex()
    return
  endif
  if empty(exepath(cli.Bin()))
    return
  endif
  var argv = cli.Argv(['events', '-s', ctx.Block(), '--json'])
  try
    job = job_start(argv, {
      mode: 'nl',
      stoponexit: 'term',
      out_cb: (ch: channel, line: string) => Dispatch(line),
      exit_cb: (j: job, code: number) => Exited(code),
    })
  catch
    log.Warn(printf('the Rex event stream did not start: %s', v:exception))
  endtry
enddef

export def Stop()
  if Running()
    job_stop(job)
  endif
  job = null_job
enddef

export def Reset()
  statuses = {}
  programs = {}
  titles = {}
  announced_exit = false
  if layout_timer != -1
    timer_stop(layout_timer)
    layout_timer = -1
  endif
enddef

# One line off the stream. Returns true when it changed something this plugin
# caches, so tests can feed the parser directly.
export def Dispatch(line: string): bool
  var text = trim(line)
  if empty(text) || text[0] != '{'
    return false
  endif
  var message = ctx.Decode(text)
  if empty(message)
    return false
  endif
  var payload = get(message, 'payload', {})
  if type(payload) != v:t_dict
    return false
  endif
  var event: dict<any> = get(payload, 'event', {})
  if type(event) != v:t_dict
    return false
  endif
  var name = EventName(event)
  var body: dict<any> = get(event, 'payload', {})
  var changed = false

  if name ==# 'program_status_changed'
    changed = ApplyStatus(body)
  elseif name ==# 'process_changed'
    changed = ApplyProgram(body)
  elseif name ==# 'title_changed'
    changed = ApplyTitle(body)
  elseif name ==# 'session_view_changed'
    ScheduleRefresh()
    changed = true
  elseif name ==# 'block_closed' || name ==# 'window_closed'
    changed = Forget(body)
  elseif name ==# 'session_destroyed'
    Reset()
    changed = true
  endif

  Fire('RexEvent')
  if changed
    Fire('RexStatusChanged')
  endif
  return changed
enddef

# A block event carries its own name in the body; a session event is the name.
def EventName(event: dict<any>): string
  if get(event, 'type', '') ==# 'block_event'
    var body: dict<any> = get(event, 'payload', {})
    var name = get(body, 'name', '')
    return type(name) == v:t_string ? name : ''
  endif
  return get(event, 'type', '')
enddef

def ApplyStatus(body: dict<any>): bool
  var block = get(body, 'block_id', '')
  if empty(block)
    return false
  endif
  var record = get(body, 'payload', {})
  if type(record) != v:t_dict
    return Forget(body)
  endif
  var inner: dict<any> = get(record, 'record', {})
  if empty(inner)
    return Forget(body)
  endif
  if !has_key(statuses, block)
    statuses[block] = {}
  endif
  statuses[block] = {
    state: get(inner, 'state', ''),
    app: get(inner, 'app', ''),
    msg: get(inner, 'msg', ''),
    kind: get(inner, 'kind', ''),
  }
  return true
enddef

def ApplyProgram(body: dict<any>): bool
  var block = get(body, 'block_id', '')
  if empty(block)
    return false
  endif
  var inner: dict<any> = get(body, 'payload', {})
  var foreground: dict<any> = get(inner, 'foreground', {})
  var name = get(foreground, 'name', '')
  if type(name) != v:t_string
    return false
  endif
  programs[block] = name
  return true
enddef

def ApplyTitle(body: dict<any>): bool
  var block = get(body, 'block_id', '')
  if empty(block)
    return false
  endif
  var inner: dict<any> = get(body, 'payload', {})
  var title = get(inner, 'title', '')
  if type(title) != v:t_string
    return false
  endif
  titles[block] = title
  return true
enddef

def Forget(body: dict<any>): bool
  var block = get(body, 'block_id', '')
  if empty(block)
    return false
  endif
  var changed = has_key(statuses, block) || has_key(programs, block) || has_key(titles, block)
  if has_key(statuses, block)
    remove(statuses, block)
  endif
  if has_key(programs, block)
    remove(programs, block)
  endif
  if has_key(titles, block)
    remove(titles, block)
  endif
  return changed
enddef

# Layout changes come in bursts during a resize; one refresh after the burst is
# enough. Without timers the refresh happens immediately.
def ScheduleRefresh()
  if !cap.Get().timers
    ctx.Refresh()
    return
  endif
  if layout_timer != -1
    timer_stop(layout_timer)
  endif
  layout_timer = timer_start(100, (_) => RefreshLayout())
enddef

def RefreshLayout(_timer: number = -1)
  layout_timer = -1
  ctx.Refresh(AfterRefresh)
enddef

def AfterRefresh(_view: dict<any>)
  Fire('RexLayoutChanged')
enddef

# Only fire when something is listening: an unhandled User event would land in
# the message area on every single event.
def Fire(name: string)
  if exists('#User#' .. name)
    execute 'doautocmd <nomodeline> User ' .. name
  endif
enddef

def Exited(code: number)
  job = null_job
  if announced_exit
    return
  endif
  announced_exit = true
  log.Warn(printf('the Rex event stream stopped (exit %d); statuses will go stale', code))
enddef

# The cache ------------------------------------------------------------

export def Status(block: string): dict<any>
  return get(statuses, block, {})
enddef

export def Statuses(): dict<dict<any>>
  return copy(statuses)
enddef

export def Program(block: string): string
  return get(programs, block, '')
enddef

export def Title(block: string): string
  return get(titles, block, '')
enddef

# The statusline form: one bracket per block that is not idle, named by its
# title or the program running in it. Our own block is left out: Rex already
# shows what Vim is doing.
export def Statusline(): string
  var parts: list<string> = []
  for [block, record] in items(statuses)
    if block ==# ctx.Block()
      continue
    endif
    var state = get(record, 'state', '')
    if empty(state) || state ==# 'idle' || state ==# 'clear'
      continue
    endif
    var name = Name(block)
    add(parts, name .. ':' .. state)
  endfor
  return empty(parts) ? '' : ' ' .. join(parts, ' ') .. ' '
enddef

# A title is the user's own name for the pane, the record's app is what the
# program calls itself, and the foreground name is only a fallback: a script
# that reports status is often just "sleep" by the time we see it.
def Name(block: string): string
  var title = get(titles, block, '')
  if !empty(title)
    return title
  endif
  var record = get(statuses, block, {})
  var app = get(record, 'app', '')
  if type(app) == v:t_string && !empty(app)
    return app
  endif
  var program = get(programs, block, '')
  if !empty(program)
    return program
  endif
  return strpart(block, len('block:'))
enddef
