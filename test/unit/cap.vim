vim9script
# Capability probe: the table other modules read instead of calling has().

import autoload 'rex_test.vim' as t
import autoload 'rex/cap.vim'

t.Suite('cap')

def Full(): dict<any>
  var caps: dict<any> = {}
  caps.vim9 = true
  caps.unix = true
  caps.jobs = true
  caps.timers = true
  caps.echoraw = true
  caps.popupwin = true
  caps.getregion = true
  caps.matchfuzzy = true
  caps.rex = true
  caps.block = true
  caps.server = false
  caps.gui = false
  caps.version = '9.2'
  return caps
enddef

def ProbeMatchesThisVim()
  var caps = cap.Probe()
  t.True(caps.vim9, 'Vim9script is on where the tests run')
  t.True(caps.jobs, '+job is on where the tests run')
  t.Eq(printf('%d.%d', v:version / 100, v:version % 100), caps.version, 'version comes from v:version')
  t.Eq(!empty(exepath(cap.RexBin())), caps.rex, 'rex is probed from the executable path')
enddef

def GetIsCached()
  # This test needs a known environment: run from inside a Rex pane, $REX_BLOCK
  # is already set and the first probe is not the empty one it assumes.
  var saved_block = $REX_BLOCK
  $REX_BLOCK = ''
  cap.Reset()
  var first = cap.Get()
  $REX_BLOCK = 'block:from-test'
  var second = cap.Get()
  t.Eq(first, second, 'the table is cached until Reset()')
  t.False(second.block, 'the cached table keeps the probed value')
  cap.Reset()
  t.True(cap.Get().block, 'a fresh probe sees the new environment')
  $REX_BLOCK = saved_block
  cap.Reset()
enddef

def NoNotesWhenEverythingIsOn()
  t.Eq([], cap.Notes(Full()), 'a fully capable session has nothing to report')
enddef

def MissingRexExplainsItself()
  var caps = Full()
  caps.rex = false
  var notes = cap.Notes(caps)
  t.Eq(1, len(notes), 'one note for a missing rex CLI')
  t.Match('rex CLI not found', notes[0])
enddef

def OutsideRexSaysSo()
  var caps = Full()
  caps.block = false
  var notes = cap.Notes(caps)
  t.Eq(1, len(notes), 'one note outside a Rex pane')
  t.Match('not inside a Rex pane', notes[0])
enddef

def MissingRexHidesTheBlockNote()
  var caps = Full()
  caps.rex = false
  caps.block = false
  var notes = cap.Notes(caps)
  t.Eq(1, len(notes), 'the rex note wins when both are missing')
  t.Match('rex CLI not found', notes[0])
enddef

def DegradationsAreNamed()
  var caps = Full()
  caps.vim9 = false
  caps.unix = false
  caps.jobs = false
  caps.timers = false
  caps.echoraw = false
  caps.gui = true
  caps.popupwin = false
  caps.getregion = false
  caps.matchfuzzy = false
  var notes = cap.Notes(caps)
  t.Eq(9, len(notes), 'every missing feature has a note')
  for pattern in ['Vim9script', 'unix-like', 'no +job', 'no +timers', 'echoraw',
        'GUI Vim', 'no popupwin', 'no getregion', 'no matchfuzzy']
    t.True(len(filter(copy(notes), (_, n) => n =~# pattern)) == 1,
      'note present: ' .. pattern)
  endfor
enddef

def EnabledListsOnFeatures()
  var caps = Full()
  caps.popupwin = false
  var names = cap.Enabled(caps)
  t.Eq(['block', 'echoraw', 'getregion', 'job', 'matchfuzzy', 'rex', 'timers',
    'unix', 'vim9script'], names, 'enabled features are sorted and complete')
enddef

def RexBinHonoursTheSetting()
  var saved = get(g:, 'rex_bin', 'rex')
  g:rex_bin = '/opt/rex/bin/rex'
  t.Eq('/opt/rex/bin/rex', cap.RexBin(), 'g:rex_bin is honoured')
  g:rex_bin = ''
  t.Eq('rex', cap.RexBin(), 'an empty setting falls back to rex')
  unlet g:rex_bin
  g:rex_bin = saved
enddef

t.Test('cap: probe mirrors this Vim', ProbeMatchesThisVim)
t.Test('cap: Get() caches until Reset()', GetIsCached)
t.Test('cap: nothing to report when everything is on', NoNotesWhenEverythingIsOn)
t.Test('cap: a missing rex CLI is explained', MissingRexExplainsItself)
t.Test('cap: outside Rex is explained', OutsideRexSaysSo)
t.Test('cap: the rex note wins over the block note', MissingRexHidesTheBlockNote)
t.Test('cap: every degradation is named', DegradationsAreNamed)
t.Test('cap: Enabled() lists what is on', EnabledListsOnFeatures)
t.Test('cap: g:rex_bin is honoured', RexBinHonoursTheSetting)
