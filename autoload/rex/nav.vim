vim9script
# Navigation between Vim windows and Rex panes, in both directions.
#
# Inside a Vim pane the key reaches Vim first: move to the Vim window in that
# direction, and only at the edge of the pane ask Rex. From a non-Vim pane the
# Rex-side half (rex/vim_rex.lua) owns the same keys and returns false when a
# Vim has focus, so the key falls through to the editor.
#
# Everything that talks to Rex is asynchronous; the blocking helpers here only
# touch Vim's own window layout.

import autoload 'rex/cli.vim'
import autoload 'rex/ctx.vim'
import autoload 'rex/log.vim'

const keys: dict<string> = {left: 'h', right: 'l', up: 'k', down: 'j'}
const axes: dict<string> = {
  left: 'horizontal',
  right: 'horizontal',
  up: 'vertical',
  down: 'vertical',
}
# Moving the divider: right and down give the "before" part more space.
const steps: dict<number> = {left: -1, right: 1, up: -1, down: 1}
const min_ratio: float = 0.05
const max_ratio: float = 0.95

# Arguments waiting for the session id; one keypress at a time.
var pending: list<string> = []
# Focus history has no arguments, so it only needs to know a back is waiting.
var pending_back: bool = false

# Accepts "left", "h", "Left", " left " and returns "left" or "".
export def Direction(name: string): string
  var direction = tolower(trim(name))
  if has_key(keys, direction)
    return direction
  endif
  for [dir, key] in items(keys)
    if direction ==# key
      return dir
    endif
  endfor
  return ''
enddef

export def Amount(): number
  var amount = get(g:, 'rex_resize_amount', 5)
  if type(amount) == v:t_string
    var text: string = amount
    amount = str2nr(text)
  endif
  if type(amount) != v:t_number
    return 5
  endif
  var number: number = amount
  return number > 0 ? number : 5
enddef

def Wrap(): bool
  return get(g:, 'rex_focus_wrap', 0) ? true : false
enddef

# Focus: the Vim window in that direction, else the Rex pane next to us.
export def Focus(name: string)
  var direction = Direction(name)
  if direction == ''
    BadName(name)
    return
  endif
  if MoveInVim(direction)
    return
  endif
  var args = ['focus', direction]
  if Wrap()
    add(args, '--wrap')
  endif
  # rex focus needs the session; $REX_BLOCK only names it. One view call
  # resolves it for the rest of the session, so the usual cost is one call.
  if empty(ctx.Session())
    pending_back = false
    pending = args
    ctx.Refresh(AfterRefresh)
    return
  endif
  RunFocus(args)
enddef

def AfterRefresh(_view: dict<any>)
  if pending_back
    pending_back = false
    if empty(ctx.Session())
      Warn('back needs the session; :RexDoctor explains why it is missing')
      return
    endif
    RunBack()
    return
  endif
  var args = pending
  pending = []
  if empty(args)
    return
  endif
  if empty(ctx.Session())
    Warn('focus needs the session; :RexDoctor explains why it is missing')
    return
  endif
  RunFocus(args)
enddef

def RunFocus(args: list<string>)
  var argv = copy(args) + ['-s', ctx.Session()]
  cli.Run(argv, (r: cli.Result) => Report(r, argv))
enddef

# Resize: the Vim split in that direction, else the Rex split at the edge.
export def Resize(name: string, amount: number = 0)
  var direction = Direction(name)
  if direction == ''
    BadName(name)
    return
  endif
  var step = amount > 0 ? amount : Amount()
  if ResizeInVim(direction, step)
    return
  endif
  ctx.Refresh((view: dict<any>) => RexResize(view, direction, step))
enddef

# Swap our Vim pane with the Rex pane in that direction, when there is one.
export def Swap(name: string)
  var direction = Direction(name)
  if direction == ''
    BadName(name)
    return
  endif
  ctx.Refresh((view: dict<any>) => RexSwap(view, direction))
enddef

# Back: the Rex block that had focus before this one. The server keeps the
# focus history of the caller, so this needs no client and no state of ours.
export def Back()
  if !ctx.InRex()
    Warn('RexBack needs a Rex pane')
    return
  endif
  if empty(ctx.Session())
    # A focus waiting for the session is dropped: the last key wins.
    pending = []
    pending_back = true
    ctx.Refresh(AfterRefresh)
    return
  endif
  RunBack()
enddef

# Close the Vim window first; closing the Rex block is the last resort.
export def Close()
  if winnr('$') > 1
    close
    return
  endif
  if !ctx.InRex()
    echomsg 'vim-rex: RexClose would close the last window; refused outside a Rex pane'
    return
  endif
  var args = ['block', 'close', ctx.Block()]
  cli.Run(args, (r: cli.Result) => Report(r, args))
enddef

# Zoom the Rex pane to fill its window, or back.
export def Zoom()
  if !ctx.InRex()
    echomsg 'vim-rex: RexZoom needs a Rex pane'
    return
  endif
  ctx.Refresh((view: dict<any>) => RexZoom(view))
enddef

# Vim side ---------------------------------------------------------------

