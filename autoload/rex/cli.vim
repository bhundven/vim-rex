vim9script

interface Result
  var code: number
  var out: string
endinterface

export def Run(args: list<string>): Result
  var out = systemlist(['rex'] + args)
  return { code: v:shell_error, out: join(out, "\n") }
enddef
