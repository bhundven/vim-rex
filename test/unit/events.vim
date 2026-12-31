vim9script
# The event stream: parsing what Rex sends, and the cache the statusline reads.

import autoload 'rex_test.vim' as t
import autoload 'rex/events.vim'

t.Suite('events')

const status_line = '{"type":"session_event","payload":{"session_id":"session:abc",'
  .. '"event":{"type":"block_event","payload":{"block_id":"block:pi",'
  .. '"creator_name":"com.superlogical.terminal","name":"program_status_changed",'
  .. '"payload":{"id":"","record":{"state":"working","app":"pi","effective_app":"pi",'
  .. '"msg":"reading the tests"},"reason":"report"}}}}}'

const cleared_line = '{"type":"session_event","payload":{"session_id":"session:abc",'
  .. '"event":{"type":"block_event","payload":{"block_id":"block:pi",'
  .. '"name":"program_status_changed","payload":{"id":"","reason":"clear"}}}}}'

const process_line = '{"type":"session_event","payload":{"session_id":"session:abc",'
  .. '"event":{"type":"block_event","payload":{"block_id":"block:pi",'
  .. '"name":"process_changed","payload":{"foreground":{"name":"pi","pid":42}}}}}}'

const title_line = '{"type":"session_event","payload":{"session_id":"session:abc",'
  .. '"event":{"type":"block_event","payload":{"block_id":"block:pi",'
  .. '"name":"title_changed","payload":{"title":"agent"}}}}}'

const view_line = '{"type":"session_event","payload":{"session_id":"session:abc",'
  .. '"event":{"type":"session_view_changed","payload":{"revision":7}}}}'

const closed_line = '{"type":"session_event","payload":{"session_id":"session:abc",'
  .. '"event":{"type":"block_closed","payload":{"block_id":"block:pi"}}}}'

const destroyed_line = '{"type":"session_event","payload":{"session_id":"session:abc",'
  .. '"event":{"type":"session_destroyed","payload":{}}}}'

def Start()
  events.Reset()
  $REX_BLOCK = 'block:vim'
enddef

def Stop()
  events.Reset()
  $REX_BLOCK = ''
enddef

def Run(Fn: func(): void)
  Start()
  try
    Fn()
  finally
    Stop()
  endtry
enddef

def StatusIsCached()
  Run(() => {
    t.True(events.Dispatch(status_line), 'a status event changes the cache')
    var record = events.Status('block:pi')
    t.Eq('working', record.state)
    t.Eq('pi', record.app)
    t.Eq('reading the tests', record.msg)
    t.Eq(1, len(events.Statuses()), 'one block is tracked')
  })
enddef

def ClearRemovesTheRecord()
  Run(() => {
    events.Dispatch(status_line)
    t.True(events.Dispatch(cleared_line), 'a clear event is a change')
    t.Eq({}, events.Status('block:pi'), 'the record is gone')
  })
enddef

def ProcessAndTitleAreCached()
  Run(() => {
    events.Dispatch(process_line)
    events.Dispatch(title_line)
    t.Eq('pi', events.Program('block:pi'))
    t.Eq('agent', events.Title('block:pi'))
  })
enddef

def TheForegroundNameIsOnlyAFallback()
  Run(() => {
    events.Dispatch(process_line)
    var record = substitute(status_line, '"app":"pi"', '"app":""', '')
    events.Dispatch(record)
    t.Match('^ pi:working $', events.Statusline(),
      'an empty app falls back to the foreground name')
  })
enddef

def NonsenseIsIgnored()
  Run(() => {
    t.False(events.Dispatch(''), 'an empty line')
    t.False(events.Dispatch('not json'), 'a log line')
    t.False(events.Dispatch('[]'), 'a JSON array')
    t.False(events.Dispatch('{"type":"session_event"}'), 'no payload')
    t.False(events.Dispatch('{"type":"other","payload":{"event":{"type":"block_event"}}}'),
      'an event we do not know')
    t.Eq(0, len(events.Statuses()), 'nothing was cached')
  })
enddef

