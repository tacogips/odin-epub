"""Find the pinned Raven binary and its verification directories."""

import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
RAVEN = ROOT / "bin/raven"


def run_dir(argv) -> Path:
    if len(argv) > 1:
        return Path(argv[1])
    given = os.environ.get("RAVEN_RUN_DIR")
    if not given:
        raise SystemExit("run through `bin/raven builds run --` or pass a directory")
    return Path(given)


def output_dir() -> Path:
    given = os.environ.get("RAVEN_OUTPUT_DIR")
    if not given:
        try:
            result = subprocess.run([RAVEN, "home", "--create"], cwd=ROOT,
                                    stdout=subprocess.PIPE, timeout=1800)
        except FileNotFoundError:
            raise SystemExit("bin/raven is missing; run `mise run build:raven`") from None
        if result.returncode:
            raise SystemExit(f"bin/raven home --create exited {result.returncode}")
        given = os.fsdecode(result.stdout).removesuffix("\n")
    if not given:
        raise SystemExit("Raven returned an empty output directory")
    output = Path(given).resolve()
    if not output.is_dir():
        raise SystemExit(f"Raven output is not a directory: {output}")
    return output
