#!/usr/bin/env python3
"""Parses every Swift source with tree-sitter and reports syntax errors.

Requires: pip install tree_sitter tree_sitter_swift
Grammar-level check only (no type checking) — complements Xcode builds.
"""

from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "LumaFilm"


def main() -> int:
    try:
        from tree_sitter import Language, Parser
        import tree_sitter_swift
    except Exception as exc:  # noqa: BLE001
        print(f"tree-sitter not available: {exc}")
        return 2

    parser = Parser(Language(tree_sitter_swift.language()))
    files = sorted(APP.rglob("*.swift")) + sorted((ROOT / "LumaFilmCapture").rglob("*.swift")) + sorted((ROOT / "Shared").rglob("*.swift"))
    total_errors = 0
    for path in files:
        source = path.read_bytes()
        tree = parser.parse(source)
        if not tree.root_node.has_error:
            continue
        problems: list[str] = []

        def walk(node) -> None:
            if node.type == "ERROR" or node.is_missing:
                line, column = node.start_point
                snippet = source[node.start_byte:min(node.end_byte, node.start_byte + 70)].decode("utf-8", "replace")
                snippet = snippet.replace("\n", "⏎")
                kind = "MISSING" if node.is_missing else "ERROR"
                problems.append(f"  line {line + 1}:{column + 1} {kind} {node.type!r} {snippet!r}")
                return
            for child in node.children:
                walk(child)

        walk(tree.root_node)
        if problems:
            total_errors += len(problems)
            print(f"{path.relative_to(ROOT)}")
            for problem in problems[:12]:
                print(problem)

    print(f"\nparsed {len(files)} Swift files, {total_errors} syntax problem(s)")
    return 1 if total_errors else 0


if __name__ == "__main__":
    sys.exit(main())
