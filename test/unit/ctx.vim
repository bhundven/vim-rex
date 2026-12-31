vim9script
# The Rex context: pane, server, session, and the attached app.

import autoload 'rex_test.vim' as t
import autoload 'rex/cli.vim'
import autoload 'rex/ctx.vim'

t.Suite('ctx')

const view_json = '{"session_id":"session:abc","active_window_id":"window:def","label":"test","windows":[]}'
const clients_json = '{"clients":['
  .. '{"client_id":"client:cli","info":{"kind":"cli","name":"rex"}},'
  .. '{"client_id":"client:app","info":{"kind":"app","name":"Rex",'
  .. '"label":"Forge","version":"1.0.1","platform":"macos"}}]}'

var fake: dict<any> = {out: '', code: 0}

# A named function, not a lambda: Vim 9.1 cannot call a closure through call().
def FakeRunner(_argv: list<string>): cli.Result
  return cli.Result.new(fake.code, fake.out, '')
enddef

def Fake(out: string, code: number = 0)
  fake = {out: out, code: code}
  g:RexTestRunner = FakeRunner
enddef

var views: list<dict<any>> = []

def Collect(view: dict<any>)
  add(views, view)
enddef

def NoFake()
  if exists('g:RexTestRunner')
    unlet g:RexTestRunner
  endif
enddef

def OutsideRex()
  var saved = $REX_BLOCK
  $REX_BLOCK = ''
  ctx.Reset()
  t.False(ctx.InRex(), 'no REX_BLOCK means outside Rex')
  t.Eq('', ctx.Block(), 'a missing block is empty')
  t.Eq({}, ctx.View(), 'View() answers nothing outside Rex without asking rex')
  t.Eq('', ctx.Session(), 'no session is cached yet')
  $REX_BLOCK = saved
  ctx.Reset()
enddef

def InRexReadsTheEnvironment()
  var saved_block = $REX_BLOCK
  var saved_server = $REX_SERVER
  $REX_BLOCK = 'block:abc'
  $REX_SERVER = 'unix:///run/user/1000/rex/server.sock'
  ctx.Reset()
  t.True(ctx.InRex(), 'REX_BLOCK means inside Rex')
  t.Eq('block:abc', ctx.Block(), 'the block id is read verbatim')
  t.Eq($REX_SERVER, ctx.Server(), 'the server address is read verbatim')
  $REX_BLOCK = saved_block
  $REX_SERVER = saved_server
  ctx.Reset()
enddef

def ViewCachesSessionAndWindow()
  var saved = $REX_BLOCK
  $REX_BLOCK = 'block:abc'
  ctx.Reset()
  Fake(view_json)
  var view = ctx.View()
  t.Eq('session:abc', ctx.Session(), 'the session id is cached')
  t.Eq('window:def', ctx.ActiveWindow(), 'the active window is cached')
  t.Eq('test', get(view, 'label', ''), 'the decoded view is returned')
  NoFake()
  $REX_BLOCK = saved
  ctx.Reset()
enddef

def RefreshCachesAsynchronously()
  var saved = $REX_BLOCK
  $REX_BLOCK = 'block:abc'
  ctx.Reset()
  Fake(view_json)
  views = []
  ctx.Refresh(Collect)
  t.Eq(1, len(views), 'the callback ran once')
  t.Eq('session:abc', ctx.Session(), 'Refresh() caches the session too')
  NoFake()
  $REX_BLOCK = saved
  ctx.Reset()
enddef

def FailedViewKeepsTheCacheEmpty()
  var saved = $REX_BLOCK
  $REX_BLOCK = 'block:abc'
  ctx.Reset()
  Fake('', 2)
  t.Eq({}, ctx.View(), 'a failed call returns nothing')
  t.Eq('', ctx.Session(), 'a failed call caches no session')
  NoFake()
  $REX_BLOCK = saved
  ctx.Reset()
enddef

def DecodeRejectsNonObjects()
  t.Eq({}, ctx.Decode('not json'), 'invalid JSON is not an object')
  t.Eq({}, ctx.Decode('[1,2]'), 'a JSON array is not an object')
  t.Eq('x', get(ctx.Decode('{"a":"x"}'), 'a', ''), 'objects decode')
enddef

def ClientIsFoundAmongClients()
  ctx.Reset()
  Fake(clients_json)
  t.True(ctx.HasClient(), 'an attached app is found')
  var client = ctx.Client()
  t.Eq('Forge', client.label, 'the app label is reported')
  t.Eq('macos', client.platform, 'the platform is reported')
  NoFake()
  ctx.Reset()
enddef

def NoClientIsNotAnError()
  ctx.Reset()
  Fake('{"clients":[]}')
  t.False(ctx.HasClient(), 'no app means no client')
  t.Eq({}, ctx.Client(), 'the client table stays empty')
  NoFake()
  ctx.Reset()
enddef

def ClientProbeIsCached()
  ctx.Reset()
  Fake(clients_json)
  t.True(ctx.HasClient(), 'the first probe finds the app')
  NoFake()
  t.True(ctx.HasClient(), 'the cached answer survives without the runner')
  ctx.Reset()
enddef

def MissingRexIsNotAnError()
  ctx.Reset()
  NoFake()
  var r: cli.Result = cli.RunSync(['client', 'ls', '--json'])
  t.True(r.code != 0 || !empty(r.out), 'a call without a rex binary reports a failure')
  ctx.Reset()
enddef

t.Test('ctx: outside Rex is detected', OutsideRex)
t.Test('ctx: inside Rex reads the environment', InRexReadsTheEnvironment)
t.Test('ctx: View() caches session and window', ViewCachesSessionAndWindow)
t.Test('ctx: Refresh() caches asynchronously', RefreshCachesAsynchronously)
t.Test('ctx: a failed View() caches nothing', FailedViewKeepsTheCacheEmpty)
t.Test('ctx: Decode() only accepts objects', DecodeRejectsNonObjects)
t.Test('ctx: an attached app is found', ClientIsFoundAmongClients)
t.Test('ctx: no app attached is fine', NoClientIsNotAnError)
t.Test('ctx: the client probe is cached', ClientProbeIsCached)
t.Test('ctx: a missing rex binary is survivable', MissingRexIsNotAnError)
