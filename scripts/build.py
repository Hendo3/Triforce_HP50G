
#!/usr/bin/env python3

import argparse
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HEADER = "%%HP: T(3)A(R)F(.);\n"

CHARMAP = str.maketrans({
    "«": r"\<<",
    "»": r"\>>",
})


def build(source: Path) -> Path:
    source = source.resolve()
    name = source.stem

    if source.suffix != ".rpl":
        raise ValueError("Expected a .rpl source file")

    if not re.fullmatch(r"[A-Z][A-Z0-9]{0,7}", name):
        raise ValueError(f"Invalid target name: {name}")

    code = source.read_text(encoding="utf-8")
    code = code.translate(CHARMAP)

    payload = (HEADER + code.rstrip() + "\n").encode("ascii")

    target = ROOT / "build" / name
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(payload)

    return target


def main():
    parser = argparse.ArgumentParser(
        description="HP 50g User RPL build tool"
    )
    parser.add_argument("source", type=Path)
    args = parser.parse_args()

    try:
        target = build(args.source)
    except (OSError, ValueError) as exc:
        parser.exit(1, f"BUILD FAILED: {exc}\n")

    print(f"BUILD OK: {target}")
    print(f"SIZE: {target.stat().st_size} bytes")


if __name__ == "__main__":
    main()
