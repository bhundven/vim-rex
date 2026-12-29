# Security policy

## Reporting a vulnerability

Use GitHub's private vulnerability reporting: **Security** tab →
**Report a vulnerability**. That opens a private advisory that only the
maintainer can see.

If you cannot use it, email <bryanhundven@gmail.com> with `vim-rex` in the
subject.

Please do not open a public issue for a vulnerability.

Useful in a report: the Vim version (`vim --version | head -1`), the `rex
version` output, the command or key sequence involved, and what an attacker
gains. A proof of concept helps more than a severity label.

## Supported versions

Pre-1.0: only the latest release and `main` get fixes.

## Scope

This plugin talks to Rex and to Vim; it does not implement either. Reports
about `rex` itself or about Vim belong upstream.

In scope, because this is where the plugin touches something an attacker could
influence:

- **Command construction.** The plugin runs `rex` with argv lists and never a
  shell string. A path, block label, or agent name that reaches a shell instead
  is a bug worth reporting.
- **Terminal escape output.** Program status is written with OSC 7501 and
  base64-encoded messages. Content that escapes its encoding or its terminal
  control sequence is in scope.
- **Data sent to agents.** `:RexSnippet`, `:RexRef`, `:RexComment(s)` and
  `:RexCommentsSend` read buffers and send them into a pane. Anything that
  makes them send more than the user selected is in scope.
- **The Rex-side Lua half** (`rex/vim_rex.lua`), which runs inside the Rex
  config process.

## What this plugin does not protect against

It is an editor plugin running with your privileges: anyone who can already
write to your Vim configuration, your `$REX_BLOCK` or your `rex` binary can do
whatever they like. Reports that require that level of access are not
vulnerabilities here.
