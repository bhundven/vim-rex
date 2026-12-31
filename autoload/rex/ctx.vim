vim9script
# The Rex context: the pane this Vim runs in, the server it talks to, the
# session that pane belongs to, and whether a Rex app is attached.
#
# $REX_BLOCK is set by Rex in every pane it starts. A block id names its
# session, so session.view is asked with -s <block> once and the answer is
# cached. Everything here degrades to "no Rex" instead of failing.

import autoload 'rex/cap.vim'
import autoload 'rex/cli.vim'

var session: string = ''
var window: string = ''
var client: dict<any> = {}
var client_probed: bool = false

export def Block(): string
  return cap.Block()
enddef

export def Server(): string
  return cap.Server()
enddef

export def InRex(): bool
  return !empty(Block())
enddef

export def Session(): string
  return session
enddef

export def SetSession(id: string)
  session = id
enddef

export def ActiveWindow(): string
  return window
enddef

# One session.view call, without waiting. Used at load and after the event
# stream says the layout changed. Cb gets the decoded view, or {} on failure.
export def Refresh(Cb: func(dict<any>) = Noop)
  if !InRex()
    Cb({})
    return
  endif
  cli.Run(['api', 'call', '-s', Block(), 'session.view'],
    (r: cli.Result) => RefreshCached(r, Cb))
enddef

# The same snapshot, blocking, for :RexDoctor only.
export def View(): dict<any>
  if !InRex()
    return {}
  endif
  return Cached(cli.RunSync(['api', 'call', '-s', Block(), 'session.view']), Noop)
enddef

def Noop(view: dict<any>)
enddef

def RefreshCached(r: cli.Result, Cb: func(dict<any>))
  Cached(r, Cb)
enddef

def Cached(r: cli.Result, Cb: func(dict<any>)): dict<any>
  if !r.Ok()
    Cb({})
    return {}
  endif
  var view = Decode(r.out)
  var id = get(view, 'session_id', '')
  if type(id) == v:t_string
    session = id
  endif
  var active = get(view, 'active_window_id', '')
  if type(active) == v:t_string
    window = active
  endif
  Cb(view)
  return view
enddef

# A JSON object from rex, or {} when the answer is not one.
export def Decode(text: string): dict<any>
  var decoded: any = {}
  try
    decoded = json_decode(text)
  catch
    return {}
  endtry
  return type(decoded) == v:t_dict ? decoded : {}
enddef

# A dict from a JSON reply, or an empty one. `get()` returns v:null for a key
# whose value is null, and newer Vims reject assigning that to a dict<any> with
# E1012 (measured on 9.2.1611; 9.1.0016 and this box's 9.2 accept it).
export def Dict(value: any): dict<any>
  if type(value) != v:t_dict
    return {}
  endif
  return value
enddef

# Is a Rex app attached to the server? Client-only niceties are gated on this
# and never carry a feature on their own.
export def HasClient(): bool
  return !empty(Client())
enddef

export def Client(): dict<any>
  if !client_probed
    ProbeClient()
  endif
  return client
enddef

def ProbeClient()
  client_probed = true
  var r: cli.Result = cli.RunSync(['client', 'ls', '--json'])
  if !r.Ok()
    return
  endif
  var clients = get(Decode(r.out), 'clients', [])
  if type(clients) != v:t_list
    return
  endif
  var entries: list<any> = clients
  for entry in entries
    var candidate: dict<any> = entry
    var info = Dict(get(candidate, 'info', {}))
    if get(info, 'kind', '') !=# 'app'
      continue
    endif
    client = {
      id: get(candidate, 'client_id', ''),
      name: get(info, 'name', ''),
      label: get(info, 'label', ''),
      version: get(info, 'version', ''),
      platform: get(info, 'platform', ''),
    }
    return
  endfor
enddef

# Test seam: forget the cached session, window and client.
export def Reset()
  session = ''
  window = ''
  client = {}
  client_probed = false
enddef
