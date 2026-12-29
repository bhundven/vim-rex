vim9script
# Report what Vim is doing to Rex with OSC 7501, so the Rex tab, session picker
# and notifications can show it.
#
# The protocol, measured against Rex 1.0.1 (api revision 31):
#
#   ESC ] 7501 ; state=<state> : app=<app> [ : kind=<kind> ] [ : msg=<b64> ] ESC \
#
# `msg` and `title` are unpadded base64 of single-line UTF-8, and records
# replace wholesale: repeating `app` keeps the same record, `state=clear`
# removes it. States are idle, working, done, blocked, error and clear.
#
# Reporting is throttled and deduplicated: the same report is never sent twice,
# and the same state is not repeated inside g:rex_status_interval milliseconds.

import autoload 'rex/cap.vim'
import autoload 'rex/ctx.vim'
import autoload 'rex/log.vim'

const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
const states: list<string> = ['idle', 'working', 'done', 'blocked', 'error', 'clear']
const default_interval = 500

var current: dict<any> = {}
var last_payload: string = ''
var last_sent: float = 0.0

export def States(): list<string>
  return copy(states)
enddef

# Everything that decides whether a report may be sent at all. Kept pure so the
# tests can hand it a table instead of a Vim.
export def Enabled(caps: dict<any>): bool
  if !get(g:, 'rex_status_report', 1)
    return false
  endif
  if !caps.echoraw
    return false
  endif
  if caps.gui
    return false
  endif
  return ctx.InRex()
enddef

export def Interval(): number
  var interval = get(g:, 'rex_status_interval', default_interval)
  if type(interval) == v:t_string
    var text: string = interval
    interval = str2nr(text)
  endif
  if type(interval) != v:t_number
    return default_interval
  endif
  var number: number = interval
  return number < 50 ? 50 : number
enddef

# The OSC 7501 sequence for one record, or "" for a state this plugin cannot
# report.
export def Payload(state: string, msg: string = '', kind: string = '',
  title: string = ''): string
  if index(states, state) < 0
    return ''
  endif
  var parts = ['state=' .. state, 'app=vim']
  if !empty(kind)
    add(parts, 'kind=' .. kind)
  endif
  if !empty(msg)
    add(parts, 'msg=' .. Base64(msg))
  endif
  if !empty(title)
    add(parts, 'title=' .. Base64(title))
  endif
  return "\e]7501;" .. join(parts, ':') .. "\e\\"
enddef

# Report a state. Returns true when something was actually sent; the state is
# remembered either way, so :RexStatus can say what Vim last told Rex.
export def Report(state: string, msg: string = '', kind: string = '',
  title: string = ''): bool
  var payload = Payload(state, msg, kind, title)
  if payload == ''
    log.Warn('not a status Rex knows: ' .. state)
    return false
  endif
  var previous = get(current, 'state', '')
  current = {state: state, msg: msg, kind: kind, title: title, at: localtime()}
  if !Enabled(cap.Get())
    return false
  endif
  if payload ==# last_payload
    return false
  endif
  var now = Now()
  if previous ==# state && last_sent > 0.0 && (now - last_sent) * 1000.0 < Interval()
    return false
  endif
  Emit(payload)
  last_payload = payload
  last_sent = now
  if get(g:, 'rex_debug', 0)
    log.Info(printf('status %s %s', state, msg))
  endif
  return true
enddef

export def Clear()
  Report('clear')
  current = {}
  last_payload = ''
  last_sent = 0.0
enddef

export def Current(): dict<any>
  return copy(current)
enddef

export def Describe(): string
  if empty(current)
    return 'no status reported to Rex yet'
  endif
  var state: string = current.state
  var parts = [state]
  if !empty(get(current, 'kind', ''))
    add(parts, 'kind=' .. current.kind)
  endif
  if !empty(get(current, 'msg', ''))
    add(parts, current.msg)
  endif
  if !empty(current.at)
    add(parts, strftime('%H:%M:%S', current.at))
  endif
  return join(parts, ' ')
enddef

# The autocmd handlers, exported so the augroup can call them by name.
# Only builds are worth a working/error state: :grep fills the same list with
# matches, which are not problems.
def IsBuild(cmd: string): bool
  return cmd =~# '^l\?make$'
enddef

export def OnQuickFixPre(cmd: string)
  if !IsBuild(cmd)
    return
  endif
  Report('working', cmd)
enddef

