"""Verify the arithmetic and authority subset of the EPUB design. No reader verdict."""
from itertools import product
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile

sys.path.append(str(Path(__file__).resolve().parents[2] / "scripts"))
import check_modes

ROOT = Path(__file__).resolve().parents[2]
SRC = Path("tests/epub/proofs")
PROOF = SRC / "EpubPolicy.lean"
THEOREMS = """charge_spec charge_success represented product_spec ledger_bound clipped issuance
authority_spec stale stale_conditions abandon revoked_before_signal extent_spec fresh_or_max publish_iff
publishes_spec rejected_preserves rejected_keeps_all nonsuccess_preserves install_spec
rank_spec tier_mem stream_mem same_rank stream_sorted dedup_seen dedup_new dedup_sublist dedup_sub
dedup_nodup dedup_complete dedup_min cover_nodup cover_exact cover_min_rank cover_sorted""".split()
# 633 policy rows, 8 rank rows and every candidate list of up to three items
# over ranks 0..3 and members 0..2.
CASES = 633 + 8 + sum(12**n for n in range(4))


def cover_oracle(items):
    """Independent of the staged scan: each member's best (rank, position), sorted."""
    best = {}
    for position, (rank, member) in enumerate(items):
        if 1 <= rank <= 3 and (member not in best or (rank, position) < best[member]):
            best[member] = (rank, position)
    return [(rank, member) for member, (rank, _) in sorted(best.items(), key=lambda kv: kv[1])]


def spelled(items):
    return ",".join(f"{rank}.{member}" for rank, member in items) or "-"


def cases():
    limit = 2**64 - 1
    small = 2**32 - 1
    values = [0, 1, 2, 3, small, limit-1, limit]
    for a, b in product(values, repeat=2):
        yield "i", a, b, a+1 if a < b else a, a < b
        for c in values:
            ok = a+b <= c
            yield "c", a, b, c, a+b if ok else a, ok, ok, a*b <= c
    for n, f in product([*range(9), small-1, small], repeat=2):
        visible = [i for i in (f-1, f, f+1) if 0 <= i < n and f < n]
        yield "w", n, f, min(visible, default=0), max(visible, default=0), bool(visible)
    for flags, diff in product(range(16), range(7)):
        yield "t", flags, diff, flags == 15 and diff == 0
    for accepted, dropped, failed in product([False, True], repeat=3):
        yield "p", accepted, dropped, failed, accepted and not dropped and not failed
    for legacy, hint, image in product([False, True], repeat=3):
        yield "r", legacy, hint, image, 1 if legacy else 2 if hint else 3 if image else 0
    options = [(rank, member) for rank in range(4) for member in range(3)]
    for n in range(4):
        for items in product(options, repeat=n):
            yield "k", spelled(items), spelled(cover_oracle(items))


def compare(label, text):
    rows = [" ".join(str(field).lower() for field in case) for case in cases()]
    if len(rows) != CASES or len(set(rows)) != CASES:
        raise ValueError("invalid independent oracle")
    for i, (actual, expected) in enumerate(zip(text.splitlines(), rows, strict=True)):
        if actual != expected:
            raise ValueError(f"{label} row {i}: got {actual!r}, expected {expected!r}")


def audit(text):
    found = re.findall(r"^'EpubPolicy\.(\w+)' (.*)$", text, re.M)
    if [name for name, _ in found] != THEOREMS:
        raise ValueError("missing, duplicated or unexpected theorem report")
    for name, desc in found:
        if desc == "does not depend on any axioms":
            continue
        result = re.fullmatch(r"depends on axioms: \[([^\]]+)\]", desc)
        if not result or set(result[1].split(", ")) - {"propext", "Classical.choice", "Quot.sound"}:
            raise ValueError(f"unapproved assumptions for {name}: {desc}")


def pinned_tool(name):
    """Use the checkout's mise toolchain for both the proof and the replay."""
    path = subprocess.check_output(["mise", "which", name], cwd=ROOT, text=True).strip()
    if not path or not Path(path).is_file():
        raise RuntimeError(f"mise did not resolve {name} to an installed tool")
    return path


