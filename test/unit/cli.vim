vim9script
# The rex CLI wrapper: argv building, the async path, and the test seam.

import autoload 'rex_test.vim' as t
import autoload 'rex/cli.vim'
import autoload 'rex/log.vim'

t.Suite('cli')

var fake: dict<any> = {code: 0, out: '', err: ''}

# A named function, not a lambda: Vim 9.1 cannot call a closure through call().
def FakeRunner(_argv: list<string>): cli.Result
  return cli.Result.new(fake.code, fake.out, fake.err)
enddef

def WithFake(code: number, out: string, err: string)
  fake = {code: code, out: out, err: err}
  g:RexTestRunner = FakeRunner
enddef

def NoFake()
  if exists('g:RexTestRunner')
    unlet g:RexTestRunner
  endif
enddef

def ArgvDefaultsToRex()
  NoFake()
  var saved_server = $REX_SERVER
  $REX_SERVER = ''
  t.Eq(['rex', 'focus', 'left'], cli.Argv(['focus', 'left']), 'args are appended to the binary')
  $REX_SERVER = saved_server
enddef

def ArgvHonoursSettings()
  var saved_bin = get(g:, 'rex_bin', 'rex')
  var saved_args = get(g:, 'rex_args', [])
  var saved_server = $REX_SERVER
  $REX_SERVER = 'unix:///run/user/1000/rex/server.sock'
  g:rex_bin = '/opt/rex/bin/rex'
  g:rex_args = ['--debug-flag']
  t.Eq(['/opt/rex/bin/rex', '--debug-flag', '-S', $REX_SERVER, 'api', 'call'],
    cli.Argv(['api', 'call']), 'bin, extra args, server, then the command')
  g:rex_args = '--one --two'
  t.Eq(['/opt/rex/bin/rex', '--one', '--two', '-S', $REX_SERVER, 'zoom'],
    cli.Argv(['zoom']), 'g:rex_args may be a string')
  g:rex_bin = saved_bin
  g:rex_args = saved_args
  $REX_SERVER = saved_server
enddef

def RunSyncUsesTheRunner()
  WithFake(0, 'hello', '')
  var r: cli.Result = cli.RunSync(['version'])
  t.Eq(0, r.code)
  t.Eq('hello', r.out)
  t.True(r.Ok(), 'a zero exit status is ok')
  NoFake()
enddef

def RunSyncReportsFailures()
  WithFake(2, '', 'no such session')
  var r: cli.Result = cli.RunSync(['api', 'call'])
  t.Eq(2, r.code)
  t.False(r.Ok())
  t.Eq('no such session', r.err)
  NoFake()
enddef

var seen: list<cli.Result> = []

def Collect(r: cli.Result)
  add(seen, r)
enddef

def RunCallsBackWithoutWaiting()
  WithFake(0, '{"sessions":[]}', '')
  seen = []
  cli.Run(['api', 'call', 'session.list'], Collect)
  t.Eq(1, len(seen), 'the callback ran once')
  t.Eq('{"sessions":[]}', seen[0].out)
  NoFake()
enddef

def FailIsLoggedOnce()
  log.Reset()
  WithFake(1, '', 'boom')
  cli.Fail(['api', 'call'], cli.RunSync(['api', 'call']))
  t.Eq(1, log.Count(), 'the failure is in the log')
  t.Match('rex api call: boom$', log.Lines(1)[0], 'the command and the error are named')
  NoFake()
enddef

def RunSyncAgainstTheRealRex()
  if empty(exepath(cli.Bin()))
    t.Skip('rex is not installed')
  endif
  var saved_server = $REX_SERVER
  $REX_SERVER = ''
  NoFake()
  var r: cli.Result = cli.RunSync(['version'])
  t.Eq(0, r.code, 'rex version exits 0')
  t.Match('^rex ', r.out, 'rex version prints its name')
  $REX_SERVER = saved_server
enddef

t.Test('cli: argv defaults to the rex binary', ArgvDefaultsToRex)
t.Test('cli: argv honours g:rex_bin, g:rex_args, $REX_SERVER', ArgvHonoursSettings)
t.Test('cli: RunSync() returns the runner result', RunSyncUsesTheRunner)
t.Test('cli: RunSync() keeps failure details', RunSyncReportsFailures)
t.Test('cli: Run() calls back without waiting', RunCallsBackWithoutWaiting)
t.Test('cli: Fail() logs one line', FailIsLoggedOnce)
t.Test('cli: RunSync() talks to a real rex', RunSyncAgainstTheRealRex)
