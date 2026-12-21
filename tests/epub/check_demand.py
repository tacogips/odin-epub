"""Check the independent Quint model and retain Rust ITF for public API replay."""
import json
import os
from pathlib import Path
import subprocess
import sys

MODEL = "demand.qnt"
CASES = {
    "supersedeTest": (11, "absent"),
    "faultTest": (14, "ready"),
    "abandonTest": (13, "invalid"),
    "cancelTest": (8, "stale"),
    "overlapTest": (13, "pending"),
    "drainTest": (18, "closed"),
    "refreshTest": (25, "exhausted"),
    "exhaustionTest": (12, "invalid"),
}
OPS = set("top search begin run fault finish take acquire release abandon cancel close retry refresh".split())
FIELDS = set("active attempt charged delivered focus gen issued jump live page phase pins published reads slots stale target".split())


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
        if (set(a) != {"op", "index", "handle"} or set(z) != FIELDS or
                step["#meta"]["index"] != n or len(z["slots"]) != 5 or len(z["pins"]) != 4 or
                not step["status"]):
            raise ValueError(f"{path} step {n}: incomplete state")
        if not n:
            if a["op"] != "init" or old != z or not z["live"] or z["gen"] or any(z["slots"]):
                raise ValueError(f"{path}: missing initial state")
            continue
        if a["op"] not in OPS or old != states[n-1]["s"]:
            raise ValueError(f"{path} step {n}: invalid input or discontinuous history")
        if step["status"] == "stale":
            expected = dict(old, active=False, page=-1, issued=0, phase="empty", stale=old["stale"]+1)
            if z != expected:
                raise ValueError(f"{path} step {n}: stale result changed current demand")
        if step["status"] in {"closed", "invalid", "busy", "exhausted"} and z != old:
            raise ValueError(f"{path} step {n}: rejection changed state")
    return states[1:]


def witnesses(traces):
    rows = [step for trace in traces for step in trace]
    observed = {step["inp"]["op"] for step in rows}
    if observed != OPS:
        raise ValueError(f"missing actions {OPS - observed}")
    events = {(x["inp"]["op"], x["prev"]["phase"], x["status"]) for x in rows}
    required = {("finish", k, "stale") for k in ("success", "fault", "cancelled")}
    required |= {("abandon", k, "abandoned") for k in ("issued", "success")}
    required |= {("finish", "issued", "invalid"), ("run", "success", "invalid"),
                 ("run", "empty", "invalid"), ("abandon", "issued", "stale"),
                 ("refresh", "empty", "exhausted"), ("begin", "empty", "exhausted"),
                 ("acquire", "empty", "busy"), ("acquire", "empty", "invalid"),
                 ("close", "issued", "done"), ("retry", "empty", "pending")}
    if not required <= events:
        raise ValueError(f"missing transitions {required - events}")
    for active in (True, False):
        if not any(x["inp"]["op"] == "refresh" and x["prev"]["active"] == active and
                   x["status"] == "busy" for x in rows):
            raise ValueError(f"missing held refresh active={active}")


def run(work, name, args):
    result = subprocess.run(args, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=900)
    (work / (name + ".log")).write_text(f"{args!r}\n{result.stdout}\nexit {result.returncode}\n")
    result.check_returncode()
    return result.stdout


def check(work):
    work.mkdir()
    baseline = Path(MODEL).read_bytes()
    run(work, "check", [".raven/raven", "quint", "check", MODEL])
    args = [MODEL, "--backend", "rust"]
    run(work, "directed", ["quint", "test", *args, "--seed=12345", "--out-itf", work / "{test}.itf.json"])
    if set(work.glob("*.itf.json")) != {work / (name + ".itf.json") for name in CASES}:
        raise ValueError("incomplete directed cases")
    traces = [validate(work / (name + ".itf.json"), n, status) for name, (n, status) in CASES.items()]
    witnesses(traces)
    print("EPUB demand: 8 directed traces verified", flush=True)
    for seed in ("12345", "67890"):
        dest = work / seed
        dest.mkdir()
        output = run(work, seed, ["quint", "run", *args, "--seed=" + seed, "--invariant=safe",
                                  "--max-steps=40", "--max-samples=100", "--n-traces=100",
                                  "--out-itf", dest / "{seq}.itf.json"])
        if ("[ok] No violation found" not in output or "Checked invariants: safe" not in output or
                set(dest.iterdir()) != {dest / f"{n}.itf.json" for n in range(100)}):
            raise ValueError(f"missing invariant verdict or trace for seed {seed}")
        for path in dest.iterdir():
            validate(path, 41)
        print(f"EPUB demand: seed {seed} verified 100 Quint traces of 40 steps", flush=True)
    if Path(MODEL).read_bytes() != baseline:
        raise ValueError("model changed during verification")


def main(work):
    """Model checks, public API replay, stale-publication mutants, then the consumer codec."""
    import check_consumer
    import check_stale
    import replay_demand
    work.mkdir(parents=True, exist_ok=True)
    print("EPUB demand evidence", work.name, flush=True)
    check(work / "itf")
    replay_demand.replay(work / "itf", work)
    check_stale.control(work / "stale-control", work)
    check_consumer.check(work / "consumer")
    print("EPUB demand verified", flush=True)


if __name__ == "__main__":
    given = sys.argv[1] if len(sys.argv) > 1 else os.environ.get("RAVEN_RUN_DIR")
    if not given:
        raise SystemExit("run through `.raven/raven builds run --` or pass a directory")
    main(Path(given))
