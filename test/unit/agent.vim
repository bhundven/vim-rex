vim9script
# The agent bridge: labels, discovery, target choice, and the paste path.

import autoload 'rex_test.vim' as t
import autoload 'rex/agent.vim'
import autoload 'rex/cli.vim'
import autoload 'rex/ctx.vim'
import autoload 'rex/log.vim'

t.Suite('agent')

const session_id = 'session:abc'

# A session view with three blocks: our Vim, a pi, and a shell.
const view_json = '{"session_id":"session:abc","active_window_id":"window:w","windows":['
  .. '{"window_id":"window:w","focused_block_id":"block:vim","layers":[{"layer_id":"layer:l",'
  .. '"kind":"tiled","bounds":[0,0,1,1],"layout":{"rect":[0,0,1,1],"block_id":"block:vim"},'
  .. '"blocks":[{"block_id":"block:vim","label":"vim"},{"block_id":"block:pi","label":"agent"},'
  .. '{"block_id":"block:sh","label":"shell"}]}]}]}'

def FakeRunner(argv: list<string>): cli.Result
  add(calls, argv)
  var method = Method(argv)
  if method ==# 'session.view'
    return cli.Result.new(0, view_json, '')
  endif
  if method ==# 'com.superlogical.terminal.process'
    var block = Argument(argv, 'block_id')
    if block ==# 'block:pi'
      return cli.Result.new(0, '{"foreground":{"name":"node","argv0":"pi"}}', '')
    endif
    if block ==# 'block:sh'
      return cli.Result.new(0, '{"foreground":{"name":"bash","argv0":"-bash"}}', '')
    endif
    return cli.Result.new(0, '{"foreground":{"name":"vim"}}', '')
  endif
  if method ==# 'com.superlogical.terminal.program_status'
    var block = Argument(argv, 'block_id')
    if block ==# 'block:pi'
      return cli.Result.new(0, '{"records":[{"state":"working","app":"pi"}]}', '')
    endif
    return cli.Result.new(0, '{"records":[]}', '')
  endif
  if method ==# 'com.superlogical.terminal.modes'
    return cli.Result.new(0, modes_json, '')
  endif
  return cli.Result.new(0, '{}', '')
enddef

const modes_json = '{"modes":[{"name":"bracketed_paste","number":2004,"set":true}]}'

var calls: list<list<string>> = []
var found: list<dict<any>> = []
var resolved: list<string> = []

# Named callbacks, not lambdas: Vim 9.1 cannot call a closure through call(),
# and a lambda whose body returns something is not a void callback.
def CollectCandidates(candidates: list<dict<any>>)
  found = candidates
enddef

def CollectBlock(block: string)
  add(resolved, block)
enddef

def Method(argv: list<string>): string
  for arg in argv
    if arg =~# '^com\.superlogical\.' || arg ==# 'session.view' || arg ==# 'block.event'
      return arg
    endif
  endfor
  return ''
enddef

def Argument(argv: list<string>, key: string): string
  for arg in argv
    if strpart(arg, 0, 1) ==# '{'
      var payload = json_decode(arg)
      return get(payload, key, '')
    endif
  endfor
  return ''
enddef

def EventText(argv: list<string>): string
  for arg in argv
    if strpart(arg, 0, 1) ==# '{'
      var payload = json_decode(arg)
      return get(get(get(payload, 'event', {}), 'payload', {}), 'text', '')
    endif
  endfor
  return ''
enddef

def Start()
  log.Reset()
  ctx.Reset()
  ctx.SetSession(session_id)
  agent.Reset()
  calls = []
  g:RexTestRunner = FakeRunner
enddef

def Stop()
  if exists('g:RexTestRunner')
    unlet g:RexTestRunner
  endif
  log.Reset()
  ctx.Reset()
  agent.Reset()
enddef

