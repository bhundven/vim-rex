vim9script
# The :RexLog ring buffer and the single formatting for user-visible failures.

import autoload 'rex_test.vim' as t
import autoload 'rex/log.vim'

t.Suite('log')

def RecordsLevels()
  log.Reset()
  log.Info('one')
  log.Warn('two')
  log.Error('three')
  t.Eq(3, log.Count(), 'every entry is recorded')
  var lines = log.Lines(3)
  t.Match('info  one$', lines[0])
  t.Match('warn  two$', lines[1])
  t.Match('error three$', lines[2])
  t.Match('^\d\d:\d\d:\d\d ', lines[0], 'entries are timestamped')
enddef

def RingBufferIsBounded()
  log.Reset()
  for i in range(1, 250)
    log.Info('entry ' .. i)
  endfor
  t.Eq(200, log.Count(), 'the buffer keeps the newest 200 entries')
  var lines = log.Lines(200)
  t.Match('entry 51$', lines[0], 'the oldest entries are dropped')
  t.Match('entry 250$', lines[-1], 'the newest entry is kept')
enddef

def LinesTakeTheTail()
  log.Reset()
  for i in range(1, 10)
    log.Info('entry ' .. i)
  endfor
  t.Eq(3, len(log.Lines(3)), 'Lines() honours the count')
  t.Match('entry 8$', log.Lines(3)[0])
  t.Eq(10, len(log.Lines(50)), 'asking for more than there is returns everything')
enddef

def OnceAnnouncesOnlyOnce()
  log.Reset()
  log.Once('info', 'not inside a Rex pane')
  log.Once('info', 'not inside a Rex pane')
  log.Once('warn', 'not inside a Rex pane')
  t.Eq(1, log.Count(), 'the message is recorded once')
  t.Match('not inside a Rex pane', log.Lines(1)[0])
enddef

def FailIsOneLine()
  log.Reset()
  log.Fail(['rex', 'focus', 'left'], 2, "session not found\nstack trace line\n")
  t.Eq(1, log.Count(), 'a failure is one entry')
  var line = log.Lines(1)[0]
  t.Match('rex focus left: session not found$', line, 'command and first stderr line')
  t.NotMatch('stack trace', line, 'the rest of stderr is not dumped')
enddef

def FailWithoutStderrShowsTheCode()
  log.Reset()
  log.Fail(['rex', 'zoom'], 3, '')
  t.Match('rex zoom: exit 3$', log.Lines(1)[0])
enddef

def ClearEmptiesTheBuffer()
  log.Reset()
  log.Info('one')
  log.Clear()
  t.Eq(0, log.Count(), 'Clear() drops every entry')
enddef

def DebugEchoDoesNotBreak()
  var saved = get(g:, 'rex_debug', 0)
  g:rex_debug = 1
  log.Reset()
  log.Info('debug on')
  t.Eq(1, log.Count(), 'debug mode still records the entry')
  g:rex_debug = saved
  log.Reset()
enddef

t.Test('log: every level is recorded', RecordsLevels)
t.Test('log: the ring buffer is bounded', RingBufferIsBounded)
t.Test('log: Lines() takes the tail', LinesTakeTheTail)
t.Test('log: Once() announces one message once', OnceAnnouncesOnlyOnce)
t.Test('log: a failure is one line', FailIsOneLine)
t.Test('log: a failure without stderr shows the exit code', FailWithoutStderrShowsTheCode)
t.Test('log: Clear() empties the buffer', ClearEmptiesTheBuffer)
t.Test('log: g:rex_debug echoes without side effects', DebugEchoDoesNotBreak)
