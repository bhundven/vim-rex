vim9script
# Outbound program status: the OSC 7501 records Vim sends to Rex.

import autoload 'rex_test.vim' as t
import autoload 'rex/cap.vim'
import autoload 'rex/log.vim'
import autoload 'rex/status.vim'

t.Suite('status')

var sent: list<string> = []

def Sink(payload: string)
  add(sent, payload)
enddef

def WithRex()
  sent = []
  $REX_BLOCK = 'block:left'
  g:RexOscSink = Sink
  g:rex_status_report = 1
  status.Reset()
enddef

def Done()
  $REX_BLOCK = ''
  if exists('g:RexOscSink')
    unlet g:RexOscSink
  endif
  if exists('g:rex_status_report')
    unlet g:rex_status_report
  endif
  if exists('g:rex_status_interval')
    unlet g:rex_status_interval
  endif
  status.Reset()
enddef

def InRex(Fn: func(): void)
  WithRex()
  try
    Fn()
  finally
    Done()
  endtry
enddef

# Base64 ---------------------------------------------------------------

def Base64Vectors()
  t.Eq('', status.Base64(''), 'empty text')
  t.Eq('aGk', status.Base64('hi'), 'two bytes, unpadded')
  t.Eq('aGVsbG8', status.Base64('hello'), 'five bytes, unpadded')
  t.Eq('bWFu', status.Base64('man'), 'no padding for three bytes')
  t.Eq('Zm9vYmFy', status.Base64('foobar'))
  # RFC 4648 examples
  t.Eq('Zg', status.Base64('f'))
  t.Eq('Zm8', status.Base64('fo'))
  t.Eq('Zm9v', status.Base64('foo'))
enddef

def Base64HandlesUtf8AndNewlines()
  # 'héllo' is 6 bytes in UTF-8, whatever this Vim's 'encoding' is.
  t.Eq('aMOpbGxv', status.Base64('héllo'), 'codepoints are encoded as UTF-8')
  t.Eq([104, 195, 169, 108, 108, 111], status.Utf8Bytes('héllo'), 'the bytes')
  t.Eq([240, 159, 153, 130], status.Utf8Bytes('🙂'), 'a four-byte character')
  t.NotMatch('\n', status.Base64("one\ntwo"), 'newlines are flattened')
  t.Eq(status.Base64('one two'), status.Base64("one\ntwo"),
    'a newline is encoded as a space, so the sequence stays on one line')
enddef

# Payload --------------------------------------------------------------

def PayloadIsTheProtocol()
  t.Eq("\e]7501;state=working:app=vim\e\\", status.Payload('working'),
    'the minimal record')
  t.Eq("\e]7501;state=working:app=vim:msg=aGVsbG8\e\\",
    status.Payload('working', 'hello'), 'msg is base64')
  t.Eq("\e]7501;state=blocked:app=vim:kind=question\e\\",
    status.Payload('blocked', '', 'question'), 'kind comes before msg')
  t.Eq("\e]7501;state=done:app=vim:kind=question:msg=aGVsbG8\e\\",
    status.Payload('done', 'hello', 'question'), 'all fields in order')
  t.Eq("\e]7501;state=clear:app=vim\e\\", status.Payload('clear'), 'clear')
  t.Eq('', status.Payload('confused'), 'an unknown state is not reported')
enddef

def EnabledNeedsAllOfIt()
  var caps = cap.Probe()
  caps.echoraw = true
  $REX_BLOCK = 'block:left'
  g:rex_status_report = 1
  t.True(status.Enabled(caps), 'inside Rex with echoraw and the setting on')
  g:rex_status_report = 0
  t.False(status.Enabled(caps), 'g:rex_status_report = 0 turns it off')
  g:rex_status_report = 1
  caps.echoraw = false
  t.False(status.Enabled(caps), 'no echoraw() means no reporting')
  caps.echoraw = true
  caps.gui = true
  t.False(status.Enabled(caps), 'GUI Vim escapes go nowhere')
  caps.gui = false
  $REX_BLOCK = ''
  t.False(status.Enabled(caps), 'outside a Rex pane there is nobody to tell')
  unlet g:rex_status_report
enddef

# Reporting ------------------------------------------------------------

def ReportSendsOneRecord()
  InRex(() => {
    t.True(status.Report('working', 'make'), 'the first report is sent')
    t.Eq(1, len(sent))
    t.Eq("\e]7501;state=working:app=vim:msg=bWFrZQ\e\\", sent[0])
    t.Eq('working', status.Current().state)
    t.Eq('make', status.Current().msg)
  })
enddef

def IdenticalReportsAreSentOnce()
  InRex(() => {
    t.True(status.Report('working', 'make'))
    t.False(status.Report('working', 'make'), 'the same record is not repeated')
    t.Eq(1, len(sent))
  })
enddef

def StateChangesAlwaysGoOut()
  InRex(() => {
    t.True(status.Report('working', 'make'))
    t.True(status.Report('done', 'make: done'), 'a new state is immediate')
    t.True(status.Report('error', 'make: 2 errors'), 'even straight after')
    t.Eq(3, len(sent))
  })
enddef