def check(evidence):
    evidence = evidence.resolve(strict=True)
    home = Path(subprocess.check_output([str(ROOT / ".raven/raven"), "home"], cwd=ROOT, text=True).strip()).resolve()
    if not any(evidence.is_relative_to(base) for base in ((ROOT / ".raven").resolve(), home)) or not evidence.is_dir():
        raise ValueError("use a directory under the checkout's Raven home")
    work = Path(tempfile.mkdtemp(dir=evidence, prefix="policy."))
    env = dict(os.environ, LEAN_PATH=str(work), RAVEN_LEAN_SRC=str(SRC), RAVEN_LEAN_OLEAN=str(work))

    lean = pinned_tool("lean")
    odin = pinned_tool("odin")

    def invoke(log, *cmd, both=False):
        print("$", shlex.join(map(str, cmd)), file=log, flush=True)
        result = subprocess.run(cmd, cwd=ROOT, env=env, capture_output=True, text=True, timeout=480)
        print(result.stdout, result.stderr, sep="", end="", file=log)
        print("exit", result.returncode, file=log, flush=True)
        result.check_returncode()
        return result.stdout + result.stderr if both else result.stdout

    inputs = [PROOF, SRC / "Vectors.lean", Path("tests/epub/vectors/main.odin"),
              *Path("policy").glob("*.odin")]
    before = {p: p.read_bytes() for p in inputs}
    with (evidence / "lean.log").open("x") as log:
        if re.findall(r"^theorem (\w+)", PROOF.read_text(), re.M) != THEOREMS:
            raise ValueError("proof inventory changed")
        # `raven lean` looks for lean-odin/ in the working directory, which a consumer
        # checkout does not have, so run the same two steps against the pinned submodule.
        audit_tool = "vendor/raven/lean-odin/audit_axioms.py"
        env["RAVEN_TOOL_LEAN"] = lean
        root = str(ROOT / SRC)
        invoke(log, lean, "-DwarningAsError=true", f"--root={root}", PROOF)
        if "axiom audit ok" not in invoke(log, sys.executable, "-B", audit_tool, "axioms", PROOF):
            raise ValueError("missing Raven axiom audit")
        invoke(log, lean, "-DwarningAsError=true", f"--root={root}", "-o", work / "EpubPolicy.olean", PROOF)
        if "definition audit ok" not in invoke(log, sys.executable, "-B", audit_tool, "defs", PROOF):
            raise ValueError("missing Raven definition audit")
        report = work / "Report.lean"
        report.write_text("import EpubPolicy\n" + "".join(f"#print axioms EpubPolicy.{name}\n" for name in THEOREMS))
        audit(invoke(log, lean, report))
        print("audited", len(THEOREMS), "EPUB policy theorems", file=log)
    with (evidence / "vectors.log").open("x") as log:
        compare("Lean", invoke(log, lean, "--run", SRC / "Vectors.lean"))
        for mode in check_modes.modes():
            exe = work / ("policy-" + mode)
            invoke(log, odin, "build", "tests/epub/vectors", "-vet", "-o:" + mode, f"-out:{exe}")
            compare(mode, invoke(log, exe))
            print(mode, CASES, "EPUB policy cases matched Lean and Python", file=log)
    with (evidence / "odin-tests.log").open("x") as log:
        for mode in check_modes.modes():
            for package in ("policy", "tests/epub/policy"):
                out = invoke(log, odin, "test", package, "-vet", "-o:" + mode,
                             "-define:ODIN_TEST_TRACK_MEMORY=true", "-define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true",
                             f"-out:{work / ('test-' + mode)}", both=True)
                if "All tests were successful." not in out or "skipped" in out.lower():
                    raise ValueError(f"{package} {mode}: tests did not all pass")
                print(package, mode, "unit tests passed", file=log)
    if any(p.read_bytes() != data for p, data in before.items()):
        raise ValueError("EPUB policy changed during verification")
    print(f"EPUB policy: {len(THEOREMS)} audited theorems, {CASES} cases matched in {check_modes.describe()}", flush=True)


if __name__ == "__main__":
    os.chdir(ROOT)
    given = sys.argv[1] if len(sys.argv) > 1 else os.environ.get("RAVEN_RUN_DIR")
    if not given:
        raise SystemExit("run through `.raven/raven builds run --` or pass a directory")
    check(Path(given))
