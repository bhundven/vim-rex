vim9script
# :RexDoctor output: what works, what does not, and why.

import autoload 'rex_test.vim' as t
import autoload 'rex/cli.vim'
import autoload 'rex/ctx.vim'
import autoload 'rex/doctor.vim'
import autoload 'rex/log.vim'

t.Suite('doctor')

const view_json = '{"session_id":"session:abc","active_window_id":"window:def","label":"scratch","windows":[]}'
const clients_json = '{"clients":[{"client_id":"client:app","info":{"kind":"app","name":"Rex","label":"Forge","version":"1.0.1","platform":"macos"}}]}'

var fake: dict<any> = {out: '', code: 0}

# A named function, not a lambda: Vim 9.1 cannot call a closure through call().
def FakeRunner(_argv: list<string>): cli.Result
  return cli.Result.new(fake.code, fake.out, '')
enddef

def Fake(out: string)
  fake = {out: out, code: 0}
  g:RexTestRunner = FakeRunner
enddef

def NoFake()
  if exists('g:RexTestRunner')
    unlet g:RexTestRunner
  endif
enddef

def Find(lines: list<string>, pattern: string): string
  for line in lines
    if line =~# pattern
      return line
    endif
  endfor
  return ''
enddef

def OutsideRexSaysSo()
  var saved = $REX_BLOCK
  $REX_BLOCK = ''
  ctx.Reset()
  NoFake()
  var lines = doctor.Lines()
  t.True(len(lines) >= 5, 'the report has a line per section')
  t.Match('^vim-rex \d', lines[0], 'the report starts with our version')
  t.Match('^capabilities: ', lines[1], 'capabilities are listed')
  t.Match('^pane: not inside a Rex pane', Find(lines, '^pane:'), 'the pane line is honest')
  t.Match('^conflicts: none', Find(lines, '^conflicts:'), 'no conflicts in a clean Vim')
  t.Match('^settings: ', Find(lines, '^settings:'), 'settings are listed')
  $REX_BLOCK = saved
enddef

def InsideRexReportsTheSession()
  var saved = $REX_BLOCK
  $REX_BLOCK = 'block:abc'
  ctx.Reset()
  Fake(view_json)
  var lines = doctor.Lines()
  t.Match('^pane: block:abc', Find(lines, '^pane:'), 'the pane id is shown')
  t.Match('^session: session:abc (scratch)', Find(lines, '^session:'), 'the session and label are shown')
  t.Match('^window: window:def', Find(lines, '^window:'), 'the active window is shown')
  NoFake()
  $REX_BLOCK = saved
  ctx.Reset()
enddef

def AttachedAppIsReported()
  var saved = $REX_BLOCK
  $REX_BLOCK = 'block:abc'
  ctx.Reset()
  Fake(clients_json)
  var lines = doctor.Lines()
  t.Match('^client: Rex 1.0.1 on macos (Forge)', Find(lines, '^client:'), 'the attached app is named')
  NoFake()
  $REX_BLOCK = saved
  ctx.Reset()
enddef

def NoClientIsReportedPlainly()
  var saved = $REX_BLOCK
  $REX_BLOCK = ''
  ctx.Reset()
  Fake('{"clients":[]}')
  var lines = doctor.Lines()
  t.Match('^client: no Rex app attached', Find(lines, '^client:'), 'no app is not an error')
  NoFake()
  $REX_BLOCK = saved
  ctx.Reset()
enddef

def FailedSessionViewIsExplained()
  var saved = $REX_BLOCK
  $REX_BLOCK = 'block:abc'
  ctx.Reset()
  fake = {out: '', code: 2}
  g:RexTestRunner = FakeRunner
  var lines = doctor.Lines()
  t.Match('^session: unavailable', Find(lines, '^session:'), 'a failed view is explained')
  t.Match('RexLog', Find(lines, '^session:'), 'the report points at the log')
  NoFake()
  $REX_BLOCK = saved
  ctx.Reset()
enddef

t.Test('doctor: outside Rex says so', OutsideRexSaysSo)
t.Test('doctor: inside Rex reports the session', InsideRexReportsTheSession)
t.Test('doctor: an attached app is reported', AttachedAppIsReported)
t.Test('doctor: no attached app is plain', NoClientIsReportedPlainly)
t.Test('doctor: a failed session.view is explained', FailedSessionViewIsExplained)
