vim9script
# The :RexLog ring buffer, and the one place that turns a failure into a single
# user-visible message. Nothing here blocks or talks to Rex.

const capacity: number = 200
var entries: list<dict<any>> = []
var announced: dict<bool> = {}

export def Add(level: string, message: string)
  add(entries, {level: level, message: message, time: strftime('%H:%M:%S')})
  if len(entries) > capacity
    remove(entries, 0)
  endif
  if get(g:, 'rex_debug', 0)
    echomsg printf('vim-rex %s: %s', level, message)
  endif
enddef

export def Info(message: string)
  Add('info', message)
enddef

export def Warn(message: string)
  Add('warn', message)
enddef

export def Error(message: string)
  Add('error', message)
enddef

# One :echomsg per distinct message for the life of the session. This is how
# degradations stay quiet: probed once, mentioned once.
export def Once(level: string, message: string)
  if has_key(announced, message)
    return
  endif
  announced[message] = true
  echomsg 'vim-rex: ' .. message
  Add(level, message)
enddef

# A failed Rex invocation: one :echomsg with the failing command and the first
# line of stderr, plus a log entry. Never a multi-line dump.
export def Fail(argv: list<string>, code: number, err: string)
  var detail = trim(get(split(err, "\n", true), 0, ''))
  if detail == ''
    detail = printf('exit %d', code)
  endif
  var line = printf('%s: %s', join(argv, ' '), detail)
  echomsg 'vim-rex: ' .. line
  Add('error', line)
enddef

export def Count(): number
  return len(entries)
enddef

# The last {count} entries, oldest first, formatted for a message window.
export def Lines(count: number): list<string>
  return mapnew(Slice(count), (_, e) =>
    printf('%s %-5s %s', e.time, e.level, e.message))
enddef

export def Show(count: number)
  var lines = Lines(count)
  if empty(lines)
    echomsg 'vim-rex: log is empty'
    return
  endif
  for line in lines
    echomsg line
  endfor
enddef

export def Clear()
  entries = []
enddef

# Test seam: forget entries and the messages already announced.
export def Reset()
  entries = []
  announced = {}
enddef

def Slice(count: number): list<dict<any>>
  var start = len(entries) - count
  return start <= 0 ? copy(entries) : entries[start :]
enddef
