-- vim-rex, Rex half.
--
-- Key bindings and actions on the Rex side of navigation. Vim owns the keys
-- while a Vim pane has focus, so every binding here returns false when the
-- focused block is Vim and the key falls through to the editor unchanged.
--
-- Install (in ~/.config/rex/init.lua):
--
--   local vim_rex = dofile(vim.fn.expand('~/.vim/pack/plugins/start/vim-rex/rex/vim_rex.lua'))
--   vim_rex.setup()
--
-- Every option has a switch: setup({ focus = false }) leaves the defaults alone.

local M = {}

local VIM = { vim = true, nvim = true }
local DIRECTIONS = { left = true, right = true, up = true, down = true }
local AXIS = { left = 'horizontal', right = 'horizontal', up = 'vertical', down = 'vertical' }
local STEP = { left = -1, right = 1, up = -1, down = 1 }
local EPSILON = 1e-6
local MIN_RATIO = 0.05
local MAX_RATIO = 1 - MIN_RATIO

-- Is the focused block running a Vim? Then it owns the keys, not us.
local function is_vim(block_id)
  if block_id == nil then return false end
  local ok, process = pcall(rex.block.call, 'com.superlogical.terminal', 'process', { block_id = block_id })
  if not ok or process == nil or process.foreground == nil then return false end
  return VIM[process.foreground.name] == true
end

local function active_window()
  local view = rex.session.view({})

  for _, window in ipairs(view.windows or {}) do
    if window.window_id == view.active_window_id then return window end
  end
end

local function zoomed(window)
  return window ~= nil and window.zoomed_block_id ~= nil
end

