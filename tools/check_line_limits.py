#!/usr/bin/env python3
"""Enforces the 1000-line limit on handwritten code, test, and tool files."""
import os
import sys

MAX_LINES = 1000
EXTENSIONS = (".lua", ".py", ".sh", ".xml")
SKIP_DIRS = {".git", "Data", "Locales", "Media", "contrib", "docs", "__pycache__"}

# Pre-existing legacy test files slightly over 1000 lines: capped at their current size
# so they cannot grow further; remove entries once split below MAX_LINES.
LEGACY_CAPS = {
    "tests/suite/02_data_capture.lua": 1001,
    "tests/suite/03_quests.lua": 1009,
    "tests/suite/04_tooltip.lua": 1008,
    "tests/suite/10_world_map.lua": 1028,
    "tests/suite/13_observations.lua": 1021,
    "tests/suite/16_tooltip.lua": 1026,
}


def count_lines(path):
    with open(path, "rb") as handle:
        data = handle.read()
    if not data:
        return 0
    return data.count(b"\n") + (0 if data.endswith(b"\n") else 1)


def main(root):
    violations = []
    checked = 0
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
        for name in sorted(filenames):
            if not name.endswith(EXTENSIONS):
                continue
            full = os.path.join(dirpath, name)
            rel = os.path.relpath(full, root).replace(os.sep, "/")
            checked += 1
            lines = count_lines(full)
            cap = LEGACY_CAPS.get(rel, MAX_LINES)
            if lines > cap:
                violations.append((lines, cap, rel))
    if violations:
        for lines, cap, rel in violations:
            print(f"ERROR: {rel}: {lines} lines (limit {cap})", file=sys.stderr)
        return 1
    print(f"line limits: {checked} files OK (max {MAX_LINES})")
    return 0


if __name__ == "__main__":
    target = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    sys.exit(main(target))
