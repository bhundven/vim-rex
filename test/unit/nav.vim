vim9script
# Navigation: directions, the Vim-window edge, and the Rex calls at that edge.

import autoload 'rex_test.vim' as t
import autoload 'rex/cli.vim'
import autoload 'rex/ctx.vim'
import autoload 'rex/log.vim'
import autoload 'rex/nav.vim'

t.Suite('nav')

# A two-block horizontal split: ours on the left, "block:right" on the right.
const view_horizontal = {
  session_id: 'session:abc',
  active_window_id: 'window:w',
  windows: [{
    window_id: 'window:w',
    focused_block_id: 'block:left',
    layers: [{
      layer_id: 'layer:l',
      kind: 'tiled',
      bounds: [0, 0, 1, 1],
      layout: {
        rect: [0, 0, 1, 1],
        split: {
          split_id: 'split:1',
          direction: 'horizontal',
          ratio: 0.5,
          before: {rect: [0, 0, 0.5, 1], block_id: 'block:left'},
          after: {rect: [0.5, 0, 0.5, 1], block_id: 'block:right'},
        },
      },
      blocks: [{block_id: 'block:left'}, {block_id: 'block:right'}],
    }],
  }],
}

# The same, with a nested vertical split on the right.
const view_nested = {
  session_id: 'session:abc',
  active_window_id: 'window:w',
  windows: [{
    window_id: 'window:w',
    layers: [{
      layer_id: 'layer:l',
      kind: 'tiled',
      bounds: [0, 0, 1, 1],
      layout: {
        rect: [0, 0, 1, 1],
        split: {
          split_id: 'split:1',
          direction: 'horizontal',
          ratio: 0.5,
          before: {rect: [0, 0, 0.5, 1], block_id: 'block:left'},
          after: {
            rect: [0.5, 0, 0.5, 1],
            split: {
              split_id: 'split:2',
              direction: 'vertical',
              ratio: 0.4,
              before: {rect: [0.5, 0, 0.5, 0.4], block_id: 'block:tr'},
              after: {rect: [0.5, 0.4, 0.5, 0.6], block_id: 'block:br'},
            },
          },
        },
      },
      blocks: [],
    }],
  }],
}

var fake: dict<any> = {out: '{}', code: 0}
var calls: list<list<string>> = []

def FakeRunner(argv: list<string>): cli.Result
  add(calls, argv)
  return cli.Result.new(fake.code, fake.out, '')
enddef

def Start()
  only
  log.Reset()
  ctx.Reset()
  calls = []
  fake = {out: '{}', code: 0}
  g:RexTestRunner = FakeRunner
enddef

def Stop()
  only
  if exists('g:RexTestRunner')
    unlet g:RexTestRunner
  endif
  log.Reset()
  ctx.Reset()
enddef

# Run {Fn} with REX_BLOCK set, then restore the environment.
def InRex(Fn: func(): void)
  var saved = $REX_BLOCK
  $REX_BLOCK = 'block:left'
  Start()
  try
    Fn()
  finally
    Stop()
    $REX_BLOCK = saved
  endtry
enddef

def Arguments(index: number = 0): list<string>
  return get(calls, index, [])
enddef

# Ratios come from dividing percentages: compare, do not demand exact floats.
def Near(expected: float, actual: any, msg: string = '')
  var value: float = actual
  t.True(abs(value - expected) < 0.0001,
    printf('%s: expected %s, got %s', msg == '' ? 'Near' : msg,
      string(expected), string(value)))
enddef

# Directions -------------------------------------------------------------

def DirectionsAreNormalised()
  t.Eq('left', nav.Direction('left'))
  t.Eq('left', nav.Direction(' Left '))
  t.Eq('down', nav.Direction('j'))
  t.Eq('up', nav.Direction('k'))
  t.Eq('', nav.Direction('sideways'), 'an unknown direction is empty')
enddef

def AmountIsSane()
  var had = exists('g:rex_resize_amount')
  var saved = get(g:, 'rex_resize_amount', 5)
  if had
    unlet g:rex_resize_amount
  endif
  t.Eq(5, nav.Amount(), 'the default step is 5')
  g:rex_resize_amount = 9
  t.Eq(9, nav.Amount(), 'the setting is honoured')
  g:rex_resize_amount = '7'
  t.Eq(7, nav.Amount(), 'a string setting is read')
  g:rex_resize_amount = 0
  t.Eq(5, nav.Amount(), 'zero falls back')
  unlet g:rex_resize_amount
  if had
    g:rex_resize_amount = saved
  endif
