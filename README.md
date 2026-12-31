# vim-rex

Vim 9 and [Rex](https://www.superlogical.com/rex) as one workspace: navigate
between Vim windows and Rex panes, report what Vim is doing to Rex, and hand
`path:line` context to a coding agent in a nearby pane.

**Status: M0–M4 are in.** Vim moves through Rex panes, tells Rex what it is
doing (`working`, `done`, `error`, `blocked`) over OSC 7501, hands `path:line`,
fenced snippets, text and review comments to the coding agent in a nearby pane,
and creates, reuses and captures panes; see [doc/rex.txt](doc/rex.txt).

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
| `:RexDoctor` | One page of what works here: capabilities, `rex`, pane, session, attached app and its merged keymap, conflicts |
| `:RexInfo` | One line: version, Vim, whether `rex` and a Rex pane were found |
| `:RexLog [count\|clear]` | The ring buffer of what the plugin tried and what failed |
| `:RexFocus {left\|right\|up\|down}` | The Vim window that way, else the Rex pane: also `:RexFocusLeft` … |
| `:RexResize {left\|right\|up\|down}` | Shrink the neighbour that way: a Vim split, else the Rex divider |
| `:RexSwap {left\|right\|up\|down}` | Put this pane where the neighbouring Rex pane is |
| `:RexClose` | Close the Vim window, else the Rex pane |
| `:RexBack` | Back to the Rex pane that had focus before this one |
| `:RexZoom` | Zoom the Rex pane to fill its window, or back |
| `:RexStatus [{state} [message]]` | Report a state to Rex by hand, or show what Vim last reported |
| `:RexTarget [pane\|label\|clear]` | Pin (or clear) the agent pane that receives context; no argument lists the candidates |
| `:RexSend[!] {text}` | Paste text into the agent pane; `!` submits it with Enter |
| `:RexRef[!]` | Send `path:line` or `path:first-last` for the cursor or the range; `!` submits |
| `:RexSnippet[!]` | Send the range as a fenced code block with its path and filetype |
| `:RexComment {note}` | Add a review comment for the line or range |
| `:RexComments` | Show the comments in a scratch buffer: edit a note, delete a block to drop a comment |
| `:RexCommentsSend[!]` | Send the list as one message |
| `:RexSplit[!] [command]` | A pane below (or right with `!`), running `command` through your shell |
| `:RexRun {command}` | Run it in one reusable runner pane, created on first use |
| `:RexTerm` | Show that runner pane |
| `:RexCapture [pane]` | The pane's screen and scrollback, in a scratch buffer |
| `:RexFloat` | Move this pane into a floating layer |
| `:RexLabel [name]` | Name this pane |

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
| `g:rex_agents` | `pi`, `opencode`, `claude`, `codex`, `gemini`, … | Which foreground programs count as an agent |
| `g:rex_runner_label` | `'rex-runner'` | The label `:RexRun` looks for, and creates |
| `g:rex_split_ratio` | `40` | Percent of the split `:RexSplit` gives the new pane |
| `g:rex_runner_delay` | `300` | Milliseconds to wait before typing into a fresh runner |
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

## Talking to an agent

`:RexSend`, `:RexRef` and `:RexSnippet` go to one pane: the one you pinned with
`:RexTarget` (a block id, a label like `pi`, or `clear`), the one you used last,
or the only agent pane open. With several agents open, `:RexTarget` without an
argument lists them and `:RexTarget {label}` picks one.

Discovery is measured rather than guessed: Rex reports the foreground process,
so `pi` shows up as `node` with `argv0` `pi`, and `opencode` as `opencode.exe`;
the program status `app` (OSC 7501) is the second opinion. Anything in
`g:rex_agents` counts.

Sending is a paste through the server, so the text arrives byte for byte — tabs,
newlines and all. `!` submits by sending Enter as its own key event, which means
a multi-line message is never split into several submissions. When the target
program has bracketed paste off, a multi-line paste may still be cut short by
the program; the plugin says so once instead of guessing.

## Review comments

`:RexComment {note}` on a line or a visual range collects a comment. `:RexComments`
opens them in a scratch buffer, one block per comment:

```text
src/a.vim:12-20
    the code
    that was selected
note: this is wrong because
```

That buffer is the source of truth when it is open: edit a `note:` line to
reword it, delete a block to drop the comment, then `:RexCommentsSend` (or
`:RexCommentsSend!` to submit). No marks, no extmarks, nothing to fall out of
step with the text.

## Keys

Every command has a `<Plug>` target: `<Plug>(rex-nav-left)`,
`<Plug>(rex-resize-up)`, `<Plug>(rex-swap-down)`, `<Plug>(rex-close)`,
`<Plug>(rex-back)`, `<Plug>(rex-zoom)`. Map them to whatever you like:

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
test/lint.sh                        # markdown, Vim9 purity, shell, client actions, compile
test/rex-half.sh                    # Lua syntax + `rex config check` of the Rex half
test/run.sh                         # unit tests, no Rex needed
test/integration/run.sh             # scratch Rex session; skips without a server
test/integration/api-contract.sh    # the Rex API surface we depend on, by name
test/integration/screenlib.sh       # the screen helpers, incl. that they fail when they should
test/integration/rex-half-load.sh   # loads rex/vim_rex.lua in a scratch server it starts
test/integration/nav.sh             # a real Vim in a real Rex pane; same skip
test/integration/status.sh          # OSC 7501 from a pane Vim, read back from the server
test/integration/events.sh          # another pane's status, read from rex#statusline()
test/integration/agent.sh           # real sends into a real pane, read back byte for byte
test/integration/pane.sh            # split, runner reuse, capture, label, float
```

Two helpers are sourced, not run: `test/lib/screen.sh` reads what a pane draws
from the server's emulator state, and `test/lib/vimrun.sh` plus `test/lib/shot.sh`
capture a failing pane's evidence and render it to an image. See `:help
rex-debugging` for which channel answers which question, and `:help
rex-testing-keys` for driving keystrokes through the app with `client.key`.

CI runs every suite. The integration ones create and destroy their own session
and never touch yours, and they skip themselves where no Rex server is
reachable. Set `VIM_REX_REQUIRE_REX=1` wherever rex is supposed to be present:
a missing rex or server then fails the suite instead of skipping it, so a green
run cannot mean "never ran".

## License

MIT. See [LICENSE](LICENSE).