-- Every block in the window's tiled layer, as { id, min_x, min_y, max_x, max_y }.
local function panes_of(window, block_id)
  for _, layer in ipairs(window.layers or {}) do
    if layer.layout ~= nil then
      local panes = {}
      local source = nil

      local function walk(node)
        if node.block_id then
          local x, y, w, h = node.rect[1], node.rect[2], node.rect[3], node.rect[4]
          local pane = { id = node.block_id, min_x = x, min_y = y, max_x = x + w, max_y = y + h }
          panes[#panes + 1] = pane

          if pane.id == block_id then source = pane end
        elseif node.split then
          walk(node.split.before)
          walk(node.split.after)
        end
      end

      walk(layer.layout)

      if source then return panes, source end
    end
  end
end

-- The pane next to {source} in {direction}: wholly beyond that edge, overlapping
-- on the other axis, nearest first.
local function neighboring_pane(panes, source, direction)
  local best, best_overlaps, best_distance, best_gap

  for _, pane in ipairs(panes) do
    local empty = pane.max_x <= pane.min_x or pane.max_y <= pane.min_y

    if pane ~= source and not empty then
      local beyond, distance

      if direction == 'left' then
        beyond = pane.max_x <= source.min_x + EPSILON
        distance = source.min_x - pane.max_x
      elseif direction == 'right' then
        beyond = pane.min_x >= source.max_x - EPSILON
        distance = pane.min_x - source.max_x
      elseif direction == 'up' then
        beyond = pane.max_y <= source.min_y + EPSILON
        distance = source.min_y - pane.max_y
      else
        beyond = pane.min_y >= source.max_y - EPSILON
        distance = pane.min_y - source.max_y
      end

      if beyond then
        local lo, hi, source_lo, source_hi

        if direction == 'left' or direction == 'right' then
          lo, hi = pane.min_y, pane.max_y
          source_lo, source_hi = source.min_y, source.max_y
        else
          lo, hi = pane.min_x, pane.max_x
          source_lo, source_hi = source.min_x, source.max_x
        end

        local overlaps = math.max(math.min(hi, source_hi) - math.max(lo, source_lo), 0) > EPSILON
        local gap = math.max(math.max(lo, source_lo) - math.min(hi, source_hi), 0)
        distance = math.max(distance, 0)

        local better

        if best == nil then
          better = true
        elseif overlaps ~= best_overlaps then
          better = overlaps
        elseif distance < best_distance - EPSILON then
          better = true
        else
          better = math.abs(distance - best_distance) <= EPSILON and gap < best_gap - EPSILON
        end

        if better then
          best = pane
          best_overlaps = overlaps
          best_distance = distance
          best_gap = gap
        end
      end
    end
  end

  return best and best.id
end

local function swap_blocks(direction)
  if not DIRECTIONS[direction] then return end

  local window = active_window()
  if window == nil or zoomed(window) then return end

  local panes, from = panes_of(window, window.focused_block_id)
  if not from then return true end

  local to = neighboring_pane(panes, from, direction)
  if to then rex.session.swap_blocks({ block_id = from.id, other_block_id = to }) end

  return true
end

local function first_block(node)
  if node.block_id then return node.block_id end
  if node.split then return first_block(node.split.before) end
  return nil
end

local contains

contains = function(node, block_id)
  if node == nil then return false end
  if node.block_id then return node.block_id == block_id end
  if node.split == nil then return false end
  return contains(node.split.before, block_id) or contains(node.split.after, block_id)
end

-- The nearest split on {axis} that still contains {block_id}.
local function divider(node, block_id, axis)
  if node == nil or node.block_id or node.split == nil then return nil end

  local split = node.split
  local inner = divider(split.before, block_id, axis) or divider(split.after, block_id, axis)
  if inner then return inner end

  local holds = contains(split.before, block_id) or contains(split.after, block_id)
  if holds and split.direction == axis then return split end

  return nil
end

local function resize_split(direction, amount)
  if not DIRECTIONS[direction] then return end

  local window = active_window()
  if window == nil or zoomed(window) then return end

  local split = nil

  for _, layer in ipairs(window.layers or {}) do
    if split == nil and layer.layout ~= nil then
      split = divider(layer.layout, window.focused_block_id, AXIS[direction])
    end
  end

  if split == nil then return true end

  local ratio = split.ratio + STEP[direction] * amount / 100
  ratio = math.min(math.max(ratio, MIN_RATIO), MAX_RATIO)

  rex.session.resize_pane({
    direction = split.direction,
    before_block_id = first_block(split.before),
    after_block_id = first_block(split.after),
    ratio = ratio,
  })

  return true
end

-- Actions ---------------------------------------------------------------

local function action_focus(ctx, direction, wrap)
  if is_vim(ctx.block_id) then return false end
  if not DIRECTIONS[direction] then return end
  if zoomed(active_window()) then return true end

  rex.session.focus_direction({ direction = direction, wrap = wrap })
  return true
end

local function action_move(ctx, direction)
  if is_vim(ctx.block_id) then return false end
  return swap_blocks(direction)
end

local function action_resize(ctx, direction, amount)
  if is_vim(ctx.block_id) then return false end
  return resize_split(direction, amount)
end

local function action_close(ctx)
  if is_vim(ctx.block_id) then return false end
  rex.call('block.close', { session_id = ctx.session_id, block_id = ctx.block_id })
  return true
end

-- Best-effort conflict report. rex.bindings() answers with whatever the server
-- has resolved so far, so a binding made earlier in the file is visible and one
-- made later is not; nothing here depends on the answer to work.
local function keys_of(keys)
  if type(keys) == 'table' then return keys end
  local list = {}
  for part in tostring(keys):gmatch('[^+]+') do list[#list + 1] = part end
  return list
end

local function same_keys(a, b)
  local left, right = keys_of(a), keys_of(b)
  if #left ~= #right then return false end
  for i = 1, #left do
    if left[i] ~= right[i] then return false end
  end
  return true
end

local function say(level, message)
  if type(rex.log) == 'function' then
    pcall(rex.log, level, message)
  end
end

local function existing_binding(keys)
  if type(rex.bindings) ~= 'function' then return nil end
  local ok, answer = pcall(rex.bindings, {})
  if not ok or type(answer) ~= 'table' then return nil end
  local bindings = answer.bindings or answer[1]
  if type(bindings) ~= 'table' then return nil end
  for _, entry in ipairs(bindings) do
    if type(entry) == 'table' and same_keys(entry.keys or entry, keys) then return entry end
  end
  return nil
end

-- Binding a key that already has a binding is the interesting part: this plugin
-- never silently takes one away from the user's own configuration.
local function bind(keys, run, on_conflict)
  local found = existing_binding(keys)

  if found then
    local source = found.source or 'the configuration file'

    if on_conflict == 'skip' then
      say('info', ('%s is already bound in %s; vim-rex left it alone'):format(tostring(keys), source))
      return
    end
    if on_conflict == 'warn' then
      say('warn', ('%s is already bound in %s; vim-rex binds it anyway'):format(tostring(keys), source))
    end
  end

  rex.bind(keys, run)
end

function M.setup(opts)
  opts = opts or {}

  local focus_wrap = opts.focus_wrap == true
  local resize_amount = opts.resize_amount or 5
  local on_conflict = opts.on_conflict or 'skip'
  local close_key = (opts.close == nil or opts.close == true) and 'cmd+w' or opts.close

  if opts.focus ~= false then
    bind(opts.focus_left or 'opt+cmd+left', function(ctx) return action_focus(ctx, 'left', focus_wrap) end, on_conflict)
    bind(opts.focus_down or 'opt+cmd+down', function(ctx) return action_focus(ctx, 'down', focus_wrap) end, on_conflict)
    bind(opts.focus_up or 'opt+cmd+up', function(ctx) return action_focus(ctx, 'up', focus_wrap) end, on_conflict)
    bind(opts.focus_right or 'opt+cmd+right', function(ctx) return action_focus(ctx, 'right', focus_wrap) end, on_conflict)
  end

  if opts.move ~= false then
    bind(opts.move_left or 'shift+opt+cmd+left', function(ctx) return action_move(ctx, 'left') end, on_conflict)
    bind(opts.move_down or 'shift+opt+cmd+down', function(ctx) return action_move(ctx, 'down') end, on_conflict)
    bind(opts.move_up or 'shift+opt+cmd+up', function(ctx) return action_move(ctx, 'up') end, on_conflict)
    bind(opts.move_right or 'shift+opt+cmd+right', function(ctx) return action_move(ctx, 'right') end, on_conflict)
  end

  if opts.resize ~= false then
    bind(opts.resize_left or 'ctrl+opt+cmd+left', function(ctx) return action_resize(ctx, 'left', resize_amount) end, on_conflict)
    bind(opts.resize_down or 'ctrl+opt+cmd+down', function(ctx) return action_resize(ctx, 'down', resize_amount) end, on_conflict)
    bind(opts.resize_up or 'ctrl+opt+cmd+up', function(ctx) return action_resize(ctx, 'up', resize_amount) end, on_conflict)
    bind(opts.resize_right or 'ctrl+opt+cmd+right', function(ctx) return action_resize(ctx, 'right', resize_amount) end, on_conflict)
  end

  if close_key then
    bind(close_key, function(ctx) return action_close(ctx) end, on_conflict)
  end

  -- Called from Vim as `rex do vim_rex_focus direction=left`.
  rex.action({
    name = 'vim_rex_focus',
    title = 'Focus Neighbouring Rex Pane',
    args = { direction = 'string' },
    run = function(ctx, args) rex.session.focus_direction({ direction = args.direction, wrap = focus_wrap }) end,
  })

  rex.action({
    name = 'vim_rex_move',
    title = 'Move Rex Pane',
    args = { direction = 'string' },
    run = function(_, args) swap_blocks(args.direction) end,
  })

  rex.action({
    name = 'vim_rex_resize',
    title = 'Resize Rex Split',
    args = { direction = 'string', amount = 'number?' },
    run = function(_, args) resize_split(args.direction, args.amount or resize_amount) end,
  })

  rex.action({
    name = 'vim_rex_close',
    title = 'Close Rex Pane',
    args = {},
    run = function(ctx) rex.call('block.close', { session_id = ctx.session_id, block_id = ctx.block_id }) end,
  })
end

-- Exposed for tests: `rex config check` loads the file, the unit tests can call
-- these with a fake session view.
M._divider = divider
M._first_block = first_block
M._neighboring_pane = neighboring_pane
M._contains = contains

return M