def Run(Fn: func(): void)
  var saved = $REX_BLOCK
  $REX_BLOCK = 'block:vim'
  Start()
  try
    Fn()
  finally
    Stop()
    $REX_BLOCK = saved
  endtry
enddef

# Labels ---------------------------------------------------------------

def LabelsComeFromTheRightField()
  t.Eq('pi', agent.Label({name: 'node', argv0: 'pi', path: '/x/node'}),
    'argv0 names a node-based agent')
  t.Eq('opencode', agent.Label({name: 'opencode.exe', argv0: 'opencode'}),
    'a .exe suffix is dropped')
  t.Eq('claude', agent.Label({name: 'node', script: '/usr/bin/claude', argv0: 'node'}),
    'the script wins over argv0')
  t.Eq('bash', agent.Label({name: 'bash', argv0: '-bash'}), 'a plain process')
  t.Eq('', agent.Label({}), 'nothing to go on')
  t.Eq('', agent.Label({name: 3}), 'a non-string is ignored')
enddef

def AgentsAreConfigurable()
  t.True(agent.IsAgent('pi', ''), 'a default agent')
  t.True(agent.IsAgent('', 'pi'), 'the reported app counts too')
  t.True(agent.IsAgent('Pi', 'PI'), 'matching is case-insensitive')
  t.False(agent.IsAgent('bash', ''), 'a shell is not an agent')
  g:rex_agents = ['myagent']
  t.True(agent.IsAgent('myagent', ''), 'the setting is honoured')
  t.False(agent.IsAgent('pi', ''), 'and replaces the default list')
  unlet g:rex_agents
  t.True(agent.IsAgent('pi', ''), 'and the default list comes back')
enddef

def ShortBlockIsReadable()
  t.Eq('01a2bf4d-72fb', agent.Short('block:01a2bf4d-72fb'))
  t.Eq('plain', agent.Short('plain'))
enddef

# Text ------------------------------------------------------------------

def RefTextFormatsRanges()
  t.Eq('src/a.vim:12', agent.RefText('src/a.vim', 12, 12), 'one line')
  t.Eq('src/a.vim:12-20', agent.RefText('src/a.vim', 12, 20), 'a range')
  t.Eq('/abs/a.vim:1', agent.RefText('/abs/a.vim', 1, 1))
enddef

def SnippetIsFenced()
  var text = agent.SnippetText('src/a.vim', 3, 4, ['one', 'two'], 'vim')
  t.Eq("```vim src/a.vim:3-4\none\ntwo\n```", text)
  var plain = agent.SnippetText('a.txt', 1, 1, ['x'], '')
  t.Eq("``` a.txt:1\nx\n```", plain, 'no filetype means a bare fence')
enddef

# Discovery -------------------------------------------------------------

def DiscoveryFindsAgents()
  Run(() => {
    found = []
    agent.Discover(CollectCandidates)
    t.Eq(1, len(found), 'one agent pane among three blocks')
    t.Eq('block:pi', found[0].block)
    t.Eq('block:pi', found[0].block)
    t.Eq('pi', found[0].label)
    t.Eq('pi', found[0].app)
    t.Eq('agent', found[0].title)
    t.True(found[0].same_window, 'it is in our window')
  })
enddef

def ScanSeesEveryBlock()
  Run(() => {
    found = []
    agent.Scan(CollectCandidates)
    t.Eq(3, len(found), 'every block is reported')
    var agents = filter(copy(found), (_, c) => get(c, 'is_agent', false))
    t.Eq(1, len(agents), 'only one of them is an agent')
  })
enddef

def PinAcceptsAShell()
  Run(() => {
    agent.Target('block:sh')
    t.Eq('block:sh', agent.Pinned(), 'a pane that is not an agent can be pinned')
    agent.Target('clear')
  })
enddef

