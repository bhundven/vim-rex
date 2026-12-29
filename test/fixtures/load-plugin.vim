" Load plugin/rex.vim in a clean Vim and report what happened. Legacy Vim
" script on purpose: this stands in for a user's Vim, not for our code.
"
" Environment:
"   $VIM_REX_ROOT         repository to load the plugin from
"   $VIM_REX_LOAD_MODE    clean | conflict | twice | pane
"   $VIM_REX_LOAD_REPORT  file to write the answer to
let s:root = $VIM_REX_ROOT
" The case under test is "outside Rex" unless the pane mode asks otherwise,
" whatever the caller's shell had.
let $REX_BLOCK = $VIM_REX_LOAD_MODE ==# 'pane' ? 'block:01a2bf33-0000-7000' : ''

if $VIM_REX_LOAD_MODE ==# 'conflict'
  " Stand in for yasuhiroki/rex.vim: same guard variable and same :Rex command.
  let g:loaded_rex = 1
  command! -nargs=* Rex call RexAsk(<q-args>)
endif

execute 'set runtimepath^=' . fnameescape(s:root)
let s:before = len(split(execute('messages'), "\n"))
runtime! plugin/rex.vim
if $VIM_REX_LOAD_MODE ==# 'twice'
  runtime! plugin/rex.vim
endif
let s:new = split(execute('messages'), "\n")[s:before :]

let s:hints = filter(copy(s:new), 'v:val =~# "^vim-rex:"')
" Degradations are announced once per session, so every hint must be distinct.
let s:dupes = len(s:hints) - len(uniq(sort(copy(s:hints))))
let s:errors = filter(copy(s:new), 'v:val =~# "^E\\d\\+:"')
let s:report = [
      \ 'loaded=' . exists('g:loaded_vim_rex'),
      \ 'doctor=' . exists(':RexDoctor'),
      \ 'info=' . exists(':RexInfo'),
      \ 'log=' . exists(':RexLog'),
      \ 'conflicts=' . (exists('g:vim_rex_conflict') ? len(g:vim_rex_conflict) : 0),
      \ 'hints=' . len(s:hints),
      \ 'hint_dupes=' . s:dupes,
      \ 'hint1=' . get(s:hints, 0, ''),
      \ 'errors=' . len(s:errors),
      \ 'messages=' . join(s:new, ' | '),
      \ ]
call writefile(s:report, $VIM_REX_LOAD_REPORT)
qall!