def MoveInVim(direction: string): bool
  var key = keys[direction]
  if winnr(key) == winnr()
    return false
  endif
  execute 'wincmd ' .. key
  return true
enddef

# Shrink the neighbouring Vim window by {amount}: the border moves our way.
def ResizeInVim(direction: string, amount: number): bool
  var key = keys[direction]
  if winnr(key) == winnr()
    return false
  endif
  var here = win_getid()
  execute 'wincmd ' .. key
  if direction ==# 'left' || direction ==# 'right'
    execute 'vertical resize ' .. max([winwidth(0) - amount, 1])
  else
    execute 'resize ' .. max([winheight(0) - amount, 1])
  endif
  win_gotoid(here)
  return true
enddef

# Rex side ---------------------------------------------------------------

def RexResize(view: dict<any>, direction: string, amount: number)
  if empty(view)
    Warn('cannot resize: no session view (see :RexDoctor)')
    return
  endif
  var payload = ResizePayload(view, ctx.Block(), direction, amount)
  if empty(payload)
    Warn('nothing to resize ' .. direction .. ' of this pane')
    return
  endif
  var args = ['api', 'call', '-s', Session(view), 'session.resize_pane', json_encode(payload)]
  cli.Run(args, (r: cli.Result) => Report(r, args))
enddef

def RexSwap(view: dict<any>, direction: string)
  if empty(view)
    Warn('cannot swap: no session view (see :RexDoctor)')
    return
  endif
  var our = ctx.Block()
  var other = Neighbour(view, our, direction)
  if other == ''
    Warn('no Rex pane to swap with on the ' .. direction)
    return
  endif
  var args = ['swap', our, other]
  cli.Run(args, (r: cli.Result) => Report(r, args))
enddef

def RunBack()
  var args = ['api', 'call', '-s', ctx.Session(), 'focus_history.reverse', '{}']
  cli.Run(args, (r: cli.Result) => BackDone(r, args))
enddef

def BackDone(r: cli.Result, args: list<string>)
  if !r.Ok()
    log.Fail(cli.Argv(args), r.code, r.err)
    return
  endif
  # reversed is false at the end of the history; focus stays where it is.
  var flag = get(ctx.Decode(r.out), 'reversed', false)
  if type(flag) == v:t_bool && flag
    return
  endif
  Warn('no earlier Rex pane to go back to')
enddef

def RexZoom(view: dict<any>)
  var zoomed = empty(view) ? false : Zoomed(view, ctx.Block())
  var args = ['zoom', zoomed ? '--off' : '--on', '-b', ctx.Block()]
  cli.Run(args, (r: cli.Result) => Report(r, args))
enddef

def Session(view: dict<any>): string
  var id = get(view, 'session_id', '')
  return type(id) == v:t_string && !empty(id) ? id : ctx.Session()
enddef

# The input for session.resize_pane: the nearest split on this axis that
# contains our block, moved by {amount} percent and clamped.
export def ResizePayload(view: dict<any>, block: string, direction: string,
  amount: number): dict<any>
  var window = ActiveWindow(view)
  if empty(window)
    return {}
  endif
  var zoomed = get(window, 'zoomed_block_id', '')
  if type(zoomed) == v:t_string && !empty(zoomed)
    return {}
  endif
  var axis = axes[direction]
  for layer in get(window, 'layers', [])
    var node: dict<any> = layer.layout
    if empty(node)
      continue
    endif
    var split = Divider(node, block, axis)
    if empty(split)
      continue
    endif
    var ratio: float = GetFloat(split, 'ratio', 0.5) + steps[direction] * amount / 100.0
    ratio = ratio < min_ratio ? min_ratio : ratio
    ratio = ratio > max_ratio ? max_ratio : ratio
    return {
      session_id: Session(view),
      direction: get(split, 'direction', axis),
      before_block_id: FirstBlock(split.before),
      after_block_id: FirstBlock(split.after),
      ratio: ratio,
    }
  endfor
  return {}
enddef

# The split on {axis} closest to {block} that still contains it.
export def Divider(node: dict<any>, block: string, axis: string): dict<any>
  if empty(node)
    return {}
  endif
  if !empty(get(node, 'block_id', ''))
    return {}
  endif
  var split = get(node, 'split', {})
  if empty(split)
    return {}
  endif
  if !Contains(split.before, block) && !Contains(split.after, block)
    return {}
  endif
  # Closest first: recurse into the side that holds the block.
  var inner = Contains(split.before, block)
    ? Divider(get(split, 'before', {}), block, axis)
    : Divider(get(split, 'after', {}), block, axis)
  if !empty(inner)
    return inner
  endif
  return get(split, 'direction', '') ==# axis ? split : {}
enddef

export def Contains(node: dict<any>, block: string): bool
  if empty(node)
    return false
  endif
  if get(node, 'block_id', '') ==# block
    return true
  endif
  var split = get(node, 'split', {})
  if empty(split)
    return false
  endif
  return Contains(get(split, 'before', {}), block)
    || Contains(get(split, 'after', {}), block)
enddef

