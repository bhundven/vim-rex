" Autoload shims. Vim asks for these by name from places that cannot import,
" and Vim9 requires exported function names to start with a capital, so this
" one file stays legacy Vim script: it is the only way to provide
" rex#statusline(). Everything real lives in autoload/rex/.
"
"   set statusline=%{rex#statusline()}
"
" The gate probes these names, because another plugin with the same autoload
" namespace would be shadowed by whichever of us loads last.

function! rex#statusline() abort
  return rex#events#Statusline()
endfunction

" Kick the event stream from a statusline or a timer. Cheap to call repeatedly:
" Start() does nothing when the stream is already running.
function! rex#tick() abort
  call rex#events#Start()
  return ''
endfunction
