"""Check the cover visit model, replay it through production decisions and mutate guards.

Veil checks the invariant in cover.qnt. The directed runs and 100 random runs for
each of seeds 12345 and 67890 are written as ITF, and every state is replayed by
the importing runner in tests/epub/cover through the policy package. The runner
compares each observable at init and after every step. A pristine pass is
required in debug builds and, in the release check, speed builds. Then four disposable copies of the policy
source each get one reversed or removed guard, must fail with the intended
assertion, and the restored copy must replay cleanly again.

Usage: check_cover.py [WORK_DIR]  (default: RAVEN_RUN_DIR from `raven builds run`)
"""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

sys.path.append(str(Path(__file__).resolve().parents[2] / "scripts"))
import check_modes

MODEL = "cover.qnt"
RUNNER = "tests/epub/cover"
# Directed runs in replay order, with the state count and the final status.
CASES = {
    "aliasTest": (5, "absent"),
    "priorityTest": (4, "invalid"),
    "limitTest": (5, "limit"),
    "itemLimitTest": (4, "limit"),
    "overItemTest": (3, "limit"),
    "cancelTest": (5, "invalid"),
    "damageTest": (6, "corrupt"),
    "damageWinsTest": (5, "accepted"),
    "skipTest": (4, "absent"),
    "reenterTest": (11, "started"),
}
OPS = {"start", "next", "reenter"}
FIELDS = set("items members order phase end cursor seen input output damaged offers loads".split())
SEEDS = ("12345", "67890")
TRACES, STEPS = 100, 30
# Each mutant: file, exact text, replacement, and the one expected first mismatch.
MUTANTS = {
    "reverse priority": ("for rank: u8 = 1; rank <= 3; rank += 1 {", "for rank: u8 = 3; rank >= 1; rank -= 1 {",
                         r"^MISMATCH priorityTest/0 order got 0,1,2 want 2,1,0$"),
    "bypass deduplication": ("if seen[word] & (1 << bit) != 0 {continue}", "if false {continue}",
                             r"^MISMATCH aliasTest/0 order got 0,1,2,3 want 0,2$"),
    "admit overrun": ("if compressed > item_input || inflated > item_output || compressed > w.input || inflated > w.output {",
                      "if false {", r"^MISMATCH limitTest/4 status got declined want limit$"),
    "ignore cancellation": ("case .Cancelled: w.end = .Cancelled", "case .Cancelled:",
                            r"^MISMATCH cancelTest/3 status got declined want cancelled$"),
}


def decode(obj):
    if set(obj) == {"#bigint"}:
        return int(obj["#bigint"])
    if set(obj) == {"#set"}:
        return frozenset(obj["#set"])
    return obj


def validate(path, count, outcome=None):
    raw = json.loads(path.read_bytes(), object_hook=decode)
    states = raw["states"]
    if (raw["#meta"]["status"] != "ok" or raw["#meta"]["source"] != MODEL or
            len(states) != count or (outcome and states[-1]["status"] != outcome)):
        raise ValueError(f"{path}: wrong verdict, length or outcome")
    for n, step in enumerate(states):
        a, old, z = step["inp"], step["prev"], step["s"]
        if set(a) != {"op", "a", "b"} or set(z) != FIELDS or step["#meta"]["index"] != n or not step["status"]:
            raise ValueError(f"{path} step {n}: incomplete state")
        if not n:
            if a["op"] != "init" or old != z or z["phase"] != "idle" or z["cursor"] or z["loads"]:
                raise ValueError(f"{path}: missing initial state")
            continue
        if a["op"] not in OPS or old != states[n-1]["s"]:
            raise ValueError(f"{path} step {n}: invalid input or discontinuous history")
        if step["status"] in {"busy", "invalid", "allowed"} and z != old:
            raise ValueError(f"{path} step {n}: rejection changed state")
    return states[1:]


def witnesses(traces):
    """The directed and random runs together must exercise every decision."""
    rows = [step for trace in traces for step in trace]
    if {step["inp"]["op"] for step in rows} != OPS:
        raise ValueError("missing actions")
    seen = {step["status"] for step in rows}
    needed = {"started", "declined", "accepted", "cancelled", "damaged", "skipped", "limit", "absent",
              "corrupt", "busy", "invalid", "allowed"}
    if not needed <= seen:
        raise ValueError(f"missing outcomes {needed - seen}")


def run(work, name, args, **kw):
    result = subprocess.run([str(a) for a in args], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            timeout=900, **kw)
    (work / (name + ".log")).write_text(f"{args!r}\n{result.stdout}\nexit {result.returncode}\n")
    return result


def listed(values):
    return ",".join(map(str, values)) or "-"


def line(name, n, step):
    a, z = step["inp"], step["s"]
    items = ",".join(f"{i['rank']}:{i['member']}" for i in z["items"])
    members = ",".join(f"{m['kind']}:{m['comp']}:{m['infl']}" for m in z["members"])
    seen = listed(sorted(z["seen"]))
    return "|".join(map(str, [name, n, a["op"], a["a"], a["b"], items, members, step["status"], z["phase"],
                              z["end"], z["cursor"], z["input"], z["output"], str(z["damaged"]).lower(),
                              z["loads"], listed(z["order"]), seen, listed(z["offers"])]))


