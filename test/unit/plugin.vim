vim9script
# Loading the plugin: outside Rex, inside a synthetic conflict, and twice.
# Each case runs in its own Vim, because loading is a one-shot decision.

import autoload 'rex_test.vim' as t

t.Suite('plugin')

const here = fnamemodify(resolve(expand('<sfile>:p')), ':h')
const root = fnamemodify(here, ':h:h')

def Load(mode: string): dict<any>
  var report = tempname()
  $VIM_REX_ROOT = root
  $VIM_REX_LOAD_MODE = mode
  $VIM_REX_LOAD_REPORT = report
  var command = join(mapnew(['vim', '-u', 'NONE', '-N', '-es', '-S',
    here .. '/../fixtures/load-plugin.vim'], (_, arg) => shellescape(arg)), ' ')
  var out = systemlist(command)
  var answers: dict<any> = {}
  if !filereadable(report)
    answers.error = join(out, "\n")
    return answers
  endif
  for line in readfile(report)
    var key = matchstr(line, '^[^=]*')
    answers[key] = substitute(line, '^[^=]*=', '', '')
  endfor
  delete(report)
  return answers
enddef

def CleanLoadOutsideRex()
  var got = Load('clean')
  t.Eq('1', get(got, 'loaded', ''), 'the guard variable is set')
  t.Eq('2', get(got, 'doctor', ''), ':RexDoctor exists')
  t.Eq('2', get(got, 'info', ''), ':RexInfo exists')
  t.Eq('2', get(got, 'log', ''), ':RexLog exists')
  t.Eq('0', get(got, 'conflicts', ''), 'no conflict variable')
  t.Eq('0', get(got, 'errors', ''), 'no errors: ' .. get(got, 'messages', ''))
  # Which hints fire depends on the Vim build (older ones lack getregion());
  # what matters is that something is said, once per distinct message.
  t.Match('^[1-9]', get(got, 'hints', ''), 'at least one hint: ' .. get(got, 'messages', ''))
  t.Eq('0', get(got, 'hint_dupes', ''), 'no hint is repeated')
  t.Match('rex CLI not found\|not inside a Rex pane', get(got, 'messages', ''))
enddef

def ConflictDefinesNothing()
  var got = Load('conflict')
  t.Eq('0', get(got, 'loaded', ''), 'the guard variable is not set')
  t.Eq('0', get(got, 'doctor', ''), ':RexDoctor is not defined')
  t.Eq('0', get(got, 'log', ''), ':RexLog is not defined')
  t.Match('[1-9]', get(got, 'conflicts', ''), 'the clash is recorded for inspection')
  t.Match('g:loaded_rex', get(got, 'messages', ''), 'the message names the clash')
  t.Match(':Rex', get(got, 'messages', ''), 'the message names the command')
enddef

def LoadsInsideAPane()
  var got = Load('pane')
  t.Eq('1', get(got, 'loaded', ''), 'the plugin loads inside a Rex pane')
  t.Eq('0', get(got, 'errors', ''), 'no errors: ' .. get(got, 'messages', ''))
  t.Eq('0', get(got, 'conflicts', ''), 'no conflict inside a pane')
  t.NotMatch('not inside a Rex pane', get(got, 'messages', ''),
    'the outside-Rex hint is not raised inside a pane')
enddef

def SecondLoadIsQuiet()
  var got = Load('twice')
  t.Eq('1', get(got, 'loaded', ''), 'still loaded')
  t.Eq('0', get(got, 'errors', ''), 'no errors: ' .. get(got, 'messages', ''))
  t.Eq('0', get(got, 'hint_dupes', ''), 'loading twice does not repeat a hint')
  t.Eq('0', get(got, 'conflicts', ''), 'a second load does not conflict with itself')
enddef

t.Test('plugin: loads outside Rex with one hint', CleanLoadOutsideRex)
t.Test('plugin: loads inside a Rex pane', LoadsInsideAPane)
t.Test('plugin: a foreign :Rex stops the load', ConflictDefinesNothing)
t.Test('plugin: a second load is quiet', SecondLoadIsQuiet)
