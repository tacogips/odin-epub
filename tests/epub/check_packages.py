"""Package boundary gate: unchanged deps.py on root, policy and real consumers.

Checks, in order: Apple imports stay in the target-specific adapter, every
production file (whatever its build tag) imports only Odin packages and its own
policy and declares no foreign code, the exact local compiler directories of
each entry, a compiling staged transitive forbidden import rejected by name
between two clean passes, and the native libraries a headless consumer links.

Usage: check_packages.py [WORK_DIR]  (default: `bin/raven builds run` supplies the directory)
"""
from pathlib import Path
import platform
import subprocess
import sys

import check_core as core

sys.path.append(str(Path(__file__).resolve().parents[2] / "scripts"))
import check_modes
import raven_output

DARWIN = core.ROOT / ".agents/skills/odin-package-design/scripts/darwin_imports.py"
SYSTEM = ("/usr/lib/", "/System/Library/Frameworks/Foundation.framework/")


def darwin_imports(work):
    done = core.run([sys.executable, "-B", DARWIN, ".", "--portable", "policy"])
    (work / "darwin-imports.log").write_text(done.stdout)
    if done.returncode:
        raise ValueError("Apple imports outside the target adapter:\n" + done.stdout)
    print(done.stdout.strip())


def native_links(work):
    """Only the system C library and runtime may be linked, and only on tested macOS."""
    if platform.system() != "Darwin":
        raise ValueError("native link inspection is tested on macOS only")
    exe = core.build(core.CONSUMER, check_modes.select("checked", "speed")[-1], work, "native")
    links = subprocess.check_output(["otool", "-L", exe], text=True)
    (work / "native.log").write_text(links)
    libraries = [line.strip().split(" (compatibility")[0] for line in links.splitlines()[1:]]
    if not libraries or any(not name.startswith(SYSTEM) for name in libraries):
        raise ValueError(f"unexpected native dependencies: {libraries}")
    print(f"Native links: {len(libraries)} system libraries, no third-party or framework imports")


def main(work):
    work.mkdir(parents=True, exist_ok=True)
    darwin_imports(work)
    core.audit_real_tree(work)
    core.seeded_controls(work)
    native_links(work)
    print("EPUB package boundaries verified")


if __name__ == "__main__":
    main(raven_output.run_dir(sys.argv) / "packages")