def check_model(work):
    work.mkdir()
    baseline = Path(MODEL).read_bytes()
    done = run(work, "check", [".raven/raven", "quint", "check", MODEL])
    done.check_returncode()
    done = run(work, "veil", [".raven/raven", "quint", "verify", MODEL, "--invariant", "safe"])
    print(done.stdout, end="", flush=True)
    done.check_returncode()
    args = [MODEL, "--backend", "rust"]
    done = run(work, "directed", ["quint", "test", *args, "--seed=12345", "--out-itf", work / "{test}.itf.json"])
    done.check_returncode()
    if set(work.glob("*.itf.json")) != {work / (name + ".itf.json") for name in CASES}:
        raise ValueError("incomplete directed cases")
    traces = [(name, validate(work / (name + ".itf.json"), n, status)) for name, (n, status) in CASES.items()]
    print("EPUB cover: 10 directed traces verified", flush=True)
    for seed in SEEDS:
        dest = work / seed
        dest.mkdir()
        done = run(work, seed, ["quint", "run", *args, "--seed=" + seed, "--invariant=safe",
                                f"--max-steps={STEPS}", f"--max-samples={TRACES}", f"--n-traces={TRACES}",
                                "--out-itf", dest / "{seq}.itf.json"])
        done.check_returncode()
        if ("[ok] No violation found" not in done.stdout or "Checked invariants: safe" not in done.stdout or
                set(dest.iterdir()) != {dest / f"{n}.itf.json" for n in range(TRACES)}):
            raise ValueError(f"missing invariant verdict or trace for seed {seed}")
        for n in range(TRACES):
            traces.append((f"{seed}-{n}", validate(dest / f"{n}.itf.json", STEPS + 1)))
        print(f"EPUB cover: seed {seed} verified {TRACES} Quint traces of {STEPS} steps", flush=True)
    witnesses([steps for _, steps in traces])
    if Path(MODEL).read_bytes() != baseline:
        raise ValueError("model changed during verification")
    return traces


def write_steps(path, traces):
    total = 0
    with path.open("x") as out:
        for name, trace in traces:
            first = dict(inp=dict(op="init", a=0, b=0), s=trace[0]["prev"], status="done")
            for n, step in enumerate([first, *trace]):
                print(line(name, n, step), file=out)
                total += 1
    return total


def replay(work, steps, label, mode, cwd=None):
    """Build the runner against the policy tree under cwd (or this checkout) and replay."""
    exe = work.resolve() / f"{label}-{mode}"
    flag = "-debug" if mode == "debug" else "-o:speed"
    cmd = ["odin", "build", RUNNER, "-vet", "-warnings-as-errors", flag, f"-out:{exe}"]
    built = run(work, f"{label}-{mode}-build", cmd, cwd=cwd)
    if built.returncode:
        raise ValueError(f"{label} {mode} build failed:\n{built.stdout[-1800:]}")
    return run(work, f"{label}-{mode}", [exe, steps], cwd=cwd)


def mutate(work, steps, total, count):
    """Disposable copies of the policy and runner. The checked-in sources never change."""
    copy = work / "mutants"
    for folder in ("policy", RUNNER):
        shutil.copytree(folder, copy / folder, ignore=shutil.ignore_patterns("*_test.odin"))
    target = copy / "policy/cover.odin"
    live = Path("policy/cover.odin")
    original = target.read_bytes()
    if live.read_bytes() != original:
        raise ValueError("disposable copy differs from the checked-in source")
    marker = f"Compared {total} states from {count} traces"

    def replay_copy(label):
        return replay(work, steps, label, "debug", cwd=copy)

    pristine = replay_copy("pristine-copy")
    if pristine.returncode or pristine.stdout.splitlines() != [marker]:
        raise ValueError(f"pristine copy did not replay:\n{pristine.stdout[-1800:]}")
    for name, (before, after, expected) in MUTANTS.items():
        if original.count(before.encode()) != 1:
            raise ValueError(f"mutant {name}: guard text not unique")
        target.write_bytes(original.replace(before.encode(), after.encode()))
        done = replay_copy("mutant-" + name.replace(" ", "-"))
        lines = done.stdout.splitlines()
        if done.returncode == 0 or not any(re.fullmatch(expected[1:-1], text) for text in lines) or marker in lines:
            raise ValueError(f"mutant {name} was not rejected by the intended assertion:\n{done.stdout[-1800:]}")
        if target.read_bytes() == original or live.read_bytes() != original:
            raise ValueError(f"mutant {name} did not change a disposable copy only")
        print(f"EPUB cover: mutant '{name}' rejected with {expected[1:-1]}", flush=True)
    target.write_bytes(original)
    restored = replay_copy("restored-copy")
    if restored.returncode or restored.stdout.splitlines() != [marker] or live.read_bytes() != original:
        raise ValueError(f"restored copy did not replay cleanly:\n{restored.stdout[-1800:]}")
    print("EPUB cover: restored source replayed cleanly", flush=True)


def main(work):
    work.mkdir(parents=True, exist_ok=True)
    print("EPUB cover evidence", work.name, flush=True)
    traces = check_model(work / "itf")
    steps = (work / "steps").resolve()
    total = write_steps(steps, traces)
    marker = f"Compared {total} states from {len(traces)} traces"
    for mode in check_modes.select("debug", "speed"):
        done = replay(work, steps, "production", mode)
        if done.returncode or done.stdout.splitlines() != [marker]:
            raise ValueError(f"{mode} replay failed:\n{done.stdout[-1800:]}")
        print(mode, marker, flush=True)
    mutate(work, steps, total, len(traces))
    print("EPUB cover verified", flush=True)


if __name__ == "__main__":
    given = sys.argv[1] if len(sys.argv) > 1 else os.environ.get("RAVEN_RUN_DIR")
    if not given:
        raise SystemExit("run through `.raven/raven builds run --` or pass a directory")
    main(Path(given))
