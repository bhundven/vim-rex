# vim-rex

Vim 9 and [Rex](https://www.superlogical.com/rex) as one workspace: navigate
between Vim windows and Rex panes, report what Vim is doing to Rex, and hand
`path:line` context to a coding agent in a nearby pane.

**Status: navigation and program status work; the agent bridge is next.** Vim
moves through Rex panes and tells Rex what it is doing (`working`, `done`,
`error`, `blocked`) over OSC 7501; see [doc/rex.txt](doc/rex.txt).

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
| `:RexFocus {left\|right\|up\|down}` | The Vim window that way, else the Rex pane: also `:RexFocusLeft` … |
| `:RexResize {left\|right\|up\|down}` | Shrink the neighbour that way: a Vim split, else the Rex divider |
| `:RexSwap {left\|right\|up\|down}` | Put this pane where the neighbouring Rex pane is |
| `:RexClose` | Close the Vim window, else the Rex pane |
| `:RexZoom` | Zoom the Rex pane to fill its window, or back |
| `:RexStatus [{state} [message]]` | Report a state to Rex by hand, or show what Vim last reported |

## Settings

| Setting | Default | Meaning |
| --- | --- | --- |
| `g:rex_bin` | `'rex'` | The `rex` executable |
| `g:rex_args` | `[]` | Extra arguments for every `rex` call (list or string) |
| `g:rex_debug` | `0` | Echo log entries as they happen |
| `g:rex_resize_amount` | `5` | Percent of the split moved by one `:RexResize` |
| `g:rex_focus_wrap` | `0` | Wrap focus around the edges of a Rex window |
| `g:rex_default_maps` | `0` | Bind the `<M-T-Arrow>` keys `vim-rex-navigator` users know |
| `g:rex_status_report` | `1` | Report Vim's state to Rex with OSC 7501 |
| `g:rex_status_interval` | `500` | Milliseconds before the same state may be reported again |
| `g:rex_status_report` | `1` | Report Vim's state to Rex with OSC 7501 (from 0.2) |
| `g:vim_rex_conflict_policy` | `'abort'` | `abort`, `warn` or `ignore` on a name clash with another plugin |

## Program status

Inside a Rex pane Vim reports what it is doing, so the Rex tab and session
picker can show it:

- `working` while `:make` or `:lmake` runs, `done` or `error` when it finishes,
  with the error count in the message;
- `blocked` with `kind=question` while Vim waits at a hit-enter prompt;
- `idle` when it comes back, `clear` when Vim exits;
- `:RexStatus {state} [message]` for anything else, including a `confirm()` or
  `inputdialog()` wait, which Vim does not expose to a plugin.

`let g:rex_status_report = 0` turns all of it off. Without `echoraw()`, or in
GUI Vim, the plugin says so once and stays quiet.

The other direction comes free: a long-lived `rex events` job keeps a cache of
the other panes, and `rex#statusline()` shows the busy ones by their title, the
app they report, or the program in the foreground:

```vim
set statusline=%{rex#statusline()}
```

It is empty unless something is actually working, waiting or failing, and it
leaves your own pane out — Rex already shows what Vim is doing.

## Keys

Every command has a `<Plug>` target: `<Plug>(rex-nav-left)`,
`<Plug>(rex-resize-up)`, `<Plug>(rex-swap-down)`, `<Plug>(rex-close)`,
`<Plug>(rex-zoom)`. Map them to whatever you like:

```vim
nmap <C-h> <Plug>(rex-nav-left)
nmap <C-l> <Plug>(rex-nav-right)
```

`let g:rex_default_maps = 1` binds the keys `vim-rex-navigator` uses, so a
migration is one setting: `<M-T-Left>` to focus, `<C-M-T-Left>` to resize,
`<S-M-T-Left>` to swap, `<M-T-w>` to close.

Inside Vim, the Vim windows win: a key moves between Vim windows first and only
asks Rex at the edge of the pane. From a non-Vim pane the Rex half below owns
the same keys and hands them back to Vim when a Vim has focus.

The Rex half is Lua, because Rex configuration is Lua:

```lua
-- ~/.config/rex/init.lua
local vim_rex = dofile(os.getenv('HOME') .. '/.vim/pack/plugins/start/vim-rex/rex/vim_rex.lua')
vim_rex.setup()
```

`setup({ focus = false })`, `setup({ on_conflict = 'warn' })` and
`setup({ resize_amount = 10 })` are the switches; bindings made in your own
configuration are reported and left alone by default. `rex config check` on a
config that loads it, plus `test/rex-half.sh`, is how the file is validated.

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
test/lint.sh                        # markdown, Vim9-only purity, Vim compile check
test/rex-half.sh                    # Lua syntax + `rex config check` of the Rex half
test/run.sh                         # unit tests, no Rex needed
test/integration/run.sh             # scratch Rex session; skips without a server
test/integration/nav.sh             # a real Vim in a real Rex pane; same skip
test/integration/status.sh          # OSC 7501 from a pane Vim, read back from the server
test/integration/events.sh          # another pane's status, read from rex#statusline()
```

CI runs all three. The integration suite creates and destroys its own session and
never touches yours.