enddef

# Vim windows first ------------------------------------------------------

def FocusInsideVimDoesNotCallRex()
  InRex(() => {
    split
    var before = winnr()
    nav.Focus('down')
    t.True(winnr() != before, 'focus moved to the other Vim window')
    t.Eq([], calls, 'Rex was not asked')
    only
  })
enddef

def FocusAtTheEdgeCallsRex()
  InRex(() => {
    # The first edge focus has to learn the session id: one view call, then the
    # focus call itself.
    fake = {out: '{"session_id":"session:abc","windows":[]}', code: 0}
    nav.Focus('left')
    t.Eq(2, len(calls), 'a view call and the focus call')
    t.Eq(['rex', 'focus', 'left', '-s', 'session:abc'], Arguments(1),
      'the edge asks Rex to focus left in this session')
    calls = []
    nav.Focus('up')
    t.Eq(1, len(calls), 'the session is cached after the first time')
    t.Eq(['rex', 'focus', 'up', '-s', 'session:abc'], Arguments(0))
  })
enddef

def FocusWithoutASessionSaysSo()
  InRex(() => {
    fake = {out: '{}', code: 0}
    nav.Focus('right')
    t.Eq(1, len(calls), 'only the failed view call')
    t.Match('focus needs the session', log.Lines(1)[0])
  })
enddef

def FocusWrapAddsTheFlag()
  var saved = get(g:, 'rex_focus_wrap', 0)
  g:rex_focus_wrap = 1
  InRex(() => {
    ctx.SetSession('session:abc')
    nav.Focus('up')
    t.Eq(['rex', 'focus', 'up', '--wrap', '-s', 'session:abc'], Arguments())
  })
  g:rex_focus_wrap = saved
enddef

def FocusReportsABadDirection()
  InRex(() => {
    nav.Focus('diagonal')
    t.Eq([], calls, 'no Rex call for nonsense')
    t.Match('not a direction', log.Lines(1)[0])
  })
enddef

def ResizeInsideVimDoesNotCallRex()
  InRex(() => {
    vsplit
    var wide = winwidth(0)
    nav.Resize('right', 4)
    t.Eq(wide + 4, winwidth(0), 'we take the step from the window to the right')
    t.Eq([], calls, 'Rex was not asked')
    only
  })
enddef

# Rex side ---------------------------------------------------------------

def ResizeAtTheEdgeCallsTheApi()
  InRex(() => {
    fake = {out: json_encode(view_horizontal), code: 0}
    nav.Resize('right', 10)
    var args = Arguments(1)
    t.Eq('rex', args[0])
    t.Eq(['api', 'call', '-s', 'session:abc', 'session.resize_pane'], args[1 : 5])
    var payload = json_decode(args[6])
    t.Eq('horizontal', payload.direction, 'the axis comes from the split')
    t.Eq('block:left', payload.before_block_id)
    t.Eq('block:right', payload.after_block_id)
    Near(0.6, payload.ratio, 'the divider moved right by 10 percent')
  })
enddef

def ResizePayloadMovesBothWays()
  Near(0.6, nav.ResizePayload(view_horizontal, 'block:left', 'right', 10).ratio,
    'right moves the divider right')
  Near(0.4, nav.ResizePayload(view_horizontal, 'block:left', 'left', 10).ratio,
    'left moves the divider left')
  Near(0.95, nav.ResizePayload(view_horizontal, 'block:left', 'right', 90).ratio,
    'the ratio is clamped')
  Near(0.05, nav.ResizePayload(view_horizontal, 'block:left', 'left', 90).ratio,
    'the low ratio is clamped')
  var other = nav.ResizePayload(view_horizontal, 'block:right', 'left', 5)
  t.Eq('block:left', other.before_block_id, 'the neighbour is the before part')
  Near(0.45, other.ratio, 'the same divider moves for either side')
enddef

