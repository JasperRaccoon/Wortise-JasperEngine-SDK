#!/usr/bin/env python3
"""Stage a single self-contained header, embedding the exact shared Lua policy at build time."""
import argparse
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def header():
    template = (ROOT / "cpp/WortiseController.hpp").read_text(encoding="utf-8")
    policy = (ROOT / "lua/wortise_controller.lua").read_text(encoding="utf-8")
    marker = '#include "WortisePolicy.inc"'
    if template.count(marker) != 1 or ')JASPER_WORTISE"' in policy:
        raise ValueError("Invalid Wortise policy delimiter")
    literal = 'R"JASPER_WORTISE(' + policy + ')JASPER_WORTISE"'
    return template.replace(marker, literal).encode("utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="Generated include directory")
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    file = args.output / "WortiseController.hpp"
    data = header()
    if not file.exists() or file.read_bytes() != data:
        if args.check:
            parser.error("Generated header missing or stale")
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(data)