def ThrottleHoldsAStateDown()
  InRex(() => {
    g:rex_status_interval = 60000
    t.True(status.Report('working', 'one'))
    t.False(status.Report('working', 'two'), 'the same state inside the interval is dropped')
    t.Eq(1, len(sent))
    unlet g:rex_status_interval
  })
enddef

def NothingIsSentOutsideRex()
  sent = []
  $REX_BLOCK = ''
  g:RexOscSink = Sink
  status.Reset()
  t.False(status.Report('working', 'make'), 'no pane, no report')
  t.Eq([], sent)
  t.Eq('working', status.Current().state, 'but the state is remembered')
  Done()
enddef

def ClearForgotEverything()
  InRex(() => {
    status.Report('working', 'make')
    status.Clear()
    t.Eq(2, len(sent), 'clear is a record too')
    t.Eq("\e]7501;state=clear:app=vim\e\\", sent[1])
    t.Eq({}, status.Current(), 'nothing is remembered after clear')
  })
enddef

def DescribeReadsWell()
  InRex(() => {
    t.Match('no status reported', status.Describe())
    status.Report('blocked', 'waiting for a key', 'question')
    t.Match('^blocked kind=question waiting for a key', status.Describe())
  })
enddef

# Autocmd handlers -----------------------------------------------------

def QuickFixPostCountsErrors()
  InRex(() => {
    setqflist([
      {filename: 'a.c', lnum: 1, type: 'E', text: 'boom'},
      {filename: 'a.c', lnum: 2, type: 'W', text: 'careful'},
      {filename: 'a.c', lnum: 3, type: 'E', text: 'boom again'},
    ])
    status.OnQuickFixPost('make')
    t.Eq('error', status.Current().state)
    t.Eq('make: 2 errors', status.Current().msg, 'warnings are not errors')

    setqflist([{filename: 'a.c', lnum: 2, type: 'W', text: 'careful'}])
    status.OnQuickFixPost('make')
    t.Eq('done', status.Current().state, 'warnings alone are not an error')
    t.Eq('make: done', status.Current().msg)

    # gcc-style output leaves the entries untyped.
    setqflist([{filename: 'a.c', lnum: 4, text: 'implicit declaration'}])
    status.OnQuickFixPost('lmake')
    t.Eq('error', status.Current().state, 'an untyped entry is a problem')
    t.Eq('lmake: 1 error', status.Current().msg, 'one, singular')

    status.OnQuickFixPre('make')
    t.Eq('working', status.Current().state)
    t.Eq('make', status.Current().msg)
    setqflist([])
  })
enddef

def OtherQuickFixCommandsAreIgnored()
  InRex(() => {
    setqflist([{filename: 'a.c', lnum: 1, text: 'a match'}])
    status.OnQuickFixPre('grep')
    status.OnQuickFixPost('grep')
    t.Eq({}, status.Current(), 'a search is not a build')
    t.Eq([], sent, 'nothing at all is reported')
    setqflist([])
  })
enddef

def HitEnterIsBlocked()
  InRex(() => {
    status.OnBlocked()
    t.Eq('blocked', status.Current().state)
    t.Eq('question', status.Current().kind)
    status.OnUnblocked()
    t.Eq('idle', status.Current().state)
  })
enddef

def LeaveClears()
  InRex(() => {
    status.Report('working', 'make')
    status.OnLeave()
    t.Eq("\e]7501;state=clear:app=vim\e\\", sent[-1])
  })
enddef

# Autocmds -------------------------------------------------------------

def EnableInstallsOneGroup()
  status.Enable()
  t.True(exists('#vim_rex'), 'the vim_rex augroup is created')
  var lines = execute('autocmd vim_rex')
  for pattern in ['QuickFixCmdPre', 'QuickFixCmdPost', 'ModeChanged', 'VimLeavePre']
    t.Match(pattern, lines, pattern .. ' is installed')
  endfor
  status.Disable()
  t.False(exists('#vim_rex'), 'Disable() removes the group')
enddef

t.Test('status: base64 vectors', Base64Vectors)
t.Test('status: base64 handles UTF-8 and newlines', Base64HandlesUtf8AndNewlines)
t.Test('status: the payload is the protocol', PayloadIsTheProtocol)
t.Test('status: reporting needs a pane, echoraw and the setting', EnabledNeedsAllOfIt)
t.Test('status: a report sends one record', ReportSendsOneRecord)
t.Test('status: identical reports are sent once', IdenticalReportsAreSentOnce)
t.Test('status: state changes are immediate', StateChangesAlwaysGoOut)
t.Test('status: the throttle holds one state down', ThrottleHoldsAStateDown)
t.Test('status: nothing is sent outside Rex', NothingIsSentOutsideRex)
t.Test('status: clear forgets the record', ClearForgotEverything)
t.Test('status: Describe() reads well', DescribeReadsWell)
t.Test('status: quickfix errors are counted', QuickFixPostCountsErrors)
t.Test('status: searches are not builds', OtherQuickFixCommandsAreIgnored)
t.Test('status: hit-enter is blocked', HitEnterIsBlocked)
t.Test('status: VimLeave clears', LeaveClears)
t.Test('status: Enable() installs one augroup', EnableInstallsOneGroup)