export def FirstBlock(node: dict<any>): string
  if empty(node)
    return ''
  endif
  var block = get(node, 'block_id', '')
  if !empty(block)
    return block
  endif
  var split = get(node, 'split', {})
  if empty(split)
    return ''
  endif
  return FirstBlock(get(split, 'before', {}))
enddef

# Every block in a layer's layout with its rectangle, as {id, rect}.
export def Blocks(node: dict<any>): list<dict<any>>
  var found: list<dict<any>> = []
  if empty(node)
    return found
  endif
  var block = get(node, 'block_id', '')
  if !empty(block)
    add(found, {id: block, rect: get(node, 'rect', [])})
    return found
  endif
  var split = get(node, 'split', {})
  if empty(split)
    return found
  endif
  found += Blocks(get(split, 'before', {}))
  found += Blocks(get(split, 'after', {}))
  return found
enddef

# The block next to {block} in {direction}, by geometry: the nearest one that
# lies wholly beyond that edge and overlaps the most.
export def Neighbour(view: dict<any>, block: string, direction: string): string
  var window = ActiveWindow(view)
  if empty(window)
    return ''
  endif
  for layer in get(window, 'layers', [])
    var layout: dict<any> = layer.layout
    if empty(layout) || !Contains(layout, block)
      continue
    endif
    var panes = Blocks(layout)
    var source: dict<any> = {}
    for pane in panes
      if pane.id ==# block
        source = pane
      endif
    endfor
    if empty(source)
      return ''
    endif
    var best = ''
    var best_score = -1.0
    for pane in panes
      if pane.id ==# block
        continue
      endif
      var score = Score(source.rect, pane.rect, direction)
      if score > best_score
        best_score = score
        best = pane.id
      endif
    endfor
    return best
  endfor
  return ''
enddef

# Overlap along the axis shared with the direction, minus the distance beyond
# the edge; 0 or less means this pane is not that way.
export def Score(source: list<any>, other: list<any>, direction: string): float
  if len(source) < 4 || len(other) < 4
    return -1.0
  endif
  var sx = Num(source[0])
  var sy = Num(source[1])
  var sw = Num(source[2])
  var sh = Num(source[3])
  var ox = Num(other[0])
  var oy = Num(other[1])
  var ow = Num(other[2])
  var oh = Num(other[3])
  var s: list<float> = [sx, sy, sx + sw, sy + sh]
  var o: list<float> = [ox, oy, ox + ow, oy + oh]
  var beyond: bool
  var distance: float
  if direction ==# 'left'
    beyond = o[2] <= s[0] + 0.000001
    distance = s[0] - o[2]
  elseif direction ==# 'right'
    beyond = o[0] >= s[2] - 0.000001
    distance = o[0] - s[2]
  elseif direction ==# 'up'
    beyond = o[3] <= s[1] + 0.000001
    distance = s[1] - o[3]
  else
    beyond = o[1] >= s[3] - 0.000001
    distance = o[1] - s[3]
  endif
  if !beyond
    return -1.0
  endif
  # Overlap on the perpendicular axis decides first, then the smaller gap.
  var overlap: float
  if direction ==# 'left' || direction ==# 'right'
    overlap = Min([s[3], o[3]]) - Max([s[1], o[1]])
  else
    overlap = Min([s[2], o[2]]) - Max([s[0], o[0]])
  endif
  if overlap <= 0.000001
    return -1.0
  endif
  return overlap - distance
enddef

export def ActiveWindow(view: dict<any>): dict<any>
  var active = get(view, 'active_window_id', '')
  for window in get(view, 'windows', [])
    if get(window, 'window_id', '') ==# active
      return window
    endif
  endfor
  return {}
enddef

export def Zoomed(view: dict<any>, block: string): bool
  var window = ActiveWindow(view)
  if empty(window)
    return false
  endif
  var zoomed = get(window, 'zoomed_block_id', '')
  return type(zoomed) == v:t_string && zoomed ==# block
enddef

def Min(values: list<float>): float
  var result = values[0]
  for value in values
    result = value < result ? value : result
  endfor
  return result
enddef

def Max(values: list<float>): float
  var result = values[0]
  for value in values
    result = value > result ? value : result
  endfor
  return result
enddef

def GetFloat(dict: dict<any>, key: string, fallback: float): float
  var value = get(dict, key, fallback)
  if type(value) == v:t_float
    var number: float = value
    return number
  endif
  if type(value) == v:t_number
    var whole: number = value
    return whole * 1.0
  endif
  return fallback
enddef

# JSON gives whole numbers for whole rectangles; the geometry works in floats.
def Num(value: any): float
  if type(value) == v:t_float
    var number: float = value
    return number
  endif
  if type(value) == v:t_number
    var whole: number = value
    return whole * 1.0
  endif
  return 0.0
enddef

# Reporting --------------------------------------------------------------

def Report(r: cli.Result, args: list<string>)
  if r.Ok()
    return
  endif
  log.Fail(cli.Argv(args), r.code, r.err)
enddef

def Warn(message: string)
  log.Add('warn', message)
  echomsg 'vim-rex: ' .. message
enddef

def BadName(name: string)
  Warn(printf('not a direction: %s (use left, right, up or down)', string(name)))
enddef
