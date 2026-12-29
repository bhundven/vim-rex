vim9script
# Panes from Vim: split, run, capture, float and label.

import autoload 'rex_test.vim' as t
import autoload 'rex/cli.vim'
import autoload 'rex/ctx.vim'
import autoload 'rex/log.vim'
import autoload 'rex/pane.vim'

t.Suite('pane')

const view_no_runner = '{"session_id":"session:abc","active_window_id":"window:w","windows":['
  .. '{"window_id":"window:w","layers":[{"layer_id":"layer:l","kind":"tiled","bounds":[0,0,1,1],'
  .. '"layout":{"rect":[0,0,1,1],"block_id":"block:vim"},'
  .. '"blocks":[{"block_id":"block:vim","label":"vim"}]}]}]}'

const view_with_runner = '{"session_id":"session:abc","active_window_id":"window:w","windows":['
  .. '{"window_id":"window:w","layers":[{"layer_id":"layer:l","kind":"tiled","bounds":[0,0,1,1],'
  .. '"layout":{"rect":[0,0,1,1],"block_id":"block:vim"},'
  .. '"blocks":[{"block_id":"block:vim","label":"vim"},'
  .. '{"block_id":"block:runner","label":"rex-runner"}]}]}]}'

const split_answer = '{"anchor_id":"block:vim","block_ids":["block:new"],"split_ids":["split:new"]}'

var calls: list<list<string>> = []
var view: string = view_no_runner
var runner: bool = true

def Runner(argv: list<string>): cli.Result
  add(calls, argv)
  var joined = join(argv, ' ')
  if joined =~# 'session.view'
    return cli.Result.new(0, view, '')
  endif
  if joined =~# '^rex split'
    return cli.Result.new(0, split_answer, '')
  endif
  if joined =~# 'rex capture'
    return cli.Result.new(0, "line one\nline two\n", '')
  endif
  return cli.Result.new(0, '{}', '')
enddef

def Start()
  log.Reset()
  ctx.Reset()
  ctx.SetSession('session:abc')
  calls = []
  view = view_no_runner
  g:RexTestRunner = Runner
  g:rex_runner_delay = 0
  pane.Reset()
  execute 'silent! %bwipeout!'
enddef

def Stop()
  if exists('g:RexTestRunner')
    unlet g:RexTestRunner
  endif
  if exists('g:rex_runner_delay')
    unlet g:rex_runner_delay
  endif
  if exists('g:rex_split_ratio')
    unlet g:rex_split_ratio
  endif
  pane.Reset()
  log.Reset()
  ctx.Reset()
  execute 'silent! %bwipeout!'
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

def Call(index: number = 0): list<string>
  return get(calls, index, [])
enddef

