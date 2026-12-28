#!/usr/bin/env python3
"""Ensure Terminus vendored tree matches patch_xcode_terminus REL_SOURCES."""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "ThreeOneOSFive"

# Keep in sync with scripts/patch_xcode_terminus.py REL_SOURCES + HWX templates
REQUIRED = [
    "terminus_bridge.m",
    "terminus_bridge.h",
    "terminus/LICENSE.txt",
    "terminus/resources/read_template.hwx",
    "terminus/resources/write_max_template.hwx",
    "kpf/patchfinder.m",
]


def main() -> int:
    missing = [p for p in REQUIRED if not (SRC / p).is_file()]
    if missing:
        for m in missing:
            print(f"FAIL terminus bundle: missing {m}", file=sys.stderr)
        return 1
    hwx = list((SRC / "terminus/resources").glob("*_template.hwx"))
    if len(hwx) < 10:
        print(f"FAIL terminus HWX templates: found {len(hwx)}", file=sys.stderr)
        return 1
    print(f"verify_terminus_sources: OK ({len(hwx)} HWX templates, bridge present)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())