vim9script
# Review comments: the rendered list, parsing it back, and sending it.

import autoload 'rex_test.vim' as t
import autoload 'rex/agent.vim'
import autoload 'rex/cli.vim'
import autoload 'rex/comments.vim'
import autoload 'rex/ctx.vim'
import autoload 'rex/log.vim'

t.Suite('comments')

var calls: list<list<string>> = []

def Runner(argv: list<string>): cli.Result
  add(calls, argv)
  return cli.Result.new(0, '{}', '')
enddef

def Start()
  log.Reset()
  ctx.Reset()
  ctx.SetSession('session:abc')
  agent.Reset()
  comments.Reset()
  calls = []
  g:RexTestRunner = Runner
  Wipe()
enddef

# The comments buffer is unlisted, so %bwipeout does not touch it.
def Wipe()
  var buf = comments.Buffer()
  if buf != -1
    execute 'silent! bwipeout! ' .. buf
  endif
  execute 'silent! %bwipeout!'
enddef

def Stop()
  if exists('g:RexTestRunner')
    unlet g:RexTestRunner
  endif
  comments.Reset()
  log.Reset()
  ctx.Reset()
  agent.Reset()
  Wipe()
enddef

def Run(Fn: func(): void)
  var saved = $REX_BLOCK
  $REX_BLOCK = 'block:vim'
  Start()
  try
    Fn()
  finally
    Stop()
    $REX_BLOCK = saved
  endtry
enddef

# A buffer with a name and some lines, like a user's own file.
def Sample(path: string = 'src/a.vim')
  enew!
  setline(1, ['one', 'two', 'three', 'four', 'five'])
  set filetype=vim
  execute 'file ' .. fnameescape(path)
enddef

def Pasted(): list<list<string>>
  return filter(copy(calls), (_, c) => index(c, 'block.event') >= 0)
enddef

def PastedText(): string
  var paste = Pasted()
  if empty(paste)
    return ''
  endif
  for arg in paste[0]
    if strpart(arg, 0, 1) ==# '{'
      var payload = json_decode(arg)
      return get(get(get(payload, 'event', {}), 'payload', {}), 'text', '')
    endif
  endfor
  return ''
enddef

# Rendering -------------------------------------------------------------

def RenderedListShowsPathAndSnippet()
  Run(() => {
    Sample()
    comments.Add('this is wrong', 2, 3)
    var lines = comments.Lines()
    t.Eq('src/a.vim:2-3', lines[0], 'the block starts with path:range')
    t.Eq('    two', lines[1], 'the snippet is indented, not decorated')
    t.Eq('    three', lines[2])
    t.Eq('note: this is wrong', lines[3], 'the note is editable text')
  })
enddef

def ASingleLineRangeHasNoDash()
  Run(() => {
    Sample()
    comments.Add('', 4, 4)
    t.Eq('src/a.vim:4', comments.Lines()[0])
    t.Eq(2, len(comments.Lines()), 'no trailing blank line inside a block')
  })
enddef

def BlocksAreSeparatedByOneBlankLine()
  Run(() => {
    Sample()
    comments.Add('first', 1, 1)
    comments.Add('second', 3, 3)
    var lines = comments.Lines()
    t.Eq('note: first', lines[2], 'the note ends the block')
    t.Eq('', lines[3], 'one blank line between comments')
    t.Eq('src/a.vim:3', lines[4], 'the next block follows')
  })
enddef

# Parsing ---------------------------------------------------------------

def ParseRoundTrips()
  Run(() => {
    Sample()
    comments.Add('a note', 2, 3)
    comments.Add('', 5, 5)
    var parsed = comments.Parse(comments.Lines())
    t.Eq(2, len(parsed), 'two comments')
    t.Eq('src/a.vim', parsed[0].path)
    t.Eq(2, parsed[0].first)
    t.Eq(3, parsed[0].last)
    t.Eq('a note', parsed[0].note)
    t.Eq(['two', 'three'], parsed[0].lines, 'the snippet survives the trip')
    t.Eq('', parsed[1].note, 'an empty note stays empty')
  })
enddef

def DeletingABlockDeletesTheComment()
  Run(() => {
    Sample()
    comments.Add('keep me', 1, 1)
    comments.Add('drop me', 4, 4)
    var lines = comments.Lines()
    var kept: list<string> = []
    for line in lines
      if line ==# 'src/a.vim:4' || line ==# '    four' || line ==# 'note: drop me'
        continue
      endif
      if line ==# 'src/a.vim:1' || line ==# '    one' || line ==# 'note: keep me'
        add(kept, line)
      endif
    endfor
    var parsed = comments.Parse(kept)
    t.Eq(1, len(parsed), 'only the block still there survives')
    t.Eq('keep me', parsed[0].note)
  })
