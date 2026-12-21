"""Require a successful baseline and the specific stale-publication counterexample."""
from pathlib import Path
import shutil
import subprocess
import sys


def control(work, evidence):
    case = (evidence / "steps").read_text().splitlines()[:6]
    if [s.split("|")[1] for s in case] != ["init", "search", "begin", "run", "top", "finish"]:
        raise ValueError("missing same-index search supersession")
    if not case[-1].startswith("supersedeTest/5|finish|0|0|stale "):
        raise ValueError("missing stale disposition")
    work.mkdir()
    (work / "steps").write_text("\n".join(case) + "\n")
    shutil.copyfile(evidence / "book.epub", work / "book.epub")
    # A private copy of the root package, policy and reader tests keeps the
    # relative imports intact. No vendor tree is needed or copied.
    for source in sorted(Path(".").glob("*.odin")):
        if not source.name.endswith("_test.odin"):
            shutil.copyfile(source, work / source.name)
    for folder in ("policy", "tests/epub/reader"):
        shutil.copytree(folder, work / folder)
    rel = "jobs.odin"
    src = work / rel
    original = Path(rel).read_bytes()
    before = b"accept := policy.authoritative("
    if original.count(before) != 1 or src.read_bytes() != original:
        raise ValueError("missing unique authority predicate")
    changed = original.replace(before, b"accept := true || policy.authoritative(")
    # Leak only the title. Keep the rejection, slots and read counters correct.
    discard = b"c.discards += 1"
    if original.count(discard) != 1:
        raise ValueError("missing unique stale branch")
    leaked = original.replace(discard, b"""o.titles[j.ticket.index].final = j.result.staged_title
        j.result.staged_title = nil
        c.discards += 1""")
    lines = original.replace(discard, b"publish_lines(o,j.result)\n        c.discards += 1")
    for mode, data in (("baseline", original), ("revoked", changed), ("title", leaked),
                       ("lines", lines), ("restored", original)):
        src.write_bytes(data)
        binary = work.resolve() / mode
        cmd = ["odin", "test", "tests/epub/reader", "-vet", "-warnings-as-errors",
               "-define:EPUB_SERIAL_LIMIT=5", "-define:ODIN_TEST_THREADS=1",
               "-define:ODIN_TEST_NAMES=reader.replay", "-define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true",
               f"-define:EPUB_REPLAY_DIR={work.resolve()}", f"-out:{binary}"]
        result = subprocess.run(cmd, cwd=work, capture_output=True, text=True, timeout=600)
        output = result.stdout + result.stderr
        (work / (mode + ".log")).write_text(f"{cmd!r}\n{output}\nexit {result.returncode}\n")
        if mode in ("revoked", "title", "lines"):
            errors = [s for s in output.splitlines() if "[ERROR]" in s]
            if (result.returncode != 1 or len(errors) != 1
                    or " expected stale " not in errors[0] or "The test failed." not in output
                    or "Compared " in output):
                raise RuntimeError(output[-1800:])
            if mode == "revoked":
                if "supersedeTest/5 finish: got Ready " not in errors[0]:
                    raise RuntimeError(output[-1800:])
            else:
                expected = case[-1].split("|")[-1]
                # Only the selected field may differ. Page 2 contributes bit 4.
                fields = expected.split()
                if fields[-2:] != ["0", "0"] or case[1].split("|")[2] != "2":
                    raise ValueError("unexpected metadata counterexample")
                fields[-1 if mode == "title" else -2] = "4"
                observed = " ".join(fields)
                mismatch = f"supersedeTest/5 finish: got {observed} expected {expected}"
                if not errors[0].lower().endswith(mismatch.lower()):
                    raise RuntimeError(output[-1800:])
        elif (result.returncode != 0 or output.count("Compared 6 states from 1 traces") != 1
              or "The test was successful." not in output):
            raise RuntimeError(output[-1800:])
        if src.read_bytes() != data or Path(rel).read_bytes() != original:
            raise ValueError("unexpected source changes")
        print(mode, "same-index publication control passed", flush=True)


if __name__ == "__main__":
    evidence = Path(sys.argv[1])
    control(evidence / "stale-control", evidence)
