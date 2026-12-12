#!/usr/bin/env python3
"""data/classes.json을 앱 번들 에셋으로 복사한다 (명세 §7.2 기본 번들 내장)."""

from __future__ import annotations

import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "data" / "classes.json"
TARGET = ROOT / "app" / "assets" / "classes.json"


def main() -> int:
    if not SOURCE.is_file():
        print(f"missing: {SOURCE}", file=sys.stderr)
        return 1
    TARGET.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(SOURCE, TARGET)
    print(f"{TARGET.relative_to(ROOT)} <- {SOURCE.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