def Find(pattern: string): list<list<string>>
  return filter(copy(calls), (_, c) => join(c, ' ') =~# pattern)
enddef

# Split -----------------------------------------------------------------

def SplitBelowRunsTheCommand()
  Run(() => {
    pane.Split('make test', false)
    var split = Find('^rex split')
    t.Eq(1, len(split), 'one split call')
    var args = split[0]
    t.True(index(args, '--split=below') >= 0, 'a plain :RexSplit goes below')
    t.True(index(args, '--ratio=40') >= 0, 'the configured ratio')
    var dash = index(args, '--')
    t.Eq(['sh', '-c', 'make test'], args[dash + 1 :], 'the command is one shell string')
  })
enddef

def SplitWithABangGoesRight()
  Run(() => {
    pane.Split('', true)
    t.True(index(Call(), '--split=right') >= 0, 'a bang splits to the right')
    var dash = index(Call(), '--')
    t.Eq(-1, dash, 'no command, no --')
  })
enddef

def SplitRatioIsSanitised()
  Run(() => {
    g:rex_split_ratio = 150
    pane.Split('', false)
    t.True(index(Call(), '--ratio=40') >= 0, 'out of range falls back to 40')
    calls = []
    g:rex_split_ratio = 25
    pane.Split('', false)
    t.True(index(Call(), '--ratio=25') >= 0, 'a sane ratio is used')
    unlet g:rex_split_ratio
  })
enddef

# Runner ----------------------------------------------------------------

def FirstRunCreatesTheRunner()
  Run(() => {
    pane.Run('echo hello')
    var splits = Find('^rex split')
    t.Eq(1, len(splits), 'the runner pane is created')
    t.True(index(splits[0], '--label=rex-runner') >= 0, 'with its label')
    var pastes = Find('block.event')
    t.Eq(1, len(pastes), 'and the command is pasted into it')
    var payload = json_decode(pastes[0][-1])
    t.Eq('block:new', payload.block_id, 'into the new pane')
    t.Eq('echo hello', payload.event.payload.text)
    var keys = Find('send-key')
    t.Eq(1, len(keys), 'and submitted')
  })
enddef

def SecondRunReusesTheRunner()
  Run(() => {
    view = view_with_runner
    pane.Run('make test')
    t.Eq(0, len(Find('^rex split')), 'no new pane when the runner exists')
    var pastes = Find('block.event')
    t.Eq(1, len(pastes), 'the command is pasted')
    t.Eq('block:runner', json_decode(pastes[0][-1]).block_id, 'into the labelled pane')
  })
enddef

def TermOnlyFindsTheRunner()
  Run(() => {
    view = view_with_runner
    pane.Term()
    t.Eq(1, len(Find('session.focus_block')), 'the runner is focused')
    t.Eq(0, len(Find('block.event')), 'nothing is run')
  })
enddef

def TermCreatesTheRunnerWithoutACommand()
  Run(() => {
    pane.Term()
    t.Eq(1, len(Find('^rex split')), 'the runner is created')
    t.Eq(0, len(Find('block.event')), 'and nothing is pasted')
  })
enddef

def ARunnerThatFailsSaysSo()
  Run(() => {
    g:RexTestRunner = (argv: list<string>): cli.Result =>
      join(argv, ' ') =~# '^rex split' ? cli.Result.new(1, '', 'no such session') : Runner(argv)
    pane.Run('echo hello')
    var logged = join(log.Lines(10), '\n')
    t.Match('no such session', logged, 'the failure is logged')
    t.Match('could not start the runner pane', logged, 'and the user is told')
    unlet g:RexTestRunner
  })
enddef

# Capture ---------------------------------------------------------------

def CaptureFillsAScratchBuffer()
  Run(() => {
    pane.Capture('')
    var capture = Find('^rex capture')
    t.Eq(1, len(capture), 'one capture call')
    t.True(index(capture[0], '--trim') >= 0)
    t.Eq('block:vim', get(capture[0], index(capture[0], '-b') + 1, ''),
      'our own pane by default')
    var buf = pane.Buffer('[rex-capture]')
    t.True(buf > 0, 'the buffer exists')
    var lines = getbufline(buf, 1, '$')
    t.Match('^# captured from ', lines[0], 'the buffer says where it came from')
    t.Eq('line one', lines[1], 'the scrollback is there')
    t.Eq('line two', lines[2])
  })
enddef

def CaptureANamedPane()
  Run(() => {
    pane.Capture('block:other')
    var capture = Find('^rex capture')
    t.Eq('block:other', get(capture[0], index(capture[0], '-b') + 1, ''))
  })
enddef

# Float and label -------------------------------------------------------

def FloatSendsBounds()
  Run(() => {
    pane.Float()
    var call = Find('session.float_block')
    t.Eq(1, len(call), 'one float call')
    var payload = json_decode(call[0][-1])
    t.Eq('session:abc', payload.session_id)
    t.Eq('block:vim', payload.block_id)
    t.Eq(4, len(payload.bounds), 'the float has bounds')
  })
enddef

def LabelNamesOurPane()
  Run(() => {
    pane.Label('editor')
    var call = Find('session.set_block_label')
    t.Eq(1, len(call), 'one label call')
    var payload = json_decode(call[0][-1])
    t.Eq('block:vim', payload.block_id)
    t.Eq('editor', payload.label)
  })
enddef

def LabelOutsideAPaneSaysSo()
  Run(() => {
    $REX_BLOCK = ''
    ctx.Reset()
    pane.Label('editor')
    t.Eq(0, len(Find('session.set_block_label')), 'nothing was called')
    t.Match('not in a Rex pane', log.Lines(1)[0])
    $REX_BLOCK = 'block:vim'
  })
enddef

t.Test('pane: split below runs the command', SplitBelowRunsTheCommand)
t.Test('pane: a bang splits right', SplitWithABangGoesRight)
t.Test('pane: the split ratio is sanitised', SplitRatioIsSanitised)
t.Test('pane: the first run creates the runner', FirstRunCreatesTheRunner)
t.Test('pane: a second run reuses the runner', SecondRunReusesTheRunner)
t.Test('pane: RexTerm finds the runner', TermOnlyFindsTheRunner)
t.Test('pane: RexTerm creates the runner', TermCreatesTheRunnerWithoutACommand)
t.Test('pane: a failing runner is reported', ARunnerThatFailsSaysSo)
t.Test('pane: capture fills a scratch buffer', CaptureFillsAScratchBuffer)
t.Test('pane: capture can name a pane', CaptureANamedPane)
t.Test('pane: float sends bounds', FloatSendsBounds)
t.Test('pane: label names our pane', LabelNamesOurPane)
t.Test('pane: label outside a pane says so', LabelOutsideAPaneSaysSo)