def ResizePayloadNeedsTheRightAxis()
  t.Eq({}, nav.ResizePayload(view_horizontal, 'block:left', 'down', 5),
    'no vertical split to resize')
  var nested = nav.ResizePayload(view_nested, 'block:br', 'up', 10)
  t.Eq('vertical', nested.direction)
  t.Eq('block:tr', nested.before_block_id)
  t.Eq('block:br', nested.after_block_id)
  Near(0.3, nested.ratio, 'the nested vertical split moves')
  t.Eq({}, nav.ResizePayload(view_horizontal, 'block:nowhere', 'right', 5),
    'a block that is not in the layout')
enddef

def ResizePayloadRefusesZoomedPanes()
  var zoomed = deepcopy(view_horizontal)
  zoomed.windows[0].zoomed_block_id = 'block:left'
  t.Eq({}, nav.ResizePayload(zoomed, 'block:left', 'right', 5),
    'a zoomed pane has no divider to move')
enddef

def GeometryHelpers()
  t.True(nav.Contains(view_horizontal.windows[0].layers[0].layout, 'block:right'))
  t.False(nav.Contains(view_horizontal.windows[0].layers[0].layout, 'block:none'))
  t.Eq('block:left', nav.FirstBlock(view_horizontal.windows[0].layers[0].layout))
  t.Eq('block:tr', nav.FirstBlock(view_nested.windows[0].layers[0].layout.split.after))
  t.Eq(2, len(nav.Blocks(view_horizontal.windows[0].layers[0].layout)))
  t.Eq('window:w', get(nav.ActiveWindow(view_horizontal), 'window_id', ''))
enddef

def NeighbourFindsThePane()
  t.Eq('block:right', nav.Neighbour(view_horizontal, 'block:left', 'right'))
  t.Eq('block:left', nav.Neighbour(view_horizontal, 'block:right', 'left'))
  t.Eq('', nav.Neighbour(view_horizontal, 'block:left', 'left'), 'nothing to the left')
  t.Eq('block:br', nav.Neighbour(view_nested, 'block:left', 'right'),
    'the pane with the most overlap wins')
  t.Eq('block:left', nav.Neighbour(view_nested, 'block:tr', 'left'))
enddef

def SwapCallsRexWithBothBlocks()
  InRex(() => {
    fake = {out: json_encode(view_horizontal), code: 0}
    nav.Swap('right')
    var args = Arguments(1)
    t.Eq(['rex', 'swap', 'block:left', 'block:right'], args)
  })
enddef

def SwapWithoutANeighbourWarns()
  InRex(() => {
    fake = {out: json_encode(view_horizontal), code: 0}
    nav.Swap('left')
    t.Eq(1, len(calls), 'only the view was read, no Rex call without a neighbour')
    t.Match('no Rex pane to swap', log.Lines(1)[0])
  })
enddef

def ZoomToggles()
  InRex(() => {
    fake = {out: json_encode(view_horizontal), code: 0}
    nav.Zoom()
    t.Eq(['rex', 'zoom', '--on', '-b', 'block:left'], Arguments(1), 'zoom follows the view')
    var zoomed = deepcopy(view_horizontal)
    zoomed.windows[0].zoomed_block_id = 'block:left'
    calls = []
    fake = {out: json_encode(zoomed), code: 0}
    nav.Zoom()
    t.Eq(['rex', 'zoom', '--off', '-b', 'block:left'], Arguments(1), 'zoom toggles off')
  })
enddef

def CloseClosesTheRexBlockLast()
  InRex(() => {
    t.Eq(1, winnr('$'), 'one Vim window')
    nav.Close()
    t.Eq(['rex', 'block', 'close', 'block:left'], Arguments())
  })
enddef

def ClosePrefersTheVimWindow()
  InRex(() => {
    split
    t.Eq(2, winnr('$'))
    nav.Close()
    t.Eq(1, winnr('$'), 'the Vim window is closed first')
    t.Eq([], calls, 'Rex was not asked')
    only
  })
enddef

# Back -------------------------------------------------------------------

def BackAsksTheServer()
  InRex(() => {
    ctx.SetSession('session:abc')
    fake = {out: '{"reversed":true,"block_id":"block:right"}', code: 0}
    nav.Back()
    t.Eq(['rex', 'api', 'call', '-s', 'session:abc', 'focus_history.reverse', '{}'],
      Arguments(), 'Rex keeps the focus history; no client is involved')
    t.Eq(1, len(calls), 'one call')
  })
