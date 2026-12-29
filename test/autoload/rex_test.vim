vim9script
# Minimal test harness for headless Vim. No dependencies, no plugins.
#
# test/run.vim adds the repository and test/ to 'runtimepath', then sources
# test/unit/*.vim. A test file imports this file and uses:
#
#   import autoload 'rex_test.vim' as t
#   t.Suite('cap')
#   def TestProbe()
#     t.Eq(2, 1 + 1, 'math works')
#   enddef
#   t.Test('cap: probe reports features', TestProbe)
#
# Assertions throw; Test() catches, records, and keeps going. Report() returns
# the lines to print and Failed() the exit status to use.

var suites: list<string> = []
var failures: list<string> = []
var skips: list<string> = []
var passes: number = 0
var current: string = ''
var case_name: string = ''

export def Suite(name: string)
  current = name
  add(suites, name)
enddef

def Where(): string
  return case_name
enddef

export def Test(name: string, Case: func(): void)
  case_name = name
  try
    Case()
    passes += 1
  catch /^VIM_TEST_SKIP:/
    add(skips, printf('%s (%s)', Where(), substitute(v:exception, '^VIM_TEST_SKIP: ', '', '')))
  catch
    add(failures, printf('%s\n      %s\n      at %s', Where(), v:exception, v:throwpoint))
  endtry
  case_name = ''
enddef

export def Skip(reason: string)
  throw 'VIM_TEST_SKIP: ' .. reason
enddef

# Assertions ----------------------------------------------------------------

export def Eq(expected: any, actual: any, msg: string = '')
  if expected == actual
    return
  endif
  Assert(printf('%s: expected %s, got %s', Label(msg, 'Eq'), string(expected), string(actual)))
enddef

export def Neq(unexpected: any, actual: any, msg: string = '')
  if unexpected != actual
    return
  endif
  Assert(printf('%s: did not expect %s', Label(msg, 'Neq'), string(unexpected)))
enddef

export def True(value: any, msg: string = '')
  if value
    return
  endif
  Assert(printf('%s: expected a true value, got %s', Label(msg, 'True'), string(value)))
enddef

export def False(value: any, msg: string = '')
  if !value
    return
  endif
  Assert(printf('%s: expected a false value, got %s', Label(msg, 'False'), string(value)))
enddef

export def Match(pattern: string, text: string, msg: string = '')
  if text =~# pattern
    return
  endif
  Assert(printf('%s: %s does not match %s', Label(msg, 'Match'), string(text), string(pattern)))
enddef

export def NotMatch(pattern: string, text: string, msg: string = '')
  if text !~# pattern
    return
  endif
  Assert(printf('%s: %s unexpectedly matches %s', Label(msg, 'NotMatch'), string(text), string(pattern)))
enddef

export def Throws(Fn: func(): void, pattern: string, msg: string = '')
  try
    Fn()
  catch
    if v:exception =~# pattern
      return
    endif
    Assert(printf('%s: threw %s, expected %s', Label(msg, 'Throws'), string(v:exception), string(pattern)))
    return
  endtry
  Assert(printf('%s: expected an exception matching %s, none was thrown', Label(msg, 'Throws'), string(pattern)))
enddef

def Label(msg: string, fallback: string): string
  return msg == '' ? fallback : msg
enddef

def Assert(message: string)
  throw 'VIM_TEST_FAIL: ' .. message
enddef

# Reporting -----------------------------------------------------------------

export def Failed(): number
  return len(failures)
enddef

export def Report(): list<string>
  var lines: list<string> = []
  for name in suites
    add(lines, 'suite: ' .. name)
  endfor
  for skip in skips
    add(lines, '  skip ' .. skip)
  endfor
  for failure in failures
    add(lines, '  FAIL ' .. failure)
  endfor
  add(lines, printf('%d passed, %d failed, %d skipped', passes, len(failures), len(skips)))
  return lines
enddef
