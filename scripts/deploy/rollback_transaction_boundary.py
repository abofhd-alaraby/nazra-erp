#!/usr/bin/env python3
"""Validate a rollback file's single, top-level transaction wrapper.

SQL comments, quoted literals, dollar-quoted function bodies, and psql meta-command
lines are ignored while splitting top-level statements. A valid file has one BEGIN
as its first statement and exactly one final COMMIT or ROLLBACK. Other top-level
transaction controls, including savepoint controls, are rejected.
"""
from __future__ import annotations

import argparse
from pathlib import Path
import re
import sys


_DOLLAR_TAG = re.compile(r"\$([A-Za-z_][A-Za-z_0-9]*|)\$")
_WORD = re.compile(r"^\s*([A-Za-z_][A-Za-z_0-9]*)\b", re.S)
_BEGIN = re.compile(r"(?is)^\s*BEGIN(?:\s+(?:WORK|TRANSACTION))?\s*;\s*$")
_END = re.compile(r"(?is)^\s*(COMMIT|ROLLBACK)(?:\s+WORK)?\s*;\s*$")


def top_level_statements(text: str) -> list[str]:
    """Split SQL at semicolons outside comments, strings, identifiers and dollar quotes."""
    statements: list[str] = []
    current: list[str] = []
    i = 0
    n = len(text)
    line_prefix = True
    while i < n:
        ch = text[i]

        # psql meta-commands occupy their own line. Ignore them only outside SQL
        # literals/comments and when no SQL text precedes the backslash on the line.
        if line_prefix and ch.isspace():
            current.append(ch)
            i += 1
            continue
        if line_prefix and ord(ch) == 92:
            while i < n and ord(text[i]) != 10:
                i += 1
            if i < n:
                i += 1
            line_prefix = True
            continue

        if text.startswith("--", i):
            while i < n and ord(text[i]) != 10:
                i += 1
            continue
        if text.startswith("/*", i):
            depth = 1
            i += 2
            while i < n and depth:
                if text.startswith("/*", i):
                    depth += 1
                    i += 2
                elif text.startswith("*/", i):
                    depth -= 1
                    i += 2
                else:
                    if ord(text[i]) == 10:
                        line_prefix = True
                    i += 1
            continue

        # Dollar-quoted bodies (commonly PL/pgSQL functions) are opaque to the
        # top-level transaction scan. Their internal semicolons/control words do
        # not govern the enclosing rollback transaction.
        if ch == "$":
            tag = _DOLLAR_TAG.match(text, i)
            if tag:
                delimiter = tag.group(0)
                end = text.find(delimiter, tag.end())
                if end < 0:
                    current.append(" ")
                    i = n
                    break
                current.append(" ")
                i = end + len(delimiter)
                line_prefix = False
                continue

        # Single-quoted strings and double-quoted identifiers are also opaque.
        if ch in ("'", '"'):
            quote = ch
            current.append(" ")
            escaped_string = quote == "'" and i > 0 and text[i - 1] in "Ee" and (
                i == 1 or not (text[i - 2].isalnum() or text[i - 2] == "_")
            )
            i += 1
            while i < n:
                if escaped_string and ord(text[i]) == 92 and i + 1 < n:
                    i += 2
                    continue
                if text[i] == quote:
                    if i + 1 < n and text[i + 1] == quote:
                        i += 2
                        continue
                    i += 1
                    break
                if ord(text[i]) == 10:
                    line_prefix = True
                i += 1
            else:
                line_prefix = False
            line_prefix = False
            continue

        if ch == ";":
            statements.append("".join(current).strip() + ";")
            current.clear()
            i += 1
            line_prefix = False
            continue

        current.append(ch)
        if ord(ch) == 10:
            line_prefix = True
        elif not ch.isspace():
            line_prefix = False
        i += 1

    trailing = "".join(current).strip()
    if trailing:
        statements.append(trailing)
    return statements


def _command(statement: str) -> str:
    match = _WORD.match(statement)
    return match.group(1).casefold() if match else ""


def boundary_statements(text: str) -> tuple[str, str]:
    """Return normalized first and last boundary words for compatibility."""
    statements = top_level_statements(text)
    first = _command(statements[0]) if statements else ""
    last = _command(statements[-1]) if statements else ""
    if first != "begin":
        first = ""
    if last not in {"commit", "rollback"}:
        last = ""
    return first, last


def has_outer_transaction(text: str) -> bool:
    statements = top_level_statements(text)
    if len(statements) < 2 or not _BEGIN.fullmatch(statements[0]):
        return False
    if not _END.fullmatch(statements[-1]):
        return False

    controls = {
        "begin", "commit", "end", "rollback", "abort", "savepoint", "release",
    }
    control_positions = [i for i, statement in enumerate(statements) if _command(statement) in controls]
    if control_positions != [0, len(statements) - 1]:
        return False

    # Reject START TRANSACTION and PREPARE TRANSACTION in any form. Requiring
    # precisely the first BEGIN and last plain COMMIT/ROLLBACK also rejects
    # COMMIT/ROLLBACK AND CHAIN, ROLLBACK TO, and prepared-transaction variants.
    for statement in statements:
        words = re.match(r"(?is)^\s*([A-Za-z_][A-Za-z_0-9]*)(?:\s+([A-Za-z_][A-Za-z_0-9]*))?", statement)
        if words and words.group(1).casefold() in {"start", "prepare"} and (
            words.group(2) or ""
        ).casefold() == "transaction":
            return False
    return True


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
    wrapped = has_outer_transaction(text)
    print("wrapped" if wrapped else "unwrapped")
    return 0 if wrapped else 1


if __name__ == "__main__":
    raise SystemExit(main())