enddef

def BackAtTheEndOfTheHistorySaysSo()
  InRex(() => {
    ctx.SetSession('session:abc')
    fake = {out: '{"reversed":false}', code: 0}
    nav.Back()
    t.Eq(1, log.Count(), 'the end of the history is said once')
    t.Match('no earlier Rex pane', log.Lines(1)[0])
  })
enddef

def BackLearnsTheSessionFirst()
  InRex(() => {
    fake = {out: '{"session_id":"session:abc","reversed":true}', code: 0}
    nav.Back()
    t.Eq(2, len(calls), 'a view call, then the history call')
    t.Eq(['rex', 'api', 'call', '-s', 'block:left', 'session.view'], Arguments(0),
      'the view is asked with the block, which names its session')
    t.Eq(['rex', 'api', 'call', '-s', 'session:abc', 'focus_history.reverse', '{}'],
      Arguments(1))
  })
enddef

def BackOutsideRexSaysSo()
  var saved = $REX_BLOCK
  $REX_BLOCK = ''
  Start()
  try
    nav.Back()
    t.Eq([], calls, 'no Rex call outside a pane')
    t.Match('RexBack needs a Rex pane', log.Lines(1)[0])
  finally
    Stop()
    $REX_BLOCK = saved
  endtry
enddef

def ABackFailureIsReportedOnce()
  InRex(() => {
    ctx.SetSession('session:abc')
    fake = {out: '', code: 2}
    nav.Back()
    t.Eq(1, log.Count(), 'a failed back is logged once')
    t.Match('focus_history.reverse {}: exit 2', log.Lines(1)[0])
  })
enddef

def FailuresAreReportedOnce()
  InRex(() => {
    ctx.SetSession('session:abc')
    fake = {out: '', code: 2}
    nav.Focus('right')
    t.Eq(1, log.Count(), 'a failed focus is logged once')
    t.Match('rex focus right -s session:abc: exit 2', log.Lines(1)[0])
  })
enddef

t.Test('nav: directions are normalised', DirectionsAreNormalised)
t.Test('nav: the resize amount is sane', AmountIsSane)
t.Test('nav: focus moves inside Vim first', FocusInsideVimDoesNotCallRex)
t.Test('nav: focus at the edge asks Rex', FocusAtTheEdgeCallsRex)
t.Test('nav: focus without a session says so', FocusWithoutASessionSaysSo)
t.Test('nav: wrap is passed on', FocusWrapAddsTheFlag)
t.Test('nav: a bad direction says so', FocusReportsABadDirection)
t.Test('nav: resize moves the Vim split first', ResizeInsideVimDoesNotCallRex)
t.Test('nav: resize at the edge calls the API', ResizeAtTheEdgeCallsTheApi)
t.Test('nav: the payload moves both ways and clamps', ResizePayloadMovesBothWays)
t.Test('nav: the payload needs the right axis', ResizePayloadNeedsTheRightAxis)
t.Test('nav: a zoomed pane is not resized', ResizePayloadRefusesZoomedPanes)
t.Test('nav: geometry helpers', GeometryHelpers)
t.Test('nav: the neighbour is found by geometry', NeighbourFindsThePane)
t.Test('nav: swap names both blocks', SwapCallsRexWithBothBlocks)
t.Test('nav: swap without a neighbour warns', SwapWithoutANeighbourWarns)
t.Test('nav: zoom toggles', ZoomToggles)
t.Test('nav: close closes the Rex block last', CloseClosesTheRexBlockLast)
t.Test('nav: close prefers the Vim window', ClosePrefersTheVimWindow)
t.Test('nav: back asks the server for the focus history', BackAsksTheServer)
t.Test('nav: back at the end of the history says so', BackAtTheEndOfTheHistorySaysSo)
t.Test('nav: back learns the session first', BackLearnsTheSessionFirst)
t.Test('nav: back outside Rex says so', BackOutsideRexSaysSo)
t.Test('nav: a failed back is reported once', ABackFailureIsReportedOnce)
t.Test('nav: a failure is reported once', FailuresAreReportedOnce)
