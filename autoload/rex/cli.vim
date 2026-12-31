vim9script
# The only module that runs the rex CLI.
#
# Command lines are argv lists, never shell strings. Calls are asynchronous by
# default (job_start + exit_cb) so nothing blocks a keypress. The synchronous
# path exists for :RexDoctor and for the bounded fallback when this Vim has no
# +job.

import autoload 'rex/cap.vim'
import autoload 'rex/log.vim'

# How long RunSync() waits for rex before giving up. :RexDoctor is the only
# caller that accepts a blocked editor at all.
const sync_budget: number = 2000

# A Result has to be held in a variable *declared with this type* once it
# crosses a script boundary. On Vim 9.1.0016 an untyped
# `var r = cli.RunSync(...)` in another script loses the class, and r.code,
# r.out, r.err and r.Ok() each raise E715: Dictionary required. Typed parameters
# such as `(r: cli.Result)` are unaffected, which is why the cli.Run() callbacks
# are safe and the RunSync() callers need the annotation. Vim 9.2 does not care,
# so only the ubuntu-24.04 CI job (vim 9.1.0016) catches a regression here.
export class Result
  var code: number = 0
  var out: string = ''
  var err: string = ''

  def new(this.code, this.out, this.err)
  enddef

  def Ok(): bool
    return this.code == 0
  enddef
endclass

# Test seam: set g:RexTestRunner to a Funcref taking an argv list and returning
# a Result. Never set outside test/. Vim requires the capital: a lowercase
# global cannot hold a Funcref.
def TestRunner(): func
  var runner = get(g:, 'RexTestRunner', null_function)
  return type(runner) == v:t_func ? runner : null_function
enddef

export def Bin(): string
  return cap.RexBin()
enddef

# rex [g:rex_args] [-S $REX_SERVER] {args}
export def Argv(args: list<string>): list<string>
  var argv: list<string> = [Bin()]
  var extra = get(g:, 'rex_args', [])
  if type(extra) == v:t_list
    var items: list<any> = extra
    for item in items
      add(argv, type(item) == v:t_string ? item : string(item))
    endfor
  elseif type(extra) == v:t_string
    var text: string = extra
    if !empty(text)
      argv += split(text)
    endif
  endif
  var server = cap.Server()
  if !empty(server)
    argv += ['-S', server]
  endif
  return argv + args
enddef

# Run rex without waiting. Cb gets the result even when the call fails; pass it
# to Fail() to report, and decide yourself whether the failure matters.
export def Run(args: list<string>, Cb: func(Result))
  var argv = Argv(args)
  var Runner = TestRunner()
  if Runner != null_function
    var faked: Result = call(Runner, [argv])
    Cb(faked)
    return
  endif
  if empty(exepath(Bin()))
    Cb(Missing())
    return
  endif
  if !cap.Get().jobs
    Cb(Blocking(argv))
    return
  endif
  var state: dict<any> = {out: [], err: []}
  try
    job_start(argv, {
      mode: 'nl',
      out_cb: (ch: channel, msg: string) => add(state.out, msg),
      err_cb: (ch: channel, msg: string) => add(state.err, msg),
      exit_cb: (job: job, code: number) => Cb(
        Result.new(code, join(state.out, "\n"), join(state.err, "\n"))),
    })
  catch
    Cb(Result.new(-1, '', printf('%s: %s', join(argv, ' '), v:exception)))
  endtry
enddef

# Run rex and wait, for :RexDoctor and the no-+job fallback only.
export def RunSync(args: list<string>): Result
  var argv = Argv(args)
  var Runner = TestRunner()
  if Runner != null_function
    var faked: Result = call(Runner, [argv])
    return faked
  endif
  if empty(exepath(Bin()))
    return Missing()
  endif
  if !cap.Get().jobs
    return Blocking(argv)
  endif
  var state: dict<any> = {out: [], err: []}
  var job: job
  try
    job = job_start(argv, {
      mode: 'nl',
      out_cb: (ch: channel, msg: string) => add(state.out, msg),
      err_cb: (ch: channel, msg: string) => add(state.err, msg),
    })
  catch
    return Result.new(-1, '', printf('%s: %s', join(argv, ' '), v:exception))
  endtry
  var waited = 0
  while job_status(job) ==# 'run' && waited < sync_budget
    sleep 5m
    waited += 5
  endwhile
  if job_status(job) ==# 'run'
    job_stop(job)
    return Result.new(-1, join(state.out, "\n"),
      printf('%s: no answer within %d ms', join(argv, ' '), sync_budget))
  endif
  return Result.new(get(job_info(job), 'exitval', -1), join(state.out, "\n"),
    join(state.err, "\n"))
enddef

# An answer that costs nothing when the CLI is not installed: no process is
# started, and the error string is the one hint the user needs.
def Missing(): Result
  return Result.new(127, '', printf('%s: command not found (set g:rex_bin)', Bin()))
enddef

# The no-+job path: blocking, and without stderr. Only used when this Vim
# cannot start a job at all. system() takes a list only from 9.1.0418, so the
# argv is escaped into one command here; nothing in it comes from a user.
def Blocking(argv: list<string>): Result
  var command = join(mapnew(argv, (_, arg) => shellescape(arg)), ' ')
  var out = systemlist(command)
  return Result.new(v:shell_error, join(out, "\n"), '')
enddef

# Report a failed call the one way this plugin reports failures: the command
# that was tried and the first line of what rex said.
export def Fail(args: list<string>, r: Result)
  log.Fail(Argv(args), r.code, r.err)
enddef
