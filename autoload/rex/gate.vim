vim9script
# Startup conflict probe. Runs before this plugin defines anything, because a
# silent clash with another Rex plugin is worse than not loading at all.
#
# Policy: g:vim_rex_conflict_policy is 'abort' (default), 'warn' or 'ignore'.
# 'abort' defines nothing and leaves g:vim_rex_conflict behind for inspection.
# The setting is documented as unsupported to depend on.

import autoload 'rex/log.vim'

# Every name this plugin defines. Each milestone extends the lists, so a future
# clash is reported before the name exists.
const commands: list<string> = [
  'Rex', 'RexInfo', 'RexLog', 'RexDoctor',
  'RexFocus', 'RexResize', 'RexSwap', 'RexClose', 'RexBack', 'RexZoom',
  'RexFocusLeft', 'RexFocusDown', 'RexFocusUp', 'RexFocusRight',
  'RexResizeLeft', 'RexResizeDown', 'RexResizeUp', 'RexResizeRight',
  'RexTarget', 'RexSend', 'RexRef', 'RexSnippet',
  'RexComment', 'RexComments', 'RexCommentsSend',
  'RexSplit', 'RexRun', 'RexTerm', 'RexCapture', 'RexFloat', 'RexLabel',
]
const functions: list<string> = ['rex#statusline', 'rex#tick']
const plugs: list<string> = [
  '<Plug>(rex-nav-left)', '<Plug>(rex-nav-down)',
  '<Plug>(rex-nav-up)', '<Plug>(rex-nav-right)',
  '<Plug>(rex-resize-left)', '<Plug>(rex-resize-down)',
  '<Plug>(rex-resize-up)', '<Plug>(rex-resize-right)',
  '<Plug>(rex-swap-left)', '<Plug>(rex-swap-down)',
  '<Plug>(rex-swap-up)', '<Plug>(rex-swap-right)',
  '<Plug>(rex-close)', '<Plug>(rex-back)', '<Plug>(rex-zoom)',
  '<Plug>(rex-target)', '<Plug>(rex-ref)', '<Plug>(rex-snippet)',
  '<Plug>(rex-comment)', '<Plug>(rex-comments)',
  '<Plug>(rex-split)', '<Plug>(rex-capture)', '<Plug>(rex-float)',
]
const groups: list<string> = ['vim_rex']
const guards: list<string> = ['loaded_rex']

# Markers of other Rex plugins. Not a clash: we load, and the user is told once
# that keys or commands may overlap.
const overlaps: dict<string> = {
  loaded_vim_rex_navigator: 'pankrashin/vim-rex-navigator',
  loaded_rex_navigator: 'baggiponte/rex-navigator.nvim',
  loaded_rex_nvim: 'Neovim Rex plugins',
}

const policies: list<string> = ['abort', 'warn', 'ignore']

var probed: list<dict<any>> = []
var result: bool = true

# One probe, one answer: plugin/rex.vim calls Allowed() exactly once.
export def Allowed(): bool
  probed = Probe()
  var hard = Filled(filter(copy(probed), (_, c) => c.hard))
  var soft = filter(copy(probed), (_, c) => !c.hard)
  for clash in soft
    log.Once('info', printf('another Rex plugin is installed (%s): our keys and commands may overlap', clash.name))
  endfor
  if empty(hard)
    result = true
    return result
  endif
  g:vim_rex_conflict = hard
  var policy = Policy()
  if policy ==# 'ignore'
    log.Add('info', 'loading over ' .. Refusal())
    result = true
  elseif policy ==# 'warn'
    log.Add('warn', 'loading over ' .. Refusal())
    echomsg 'vim-rex: loading over ' .. Refusal()
    result = true
  else
    log.Add('warn', 'not loading: ' .. Refusal())
    result = false
  endif
  return result
enddef

# The one line plugin/rex.vim raises when Aborted() is true.
export def Refusal(): string
  var hard = filter(copy(probed), (_, c) => c.hard)
  return join(mapnew(hard, (_, c) => c.source == '' ? c.name : c.name .. ' (' .. c.source .. ')'), '; ')
enddef

# The clashes found by the last Allowed(), with sources. :RexDoctor prints them.
export def Clashes(): list<dict<any>>
  return Filled(copy(probed))
enddef

export def Policy(): string
  var policy = get(g:, 'vim_rex_conflict_policy', 'abort')
  if type(policy) != v:t_string
    return 'abort'
  endif
  var name: string = policy
  return index(policies, name) >= 0 ? name : 'abort'
enddef

export def Probe(): list<dict<any>>
  var found: list<dict<any>> = []
  for guard in guards
    if exists('g:' .. guard)
      add(found, {kind: 'guard', name: 'g:' .. guard, source: '', hard: true})
    endif
  endfor
  for name in commands
    if exists(':' .. name) == 2
      add(found, {kind: 'command', name: ':' .. name, source: '', what: 'command ' .. name, hard: true})
    endif
  endfor
  for name in functions
    if exists('*' .. name) == 1
      # No :verbose function here: it prints the whole body, and a verbose
      # listing walks back into the defining file (see AugroupSource).
      add(found, {kind: 'function', name: name .. '()', source: '', what: 'function ' .. name, hard: true})
    endif
  endfor
  for name in plugs
    for mode in ['n', 'x']
      if !empty(maparg(name, mode))
        add(found, {kind: 'map', name: name .. ' (' .. mode .. ')', source: '', what: mode .. 'map ' .. name, hard: true})
      endif
    endfor
  endfor
  for group in groups
    if exists('#' .. group)
      add(found, {kind: 'augroup', name: group, source: '', what: 'autocmd ' .. group, hard: true})
    endif
  endfor
  for [marker, plugin] in items(overlaps)
    if exists('g:' .. marker)
      add(found, {kind: 'overlap', name: plugin, source: 'g:' .. marker, hard: false})
    endif
  endfor
  return found
enddef

# Provenance is deliberately lazy: `:verbose` runs only when a conflict is
# reported or :RexDoctor asks, never during a clean load. While redirection is
# active — a startup script, `--cmd 'redir! > file'` — a verbose listing makes
# Vim re-read the defining source lines, and any line ending in a backslash
# (vim-sensible's DiffOrig, gitgutter, a user's vimrc) raises a storm of E10 for
# the user to dismiss. Measured on Vim 9.2.1611: with redir active the storm
# appears, without it nothing does.
def Filled(list: list<dict<any>>): list<dict<any>>
  for entry in list
    if entry.source == '' && has_key(entry, 'what')
      entry.source = Source(entry.what)
    endif
  endfor
  return list
enddef

# "Last set from ..." for something we did not define. Never called at load.
def Source(what: string): string
  var lines: list<string> = []
  try
    lines = split(execute('verbose ' .. what), "\n")
  catch
    return ''
  endtry
  for line in lines
    var source = matchstr(line, 'Last set from \zs.*')
    if !empty(source)
      return source
    endif
  endfor
  return ''
enddef

# Test seam: forget the last probe.
export def Reset()
  probed = []
  result = true
  if exists('g:vim_rex_conflict')
    unlet g:vim_rex_conflict
  endif
enddef
