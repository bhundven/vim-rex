# vim-rex

Vim 9 and [Rex](https://www.superlogical.com/rex) as one workspace: navigate
between Vim windows and Rex panes, report what Vim is doing to Rex, and hand
`path:line` context to a coding agent in a nearby pane.

**Status: 0.1.0, skeleton only.** The plugin loads, probes its environment,
reports conflicts, and gates every feature it cannot support. Navigation,
program status and the agent bridge are next; see [doc/rex.txt](doc/rex.txt).

## Requirements

- Vim 9.1 or newer, built with `+job` and `+timers` (9.2 tested).
- The `rex` CLI on `$PATH` (`g:rex_bin` if it lives elsewhere).
- A unix-like system: Rex talks over unix sockets.

Neovim is not supported, not planned, and not shimmed: this plugin is
Vim9script, and Neovim has its own Rex plugins. Windows is unsupported while Rex
for Windows is beta; the plugin refuses to load there and says so.

## Install

With [vim-plug](https://github.com/junegunn/vim-plug):

```vim
Plug 'bhundven/vim-rex'
```

With Vim's own packages:

```sh
git clone https://github.com/bhundven/vim-rex.git \
  ~/.vim/pack/plugins/start/vim-rex
vim -u NONE -es +'helptags ~/.vim/pack/plugins/start/vim-rex/doc' +q
```

There is no build step and no sidecar binary. The only dependency is `rex`.

## Commands

| Command | Does |
| --- | --- |
| `:RexDoctor` | One page of what works here: capabilities, `rex`, pane, session, attached app, conflicts |
| `:RexInfo` | One line: version, Vim, whether `rex` and a Rex pane were found |
| `:RexLog [count\|clear]` | The ring buffer of what the plugin tried and what failed |

## Settings

| Setting | Default | Meaning |
| --- | --- | --- |
| `g:rex_bin` | `'rex'` | The `rex` executable |
| `g:rex_args` | `[]` | Extra arguments for every `rex` call (list or string) |
| `g:rex_debug` | `0` | Echo log entries as they happen |
| `g:rex_status_report` | `1` | Report Vim's state to Rex with OSC 7501 (from 0.2) |
| `g:vim_rex_conflict_policy` | `'abort'` | `abort`, `warn` or `ignore` on a name clash with another plugin |

## Conflicts

The plugin probes before it defines anything. If another plugin already owns
one of our names (`:Rex`, `:RexInfo`, `rex#statusline()`, `<Plug>(rex-nav-*)`,
the `vim_rex` augroup), it defines nothing, explains what clashed and where, and
leaves `g:vim_rex_conflict` behind for inspection. Overlaps with other Rex
plugins that do not own our names are noted once, not fatal.

## Capabilities and degradation

Every Vim feature is probed once at load; each missing piece disables exactly
one feature with one message per session, and `:RexDoctor` lists the rest.

| Missing | Effect |
| --- | --- |
| Vim 9.1 | Refuses to load, says why |
| `rex` CLI | Loads; Rex commands do nothing but point at `:RexDoctor` |
| `$REX_BLOCK` (not in a Rex pane) | Vim-side window movement only |
| `+job` | Calls block briefly; no live event stream |
| `+timers` | No debouncing; statuses refresh on `CursorHold` |
| `echoraw()` | No status reporting to Rex |
| GUI Vim | Status reporting off: escape sequences go nowhere |
| `+popupwin` | Target picker falls back to `inputlist()` |
| `getregion()` | Visual selections by marks, characterwise only |
| `matchfuzzy()` | Case-insensitive substring filtering |

## Development

```sh
test/lint.sh                     # markdown, Vim9-only purity, Vim compile check
vim -u NONE -N -es -S test/run.vim   # unit tests, no Rex needed
test/integration/run.sh          # scratch Rex session; skips without a server
```

CI runs all three. The integration suite creates and destroys its own session and
never touches yours.
