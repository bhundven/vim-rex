vim9script
# Capability probe. This is the only file that calls has()/exists() to decide
# what the plugin can do; everything else reads the cached table.
#
# The table is a dict rather than a class: Vim 9.2 makes class members
# read-only outside the class, and tests need to build partial tables.
#
# Probing is offline: no subprocess, no Rex, no network. `rex` is probed with
# exepath(), which walks $PATH only.

# Kept in step with the release by release-please; see release-please-config.json.
export const version = '0.1.0' # x-release-please-version

var cached: dict<any> = {}
var probed: bool = false

export def Probe(): dict<any>
  return {
    vim9: has('vim9script'),
    unix: has('unix'),
    jobs: has('job'),
    timers: has('timers'),
    echoraw: exists('*echoraw'),
    gui: has('gui_running'),
    popupwin: has('popupwin'),
    getregion: exists('*getregion'),
    matchfuzzy: exists('*matchfuzzy'),
    rex: exists('*exepath') && !empty(exepath(RexBin())),
    block: !empty(Block()),
    server: !empty(Server()),
    version: VimVersion(),
  }
enddef

export def Get(): dict<any>
  if !probed
    cached = Probe()
    probed = true
  endif
  return cached
enddef

# Test seam: drop the cache so a test can probe a changed environment.
export def Reset()
  cached = {}
  probed = false
enddef

export def VimVersion(): string
  return printf('%d.%d', v:version / 100, v:version % 100)
enddef

export def RexBin(): string
  var bin = get(g:, 'rex_bin', 'rex')
  return type(bin) == v:t_string && !empty(bin) ? bin : 'rex'
enddef

export def Block(): string
  return Env('REX_BLOCK')
enddef

export def Server(): string
  return Env('REX_SERVER')
enddef

# getenv() returns v:null for a variable that is not set; callers want ''.
export def Env(name: string): string
  var value = getenv(name)
  return type(value) == v:t_string ? value : ''
enddef

# What each missing capability costs, in the order the user should read them.
# Notes are only ever shown once per session; see log.Once().
export def Notes(caps: dict<any>): list<string>
  var notes: list<string> = []
  if !caps.vim9
    add(notes, 'no Vim9script supported in this Vim: vim-rex cannot run here')
  endif
  if !caps.unix
    add(notes, 'unsupported platform: vim-rex needs a unix-like system and unix sockets')
  endif
  if !caps.rex
    add(notes, 'rex CLI not found: Rex commands do nothing (set g:rex_bin if it lives elsewhere)')
  elseif !caps.block
    add(notes, 'not inside a Rex pane: only the Vim side of navigation is available')
  endif
  if !caps.jobs
    add(notes, 'no +job: Rex calls block for a moment and there is no live event stream')
  endif
  if !caps.timers
    add(notes, 'no +timers: no debouncing, statuses refresh on CursorHold only')
  endif
  if !caps.echoraw
    add(notes, 'no echoraw(): Vim cannot report its status to Rex')
  endif
  if caps.gui
    add(notes, 'GUI Vim: status reporting to Rex is off, its escape sequences go nowhere')
  endif
  if !caps.popupwin
    add(notes, 'no popupwin: the target picker falls back to inputlist()')
  endif
  if !caps.getregion
    add(notes, 'no getregion(): visual selections are taken from marks, characterwise only')
  endif
  if !caps.matchfuzzy
    add(notes, 'no matchfuzzy(): filtering is case-insensitive substring matching')
  endif
  return notes
enddef

# The features that are actually on, for :RexDoctor.
export def Enabled(caps: dict<any>): list<string>
  var names: list<string> = []
  for [name, value] in items({
    vim9script: caps.vim9,
    unix: caps.unix,
    job: caps.jobs,
    timers: caps.timers,
    echoraw: caps.echoraw,
    popupwin: caps.popupwin,
    getregion: caps.getregion,
    matchfuzzy: caps.matchfuzzy,
    rex: caps.rex,
    block: caps.block,
    server: caps.server,
  })
    if value
      add(names, name)
    endif
  endfor
  return sort(names)
enddef
