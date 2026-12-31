#!/usr/bin/env bash
# Render a pane to an image, so the screen can be looked at rather than guessed
# at from text.
#
# `terminal.format` ignores its `format` argument on api 31, but the CLI honours
# `--format=vt`, which keeps the escape sequences — colours, bold, reverse video.
# Those are rendered here into a PNG, which an image-capable reader can look at.
#
#   source test/lib/shot.sh
#   pane_shot out.png SESSION BLOCK              # a pane on the local server
#   pane_shot out.png - "rex -S forge capture -s S -b B --format=vt --trim"
#
# What this is and is not:
#   * it is the pane's content, styled: what the terminal would draw
#   * it is NOT the app's chrome — tab strip, sidebar, focus ring, how a float
#     composites, notification banners live only in the macOS app
#   * colours come out of the emulator's palette, so they resemble the terminal
#     rather than the app's themed rendering
#
# macOS cannot screenshot over ssh: `screencapture` answers "could not create
# image from display" (TCC) and `launchctl asuser` needs root. Rendering from the
# emulator's own output needs no permission at all.

pane_shot() {
  local out=${1:?usage: pane_shot OUT SESSION BLOCK | pane_shot OUT - "capture command"}
  local tmp
  tmp=$(mktemp -d)
  if [[ ${2:-} == - ]]; then
    [[ -n ${3:-} ]] || { echo "pane_shot: missing capture command" >&2; return 1; }
    eval "$3" >"$tmp/pane.vt" 2>/dev/null
  else
    rex capture -s "${2:?}" -b "${3:?}" --format=vt --trim >"$tmp/pane.vt" 2>/dev/null
  fi
  if [[ ! -s $tmp/pane.vt ]]; then
    echo "pane_shot: no terminal output captured" >&2
    rm -rf "$tmp"; return 1
  fi

  aha --black <"$tmp/pane.vt" >"$tmp/pane.html"
  # monospace, dark, no margins: as close to the pane as the renderer gets
  sed -i '1i <style>body{font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:14px;background:#000;color:#ddd;padding:6px;margin:0}</style>' "$tmp/pane.html"

  local width height
  width=$(( $(wc -L <"$tmp/pane.vt") * 9 + 40 ))
  height=$(( $(wc -l <"$tmp/pane.vt") * 19 + 40 ))
  ((width < 700)) && width=700
  ((height < 200)) && height=200
  ((width > 3000)) && width=3000

  google-chrome --headless=new --disable-gpu --no-sandbox --hide-scrollbars \
    --window-size="$width,$height" --screenshot="$out" "file://$tmp/pane.html" \
    >/dev/null 2>&1
  rm -rf "$tmp"
  [[ -s $out ]] || { echo "pane_shot: the renderer produced nothing" >&2; return 1; }
  printf '%s\n' "$out"
}
