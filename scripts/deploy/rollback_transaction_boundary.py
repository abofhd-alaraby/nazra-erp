#!/usr/bin/env python3
"""Read outer transaction boundaries from a rollback SQL file.

Blank lines, SQL comments, and psql meta-command lines are ignored. Only the
first and last significant SQL statements decide whether the file is wrapped.
"""
from __future__ import annotations

import argparse
from pathlib import Path
import re
import sys


def strip_sql_comments(text: str) -> str:
    """Remove line and block comments while preserving quoted text/newlines."""
    out: list[str] = []
    i = 0
    block = False
    quote: str | None = None
    while i < len(text):
        if block:
            if text.startswith("*/", i):
                block = False
                out.extend("  ")
                i += 2
            else:
                out.append("\n" if text[i] == "\n" else " ")
                i += 1
            continue
        if quote is not None:
            ch = text[i]
            out.append(ch)
            if ch == quote:
                if i + 1 < len(text) and text[i + 1] == quote:
                    out.append(text[i + 1])
                    i += 2
                    continue
                quote = None
            i += 1
            continue
        if text.startswith("--", i):
            while i < len(text) and text[i] != "\n":
                out.append(" ")
                i += 1
            continue
        if text.startswith("/*", i):
            block = True
            out.extend("  ")
            i += 2
            continue
        ch = text[i]
        if ch in ("'", '"'):
            quote = ch
        out.append(ch)
        i += 1
    return "".join(out)


def significant_sql(text: str) -> str:
    """Return SQL with comments/meta commands removed and whitespace normalized."""
    cleaned = strip_sql_comments(text)
    lines = []
    for line in cleaned.splitlines():
        if line.lstrip().startswith("\\"):
            continue
        if line.strip():
            lines.append(line.strip())
    return " ".join(lines)


def boundary_statements(text: str) -> tuple[str, str]:
    sql = significant_sql(text)
    if not sql:
        return "", ""
    # The wrapper tokens are deliberately matched as whole first/last statements,
    # with whitespace accepted around the semicolon. Interior SQL is not parsed.
    first_match = re.match(r"(?is)^\s*(begin)\s*;", sql)
    last_match = re.search(r"(?is)(commit|rollback)\s*;\s*$", sql)
    first = first_match.group(1).casefold() if first_match else ""
    last = last_match.group(1).casefold() if last_match else ""
    return first, last


def has_outer_transaction(text: str) -> bool:
    first, last = boundary_statements(text)
    return first == "begin" and last in {"commit", "rollback"}


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--first", action="store_true")
    group.add_argument("--last", action="store_true")
    group.add_argument("--wrapped", action="store_true")
    parser.add_argument("file")
    args = parser.parse_args(argv)
    try:
        text = Path(args.file).read_text(encoding="utf-8")
    except (OSError, UnicodeError) as exc:
        print(f"cannot read SQL file: {exc}", file=sys.stderr)
        return 2
    first, last = boundary_statements(text)
    if args.first:
        print(first)
        return 0
    if args.last:
        print(last)
        return 0
    wrapped = first == "begin" and last in {"commit", "rollback"}
    print("wrapped" if wrapped else "unwrapped")
    return 0 if wrapped else 1


if __name__ == "__main__":
    raise SystemExit(main())