def DiscoveryAsksEveryBlock()
  Run(() => {
    agent.Discover(CollectCandidates)
    var blocks: dict<bool> = {}
    for call in calls
      var block = Argument(call, 'block_id')
      if !empty(block)
        blocks[block] = true
      endif
    endfor
    t.Eq(3, len(blocks), 'every block was asked what it runs')
  })
enddef

def DiscoveryOutsideRexIsEmpty()
  var saved = $REX_BLOCK
  $REX_BLOCK = ''
  Start()
  found = []
  agent.Discover(CollectCandidates)
  t.Eq([], found, 'outside a pane there are no agents')
  Stop()
  $REX_BLOCK = saved
enddef

# Target ----------------------------------------------------------------

def SingleAgentIsChosen()
  Run(() => {
    resolved = []
    agent.Resolve(CollectBlock)
    t.Eq(['block:pi'], resolved, 'the only agent is used without asking')
    t.Eq('block:pi', agent.Chosen())
  })
enddef

def PinWins()
  Run(() => {
    agent.Target('block:pi')
    t.Eq('block:pi', agent.Pinned(), 'pinned by block id')
    resolved = []
    agent.Resolve(CollectBlock)
    t.Eq(['block:pi'], resolved, 'a pin is used without discovery')
    agent.Target('clear')
    t.Eq('', agent.Pinned(), 'clear unpins')
  })
enddef

def PinAcceptsTheLabel()
  Run(() => {
    agent.Target('pi')
    t.Eq('block:pi', agent.Pinned(), 'the agent label names the pane')
    agent.Target('clear')
    t.Eq('', agent.Pinned())
  })
enddef

def PinByBlockIsImmediate()
  Run(() => {
    calls = []
    agent.Target('block:sh')
    t.Eq('block:sh', agent.Pinned(), 'a block id is pinned without asking the server')
    t.Eq([], calls, 'no calls were needed, so the next command cannot race it')
    agent.Target('clear')
  })
enddef

def PinSaysWhenNothingMatches()
  Run(() => {
    # A block id is taken at face value; a name has to be found.
    agent.Target('nowhere')
    t.Eq('', agent.Pinned())
    t.Match('no pane matches', log.Lines(1)[0])
  })
enddef

def NoAgentSaysSo()
  Run(() => {
    # Hide the agent: its label becomes a shell.
    g:rex_agents = ['nobody']
    resolved = []
    agent.Resolve(CollectBlock)
    t.Eq([''], resolved, 'no target')
    unlet g:rex_agents
  })
enddef

# Sending ---------------------------------------------------------------

