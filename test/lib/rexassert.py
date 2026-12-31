#!/usr/bin/env python3
"""Assertions over Rex JSON read from stdin, for the workflows.

The workflows are YAML, and a multi-line Python block inside a YAML block scalar
is a trap: a line at column 0 ends the block and the workflow stops parsing. It
cost four debugging cycles before this file existed. Keep programs here.

    rexassert.py bindings PATH_FRAGMENT    a binding is sourced from that path
    rexassert.py handled true|false        the client.key reply's handled flag
    rexassert.py field NAME                print a JSON field, for the shell
    rexassert.py count LIST                print the length of a JSON list

Each exits non-zero with a readable message when the assertion fails.
"""

import json
import sys


def main(argv):
    if len(argv) < 2:
        sys.exit(__doc__)
    what = argv[1]
    data = json.load(sys.stdin)

    if what == "bindings":
        fragment = argv[2]
        sources = sorted({b.get("source", "") for b in data.get("bindings", [])})
        if not any(fragment in source for source in sources):
            sys.exit(f"no binding is sourced from {fragment}; sources were {sources}")
        print(f"bindings total {len(data['bindings'])}, from {fragment}")

    elif what == "handled":
        want = argv[2].lower() == "true"
        got = bool(data.get("handled"))
        if got != want:
            sys.exit(f"handled was {got}, wanted {want}: {json.dumps(data)}")
        print(f"handled={got}")

    elif what == "field":
        print(data.get(argv[2], ""))

    elif what == "count":
        items = data.get(argv[2], [])
        if not isinstance(items, list):
            sys.exit(f"{argv[2]} is not a list: {type(items).__name__}")
        print(len(items))

    else:
        sys.exit(f"unknown assertion: {what}")


main(sys.argv)
