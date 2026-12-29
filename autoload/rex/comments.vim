vim9script
# Review comments: collect notes about ranges of code, edit them in a scratch
# buffer, and send the whole list to the agent in one message.
#
# The buffer is the source of truth when it is open: deleting a block removes a
# comment, editing a note line changes it, and sending re-reads the buffer. No
# marks, no extmarks, nothing to get out of step with the text.

import autoload 'rex/agent.vim'
import autoload 'rex/cli.vim'
import autoload 'rex/log.vim'

const buffer_name = '[rex-comments]'
const indent = '    '
const note_prefix = 'note: '

# {path, first, last, note, filetype, lines}
var comments: list<dict<any>> = []

export def Count(): number
  return len(comments)
enddef

export def All(): list<dict<any>>
  return copy(comments)
enddef

export def Reset()
  comments = []
enddef

# Add a comment for {first}..{last} of the current buffer.
export def Add(note: string, first: number, last: number)
  if empty(expand('%'))
    Warn('this buffer has no name yet, so a comment would have no path')
    return
  endif
  var comment = {
    path: agent.Path(),
    first: first,
    last: last,
    note: trim(note),
    filetype: &filetype,
    lines: getline(first, last),
  }
  add(comments, comment)
  Refresh()
  Notify(printf('comment %d on %s', len(comments),
    agent.RefText(comment.path, first, last)))
enddef

# The rendered list, one block per comment:
#
#   src/a.vim:12-20
#       the code
#       that was selected
#   note: this is wrong because
#
export def Lines(): list<string>
  var out: list<string> = []
  for index in range(len(comments))
    var comment: dict<any> = comments[index]
    add(out, agent.RefText(comment.path, comment.first, comment.last))
    for line in get(comment, 'lines', [])
      add(out, indent .. line)
    endfor
    if !empty(get(comment, 'note', ''))
      add(out, note_prefix .. comment.note)
    endif
    if index < len(comments) - 1
      add(out, '')
    endif
  endfor
  return out
enddef

# Parse the rendered list back. Anything that is not a path line starts nothing,
# so deleting a block deletes the comment.
export def Parse(lines: list<string>): list<dict<any>>
  var parsed: list<dict<any>> = []
  var current: dict<any> = {}

  for line in lines
    var range = matchlist(line, '^\(\S.\{-}\):\(\d\+\)\(-\(\d\+\)\)\?$')
    if !empty(range) && line[0] !=# indent[0]
      if !empty(current)
        add(parsed, current)
      endif
      var last = empty(range[4]) ? str2nr(range[2]) : str2nr(range[4])
      current = {path: range[1], first: str2nr(range[2]), last: last,
        note: '', filetype: '', lines: []}
      continue
    endif
    if empty(current)
      continue
    endif
    if strpart(line, 0, len(indent)) ==# indent
      add(current.lines, strpart(line, len(indent)))
    elseif strpart(line, 0, len(note_prefix)) ==# note_prefix
      current.note = strpart(line, len(note_prefix))
    endif
  endfor
  if !empty(current)
    add(parsed, current)
  endif
  return parsed
enddef

# One message for the agent: numbered, each with its path, a fenced snippet and
# the note.
export def Payload(list: list<dict<any>>): string
  var blocks: list<string> = []
  var index = 0
  for comment in list
    index += 1
    var where = agent.RefText(comment.path, comment.first, comment.last)
    var fence = empty(get(comment, 'filetype', ''))
      ? '```' : '```' .. comment.filetype
    var lines: list<string> = []
    add(lines, printf('%d. %s', index, where))
    add(lines, fence)
    lines += get(comment, 'lines', [])
    add(lines, '```')
    if !empty(get(comment, 'note', ''))
      add(lines, comment.note)
    endif
    add(blocks, join(lines, "\n"))
  endfor
  return join(blocks, "\n\n")
enddef

# Show the list in a scratch buffer, creating it or reusing it.
export def Open()
  if empty(comments)
    Warn('no comments yet: :RexComment {note} on a line or a range')
    return
  endif
  var buf = Buffer()
  if buf == -1
    execute 'silent noswapfile sbuffer'
    buf = bufnr('%')
    setbufvar(buf, '&buftype', 'nofile')
    setbufvar(buf, '&bufhidden', 'hide')
    setbufvar(buf, '&swapfile', false)
    setbufvar(buf, '&buflisted', false)
    execute 'silent file ' .. fnameescape(buffer_name)
  else
    execute 'silent sbuffer ' .. buf
  endif
  if bufexists(buf)
    setbufvar(buf, '&modifiable', true)
    deletebufline(buf, 1, '$')
    setbufline(buf, 1, Lines())
    setbufvar(buf, '&modified', false)
  endif
  echomsg 'vim-rex: edit or delete lines here, then :RexCommentsSend to send them'
enddef

# What to send: the buffer when it is open, because that is what the user edited.
# The buffer cannot carry the filetype of each range, so it is taken back from
# the comment that produced the block.
export def Current(): list<dict<any>>
  var buf = Buffer()
  if buf == -1 || !bufexists(buf) || !bufloaded(buf)
    return copy(comments)
  endif
  var parsed = Parse(getbufline(buf, 1, '$'))
  for comment in parsed
    var origin = Find(comment.path, comment.first, comment.last)
    if !empty(origin)
      comment.filetype = get(origin, 'filetype', '')
    endif
  endfor
  return parsed
enddef

def Find(path: string, first: number, last: number): dict<any>
  for comment in comments
    if comment.path ==# path && comment.first == first && comment.last == last
      return comment
    endif
  endfor
  return {}
enddef

export def Send(submit: bool)
  var list = Current()
  if empty(list)
    Warn('no comments to send')
    return
  endif
  var text = Payload(list)
  agent.Send(text, submit)
  Notify(printf('sent %d comment%s', len(list), len(list) == 1 ? '' : 's'))
enddef

# Re-render into the buffer when it is open, so a new comment shows up.
def Refresh()
  var buf = Buffer()
  if buf == -1 || !bufexists(buf) || !bufloaded(buf)
    return
  endif
  setbufvar(buf, '&modifiable', true)
  deletebufline(buf, 1, '$')
  setbufline(buf, 1, Lines())
  setbufvar(buf, '&modified', false)
enddef

export def Buffer(): number
  return bufnr(buffer_name)
enddef

def Notify(message: string)
  log.Add('info', message)
  echomsg 'vim-rex: ' .. message
enddef

def Warn(message: string)
  log.Add('warn', message)
  echomsg 'vim-rex: ' .. message
enddef