def ClosedBlocksAreForgotten()
  Run(() => {
    events.Dispatch(status_line)
    events.Dispatch(process_line)
    t.True(events.Dispatch(closed_line), 'closing the block changes the cache')
    t.Eq({}, events.Status('block:pi'))
    t.Eq('', events.Program('block:pi'))
  })
enddef

def DestroyedSessionEmptiesEverything()
  Run(() => {
    events.Dispatch(status_line)
    events.Dispatch(view_line)
    t.True(events.Dispatch(destroyed_line))
    t.Eq({}, events.Statuses())
  })
enddef

def StatuslineShowsOtherBlocks()
  Run(() => {
    events.Dispatch(status_line)
    t.Match('pi:working', events.Statusline(),
      'the app in the record names the pane')
    events.Dispatch(title_line)
    t.Match('agent:working', events.Statusline(),
      'a title beats the app name')
    # our own block is left out: Rex already shows what Vim is doing
    var ours = substitute(status_line, 'block:pi', 'block:vim', 'g')
    events.Dispatch(ours)
    t.NotMatch('vim:working', events.Statusline())
  })
enddef

def IdleAndEmptyStatesAreQuiet()
  Run(() => {
    events.Dispatch(substitute(status_line, '"state":"working"', '"state":"idle"', ''))
    t.Eq('', events.Statusline(), 'idle is not worth statusline space')
  })
enddef

def FallbackNameIsTheBlockSuffix()
  Run(() => {
    # without a title or a program, the block id is shortened, not printed whole
    events.Reset()
    var nameless = substitute(substitute(status_line, 'block:pi', 'block:01a2bf4d-72fb', 'g'),
      '"app":"pi"', '"app":""', '')
    events.Dispatch(nameless)
    t.Match('01a2bf4d-72fb:working', events.Statusline(),
      'with no title, app or process, the block id is the name')
  })
enddef

def RunningIsFalseWithoutAStream()
  Run(() => {
    t.False(events.Running(), 'no stream before Start()')
    events.Stop()
    t.False(events.Running())
  })
enddef

def StartNeedsAPane()
  var saved = $REX_BLOCK
  $REX_BLOCK = ''
  events.Reset()
  events.Start()
  t.False(events.Running(), 'outside Rex there is nothing to listen to')
  $REX_BLOCK = saved
enddef

t.Test('events: program status is cached', StatusIsCached)
t.Test('events: a clear event removes the record', ClearRemovesTheRecord)
t.Test('events: process and title are cached', ProcessAndTitleAreCached)
t.Test('events: the foreground name is only a fallback', TheForegroundNameIsOnlyAFallback)
# An explicit JSON null is `v:null`, and newer Vims reject assigning that to a
# dict<any> with E1012 (measured on 9.2.1611 — 9.1.0016 and early 9.2 accept it,
# so only the newest Vim catches a regression here).
def NullPayloadsAreIgnored()
  Run(() => {
    var lines = [
      '{"type":"session_event","payload":{"session_id":"s","event":{"type":"x","payload":null}}}',
      '{"type":"session_event","payload":{"session_id":"s","event":null}}',
      '{"type":"session_event","payload":{"session_id":"s","event":{"type":"block_event","payload":{"name":"process_changed","payload":null}}}}',
    ]
    for line in lines
      t.False(events.Dispatch(line), 'a null payload is not a change')
    endfor
  })
enddef

t.Test('events: nonsense is ignored', NonsenseIsIgnored)
t.Test('events: null payloads are ignored', NullPayloadsAreIgnored)
t.Test('events: closed blocks are forgotten', ClosedBlocksAreForgotten)
t.Test('events: a destroyed session empties everything', DestroyedSessionEmptiesEverything)
t.Test('events: the statusline names other blocks', StatuslineShowsOtherBlocks)
t.Test('events: idle is quiet', IdleAndEmptyStatesAreQuiet)
t.Test('events: the fallback name is the block id', FallbackNameIsTheBlockSuffix)
t.Test('events: Running() is false without a stream', RunningIsFalseWithoutAStream)
t.Test('events: Start() needs a pane', StartNeedsAPane)