# Errors are the quickfix entries that are not warnings: :make only adds an
# entry when a line said something was wrong, and gcc-style errorformats leave
# entries untyped. v:shell_error is already reset here, so the list is the only
# signal Vim gives us.
export def OnQuickFixPost(cmd: string)
  if !IsBuild(cmd)
    return
  endif
  var entries = getqflist()
  var errors = len(filter(entries, (_, entry) => get(entry, 'type', '') !=# 'W'))
  if errors > 0
    Report('error', printf('%s: %d error%s', cmd, errors, errors == 1 ? '' : 's'))
  else
    Report('done', printf('%s: done', cmd))
  endif
enddef

# The hit-enter prompt is mode "r": Vim is waiting for a key before it shows the
# messages, which is exactly "blocked" from Rex's point of view.
export def OnBlocked()
  Report('blocked', 'waiting for a key', 'question')
enddef

export def OnUnblocked()
  Report('idle')
enddef

export def OnLeave()
  Clear()
enddef

export def Enable()
  Disable()
  execute 'augroup vim_rex'
  execute 'autocmd!'
  execute 'autocmd QuickFixCmdPre * call rex#status#OnQuickFixPre(expand("<amatch>"))'
  execute 'autocmd QuickFixCmdPost * call rex#status#OnQuickFixPost(expand("<amatch>"))'
  execute 'autocmd ModeChanged *:[rR] call rex#status#OnBlocked()'
  execute 'autocmd ModeChanged [rR]:* call rex#status#OnUnblocked()'
  execute 'autocmd VimLeavePre * call rex#status#OnLeave()'
  execute 'augroup END'
enddef

export def Disable()
  if exists('#vim_rex')
    execute 'autocmd! vim_rex'
    execute 'augroup! vim_rex'
  endif
enddef

# Test seam: forget what was reported.
export def Reset()
  current = {}
  last_payload = ''
  last_sent = 0.0
enddef

# Base64 ---------------------------------------------------------------

# Unpadded base64 of the UTF-8 bytes of {text}, newlines flattened to spaces so
# the sequence stays on one line.
export def Base64(text: string): string
  var line = substitute(text, '\n', ' ', 'g')
  var bytes = Utf8Bytes(line)
  var out: list<string> = []
  var i = 0
  while i < len(bytes)
    var b0 = bytes[i]
    var b1 = i + 1 < len(bytes) ? bytes[i + 1] : -1
    var b2 = i + 2 < len(bytes) ? bytes[i + 2] : -1
    add(out, printf('%s%s%s%s',
      Ch(b0 >> 2),
      Ch((and(b0, 3) << 4) + (b1 < 0 ? 0 : b1 >> 4)),
      b1 < 0 ? '' : Ch((and(b1, 15) << 2) + (b2 < 0 ? 0 : b2 >> 6)),
      b2 < 0 ? '' : Ch(and(b2, 63))))
    i += 3
  endwhile
  return join(out, '')
enddef

# UTF-8 bytes of {text}, from its code points: what the terminal expects is
# UTF-8 on the wire, whatever this Vim's 'encoding' happens to be.
export def Utf8Bytes(text: string): list<number>
  var out: list<number> = []
  for cp in str2list(text, 1)
    if cp <= 0x7F
      add(out, cp)
    elseif cp <= 0x7FF
      add(out, 0xC0 + (cp >> 6))
      add(out, 0x80 + and(cp, 0x3F))
    elseif cp <= 0xFFFF
      add(out, 0xE0 + (cp >> 12))
      add(out, 0x80 + and(cp >> 6, 0x3F))
      add(out, 0x80 + and(cp, 0x3F))
    else
      add(out, 0xF0 + (cp >> 18))
      add(out, 0x80 + and(cp >> 12, 0x3F))
      add(out, 0x80 + and(cp >> 6, 0x3F))
      add(out, 0x80 + and(cp, 0x3F))
    endif
  endfor
  return out
enddef

def Ch(value: number): string
  # and() rather than &: Vim9 does not accept the legacy bitwise operators.
  return strpart(alphabet, and(value, 63), 1)
enddef

# Sending --------------------------------------------------------------

def Emit(payload: string)
  if exists('g:RexOscSink')
    var Sink = get(g:, 'RexOscSink', null_function)
    if type(Sink) == v:t_func
      call(Sink, [payload])
      return
    endif
  endif
  echoraw(payload)
enddef

def Now(): float
  return reltimefloat(reltime())
enddef
