#!/usr/bin/env bash
# Artifacts from a Vim running in a pane, so a failure is read from files. The
# screen is for assertions about drawing; it is not how you find out why Vim
# failed.
#
# Measured the hard way, each of these cost a debugging cycle:
#
#   * A pane parked at "Press ENTER" cannot be typed into, so a command sent to
#     it silently does nothing and "no errors on screen" means nothing.
#   * `redir` can be cancelled by the config being loaded — a user's vimrc or a
#     plugin can end redirection, and then the file stays empty while the screen
#     fills with errors. Fine under `-u NONE` (our harness), useless on a
#     foreign config.
#   * `-c 'command'` runs *after* the vimrc, so `-c 'redir'` misses every error
#     raised while loading. `--cmd` and `-V` run before it.
#   * Vim's own `-V` log is a separate file handle and cannot be cancelled.
#   * `let g:rex_log_file=/tmp/x` is an E15: with :let a value starting with `/`
#     is an expression. Quote it, or set it from a sourced file as here.
#
#   source test/lib/vimrun.sh
#   vim $(vimrun_prelude TAG) ...        # splice into the pane's vim command
#   vimrun_dump TAG [LINES]              # print what was captured
#   vimrun_errors TAG                    # Vim's E-records, if any
#
# TAG-scoped files in $VIMRUN_DIR (default /tmp/vim-rex-artifacts).

VIMRUN_DIR=${VIMRUN_DIR:-/tmp/vim-rex-artifacts}
mkdir -p "$VIMRUN_DIR" 2>/dev/null

_vimrun_file() { printf '%s/%s.%s' "$VIMRUN_DIR" "${1:-vim}" "${2}"; }

# The argument string for a pane Vim. A sourced hook keeps every quote out of
# the command line, which matters because this gets spliced into a rex send.
vimrun_prelude() {
  local tag=${1:-vim} dir=$VIMRUN_DIR
  local hook verbose redir plugin messages
  hook=$(_vimrun_file "$tag" hook.vim)
  verbose=$(_vimrun_file "$tag" verbose.log)
  redir=$(_vimrun_file "$tag" redir.log)
  plugin=$(_vimrun_file "$tag" plugin.log)
  messages=$(_vimrun_file "$tag" messages.log)
  rm -f "$verbose" "$redir" "$plugin" "$messages"

  cat >"$hook" <<VIM
let g:rex_log_file = '$plugin'
au VimLeavePre * call writefile(split(execute('messages'), "\n"), '$messages')
VIM

  # -V and --cmd both run before the vimrc; redir is best-effort on top.
  # Level 15 is what records sourced files, executed autocommands and the
  # context around an error; at level 1 Vim logs almost nothing useful. These
  # files are only read when something fails, so be thorough by default and let
  # VIMRUN_VERBOSE=1 quieten them.
  printf -- "-V%s%s --cmd 'source %s' --cmd 'redir! > %s'" \
    "${VIMRUN_VERBOSE:-15}" "$verbose" "$hook" "$redir"
}

vimrun_dump() {
  local tag=${1:-vim} lines=${2:-40} name path shown=0
  for name in verbose.log redir.log messages.log plugin.log; do
    path=$(_vimrun_file "$tag" "$name")
    if [[ -s $path ]]; then
      echo "--- $name ($path) ---"
      tail -n "$lines" "$path" | sed 's/^/  | /'
      shown=1
    fi
  done
  ((shown)) || echo "--- no artifacts for $tag: Vim never printed anything ---"
}

# Vim's own E-records, from the message history.
vimrun_errors() {
  local path
  path=$(_vimrun_file "${1:-vim}" messages.log)
  [[ -s $path ]] && grep -aE '(^|[^A-Za-z])E[0-9]+:' "$path"
}