def SendPastesExactText()
  Run(() => {
    agent.Target('block:pi')
    calls = []
    agent.Send("hello world\twith tab", false)
    var paste = filter(copy(calls), (_, c) => Method(c) ==# 'block.event')
    t.Eq(1, len(paste), 'one paste')
    t.Eq("hello world\twith tab", EventText(paste[0]), 'byte exact')
    t.Eq([], filter(copy(calls), (_, c) => c[0] ==# 'send-key'),
      'no Enter without a bang')
  })
enddef

def SendWithBangSubmits()
  Run(() => {
    agent.Target('block:pi')
    calls = []
    agent.Send("hello\n\n", true)
    var paste = filter(copy(calls), (_, c) => Method(c) ==# 'block.event')
    t.Eq('hello', EventText(paste[0]), 'trailing newlines are dropped')
    var keys = filter(copy(calls), (_, c) => index(c, 'send-key') >= 0)
    t.Eq(1, len(keys), 'Enter is a separate key event')
    t.Eq(['rex', 'send-key', '-b', 'block:pi', 'enter'], keys[0],
      'Enter goes to the same block')
  })
enddef

def SendWithoutATargetSaysSo()
  Run(() => {
    g:rex_agents = ['nobody']
    calls = []
    agent.Send('hello', true)
    t.Eq([], filter(copy(calls), (_, c) => Method(c) ==# 'block.event'),
      'nothing was pasted')
    unlet g:rex_agents
  })
enddef

def MultiLinePasteChecksBracketedPaste()
  Run(() => {
    agent.Target('block:pi')
    calls = []
    agent.Send("one\ntwo", false)
    var modes = filter(copy(calls), (_, c) => Method(c) ==# 'com.superlogical.terminal.modes')
    t.Eq(1, len(modes), 'the terminal modes are checked for a multi-line paste')
  })
enddef

def BracketedPasteOffWarnsOnce()
  Run(() => {
    agent.Target('block:pi')
    g:RexTestRunner = (argv: list<string>): cli.Result =>
      Method(argv) ==# 'com.superlogical.terminal.modes'
        ? cli.Result.new(0, '{"modes":[{"name":"bracketed_paste","number":2004,"set":false}]}', '')
        : FakeRunner(argv)
    agent.Send("one\ntwo", false)
    t.Match('bracketed paste off', log.Lines(1)[0])
    unlet g:RexTestRunner
  })
enddef

def FailedPasteIsLogged()
  Run(() => {
    agent.Target('block:pi')
    g:RexTestRunner = (argv: list<string>): cli.Result =>
      Method(argv) ==# 'block.event'
        ? cli.Result.new(2, '', 'no such block')
        : FakeRunner(argv)
    agent.Send('hello', true)
    t.Match('no such block', log.Lines(1)[0])
    unlet g:RexTestRunner
  })
enddef

def RefAndSnippetUseTheBuffer()
  Run(() => {
    agent.Target('block:pi')
    enew
    setline(1, ['one', 'two', 'three'])
    file src/a.vim
    calls = []
    agent.Ref(2, 2, false)
    var paste = filter(copy(calls), (_, c) => Method(c) ==# 'block.event')
    t.Eq('src/a.vim:2', EventText(paste[0]), 'the path is relative to the cwd')
    calls = []
    agent.Snippet(1, 2, false)
    paste = filter(copy(calls), (_, c) => Method(c) ==# 'block.event')
    t.Match('^``` ', EventText(paste[0]))
    t.Match("one\ntwo", EventText(paste[0]))
    bwipeout!
  })
enddef

t.Test('agent: labels come from the right field', LabelsComeFromTheRightField)
t.Test('agent: agents are configurable', AgentsAreConfigurable)
t.Test('agent: a block id is shortened', ShortBlockIsReadable)
t.Test('agent: refs format ranges', RefTextFormatsRanges)
t.Test('agent: snippets are fenced', SnippetIsFenced)
t.Test('agent: discovery finds the agent', DiscoveryFindsAgents)
t.Test('agent: a scan sees every block', ScanSeesEveryBlock)
t.Test('agent: any pane can be pinned', PinAcceptsAShell)
t.Test('agent: a block id pins immediately', PinByBlockIsImmediate)
t.Test('agent: discovery asks every block', DiscoveryAsksEveryBlock)
t.Test('agent: discovery outside Rex is empty', DiscoveryOutsideRexIsEmpty)
t.Test('agent: a single agent is chosen', SingleAgentIsChosen)
t.Test('agent: a pin wins', PinWins)
t.Test('agent: a pin takes a label or a block id', PinAcceptsTheLabel)
t.Test('agent: a bad pin says so', PinSaysWhenNothingMatches)
t.Test('agent: no agent says so', NoAgentSaysSo)
t.Test('agent: paste is byte exact', SendPastesExactText)
t.Test('agent: a bang submits', SendWithBangSubmits)
t.Test('agent: sending without a target warns', SendWithoutATargetSaysSo)
t.Test('agent: a multi-line paste checks the modes', MultiLinePasteChecksBracketedPaste)
t.Test('agent: bracketed paste off warns', BracketedPasteOffWarnsOnce)
t.Test('agent: a failed paste is logged', FailedPasteIsLogged)
t.Test('agent: ref and snippet use the buffer', RefAndSnippetUseTheBuffer)