enddef

def EditingANoteIsPickedUp()
  Run(() => {
    Sample()
    comments.Add('old words', 1, 1)
    var lines = comments.Lines()
    lines[2] = 'note: new words'
    var parsed = comments.Parse(lines)
    t.Eq('new words', parsed[0].note, 'what the user typed is what is sent')
  })
enddef

def NonsenseLinesAreIgnored()
  Run(() => {
    t.Eq([], comments.Parse(['just some text']), 'a line that is not a path starts nothing')
    t.Eq([], comments.Parse(['    indented, no block']), 'nor an orphan snippet')
    var one = comments.Parse(['src/a.vim:7'])
    t.Eq(1, len(one), 'a bare path line is a comment')
    t.Eq(7, one[0].first)
    t.Eq('', one[0].note)
  })
enddef

# Payload ---------------------------------------------------------------

def PayloadIsOneMessage()
  Run(() => {
    Sample()
    comments.Add('this is wrong', 2, 3)
    comments.Add('', 5, 5)
    var payload = comments.Payload(comments.All())
    t.Match('^1\. src/a\.vim:2-3\n```vim\ntwo\nthree\n```\nthis is wrong', payload)
    t.Match('\n\n2\. src/a\.vim:5\n```vim\nfive\n```', payload)
    t.Eq(0, len(filter(split(payload, "\n"), (_, l) => l =~# '^note:')),
      'the note is plain text in the payload, not a labelled line')
    t.Eq(1, len(filter(split(payload, "\n"), (_, l) => l ==# 'this is wrong')),
      'the note is there')
  })
enddef

# Sending ---------------------------------------------------------------

def SendUsesTheBufferWhenItIsOpen()
  Run(() => {
    Sample()
    comments.Add('this is wrong', 2, 3)
    agent.Target('block:pi')
    comments.Open()
    var buf = comments.Buffer()
    t.True(buf > 0, 'the scratch buffer exists')
    t.Eq('nofile', getbufvar(buf, '&buftype'), 'it is a scratch buffer')
    t.Eq('src/a.vim:2-3', getbufline(buf, 1)[0], 'it shows the comment')
    # edit it the way a user would
    setbufline(buf, 4, 'note: reworded in the buffer')
    calls = []
    comments.Send(true)
    var text = PastedText()
    t.Match('reworded in the buffer', text, 'the edited note is what was sent')
    t.NotMatch('this is wrong', text)
    t.Match('```vim', text, 'the filetype survives the trip through the buffer')
    var keys = filter(copy(calls), (_, c) => index(c, 'send-key') >= 0)
    t.Eq(1, len(keys), 'a bang submits')
  })
enddef

def SendWithNothingSaysSo()
  Run(() => {
    comments.Send(false)
    t.Eq([], Pasted(), 'nothing was pasted')
    t.Match('no comments to send', log.Lines(1)[0])
  })
enddef

def OpenWithNoCommentsSaysSo()
  Run(() => {
    comments.Open()
    t.Eq(-1, comments.Buffer(), 'no buffer was created')
    t.Match('no comments yet', log.Lines(1)[0])
  })
enddef

def AddWithoutAPathSaysSo()
  Run(() => {
    enew
    setline(1, ['x'])
    comments.Add('a note', 1, 1)
    t.Eq(0, comments.Count(), 'nothing was recorded')
    t.Match('no name yet', log.Lines(1)[0])
  })
enddef

t.Test('comments: the list shows path, snippet and note', RenderedListShowsPathAndSnippet)
t.Test('comments: a single line has no dash', ASingleLineRangeHasNoDash)
t.Test('comments: blocks are separated by a blank line', BlocksAreSeparatedByOneBlankLine)
t.Test('comments: parsing round-trips', ParseRoundTrips)
t.Test('comments: deleting a block deletes the comment', DeletingABlockDeletesTheComment)
t.Test('comments: an edited note is picked up', EditingANoteIsPickedUp)
t.Test('comments: nonsense lines are ignored', NonsenseLinesAreIgnored)
t.Test('comments: the payload is one message', PayloadIsOneMessage)
t.Test('comments: sending uses the buffer', SendUsesTheBufferWhenItIsOpen)
t.Test('comments: nothing to send says so', SendWithNothingSaysSo)
t.Test('comments: opening with none says so', OpenWithNoCommentsSaysSo)
t.Test('comments: a buffer without a path says so', AddWithoutAPathSaysSo)
