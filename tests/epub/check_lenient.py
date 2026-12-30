"""Generate independent chapter and UTF-8 fixtures, then check the decoder.

Usage: check_lenient.py [WORK_DIR]  (default: bin/raven builds run supplies the directory)
"""

from concurrent.futures import ThreadPoolExecutor
from itertools import chain, product
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import check_modes
import raven_output


TIMEOUT = 1800
TESTS = (
    "lenient_references", "lenient_doctype", "lenient_utf8_parts",
    "lenient_utf8_vectors", "lenient_allocation_failures", "lenient_signed_chapter",
    "lenient_two_doctypes", "lenient_damaged_chapter", "lenient_chapters",
    "lenient_import_and_reopen",
)
MUTATIONS = (
    ("maximal-subpart", "lenient.odin", "return k,false", "return 1,false",
     "lenient_utf8_vectors", "UTF-8 vector"),
    ("optional-plus", "lenient.odin", "if i < len(s) && s[i] == '+' {i += 1}", "",
     "lenient_signed_chapter", "chapter text signed (lenient=true)"),
    ("first-doctype", "chapter_html.odin", "x.lenient && !x.doctype &&", "x.lenient &&",
     "lenient_two_doctypes", "chapter text two-doctypes (lenient=true)"),
    ("strict-default", "book.odin", "o.lenient = options.lenient", "o.lenient = true",
     "lenient_damaged_chapter", "chapter outcome latin1 (lenient=false)"),
)


def write_vectors(fixtures):
    alphabet = bytes.fromhex("41 3C 7F 80 8F 90 9F A0 BF C0 C2 E0 E3 ED F0 F4 F5 FF")
    vectors = chain(*(product(values, repeat=size) for values, size in (
        (range(256), 1), (range(256), 2), (alphabet, 3), (alphabet, 4)
    )))
    with (fixtures / "utf8.bin").open("wb") as out:
        for vector in vectors:
            raw = bytes(vector)
            repaired = raw.decode("utf-8", "replace").encode("utf-8")
            out.write(bytes((len(raw), len(repaired))) + raw + repaired)


def write_books(fixtures):
    pad = b"0" * 40
    nested = b'<!ENTITY lol0 "X">' + b"".join(
        f'<!ENTITY lol{i} "'.encode() + f"&lol{i-1};".encode() * 10 + b'">'
        for i in range(1, 10)
    )
    cases = {
        "decimal": b"<p>&#" + pad + b"65;</p>",
        "hex": b"<p>&#x" + pad + b"41;</p>",
        "upper-hex": b"<p>&#X" + pad + b"41;</p>",
        "signed": b"<p>&#+65;&#x+41;&#X+41; &#-65;&#++65;&#+;&#+x41;</p>",
        "bad-numbers": b"<p>&#+0;&#x110000;&#xD800;&#xFFFE;&#x;&#;&#12a;&#65</p>",
        "one-pass": b"<p>&#+38;lt;</p>",
        "alt": b'<p><img src="x.png" alt="&#+65;"/></p>',
        "subset": b'<!DOCTYPE html [<!ENTITY boom "EXPANDED">]><p>&boom; subset</p>',
        "nested": b"<!DOCTYPE html [" + nested + b"]><p>&lol9;</p>",
        "external": (b'<!DOCTYPE html [<!ENTITY x SYSTEM "never-open.txt">'
                     b'<!ENTITY % p SYSTEM "never-open.dtd">%p;]><p>&x;</p>'),
        "subset-notes": b"""<!DOCTYPE html [<!-- don't ]> --><?p ]>?><!ATTLIST p a CDATA "]>">]><p>x</p>""",
        "known-entity": b'<!DOCTYPE html [<!ENTITY copy "replacement">]><p>&copy;</p>',
        "quoted-doctype": b"""<!dOcTyPe html PUBLIC "a>b" 'c>d'><p>x</p>""",
        "malformed-doctype": b'<!DOCTYPE html [<!ENTITY a "x"><p>y</p>',
        "two-doctypes": b'<!DOCTYPE html><!DOCTYPE html [<!ENTITY a "x">]><p>y</p>',
        "inner-doctype": b'<p><!DOCTYPE html [<!ENTITY a "x">]>y</p>',
        "latin1": b"<p>caf\xe9</p>",
        "partial-utf8": b"<p>\xe3\x81<b>x</b></p>",
        "attribute-utf8": b'<p id="\xff">ok</p>',
        "raw-nul": b"<p>\x00\xff</p>",
        "repair-at-cap": b"<!--" + b"\xff" * 5592400 + b"--><p>x</p>",
        "repair-over-cap": b"<!--" + b"\xff" * 5592401 + b"--><p>x</p>",
    }
    for name, chapter in cases.items():
        with zipfile.ZipFile(fixtures / (name + ".epub"), "w") as book:
            book.writestr("mimetype", b"application/epub+zip")
            book.writestr("META-INF/container.xml",
                          '<container><rootfiles><rootfile full-path="book.opf"/></rootfiles></container>')
            book.writestr("book.opf", '<package><metadata/><manifest><item id="a" href="chapter.xhtml" '
                          'media-type="application/xhtml+xml"/></manifest><spine><itemref idref="a"/></spine></package>')
            compression = zipfile.ZIP_DEFLATED if name.startswith("repair-") else zipfile.ZIP_STORED
            book.writestr("chapter.xhtml", chapter, compression)


def sources():
    return {
        path.relative_to(ROOT): path.read_bytes()
        for folder in (ROOT, ROOT / "policy")
        for path in folder.glob("*.odin")
        if not path.name.endswith("_test.odin") or path.name == "lenient_test.odin"
    }


def stage(work, inputs):
    work.mkdir()
    (work / "policy").mkdir()
    for name, content in inputs.items():
        (work / name).write_bytes(content)


def invoke(log, cwd, command):
    with log.open("x", encoding="utf-8") as out:
        print("$", shlex.join(map(str, command)), file=out, flush=True)
        try:
            result = subprocess.run(command, cwd=cwd, stdout=out, stderr=subprocess.STDOUT,
                                    timeout=TIMEOUT)
        except subprocess.TimeoutExpired:
            print(f"\ntimeout after {TIMEOUT} seconds", file=out)
            raise RuntimeError(f"command timed out; see {log}") from None
        except OSError as error:
            print(f"\ncommand did not start: {error}", file=out)
            raise RuntimeError(f"command did not start; see {log}") from error
        print(f"\nexit {result.returncode}", file=out)
    output = re.sub(r"\x1b\[[0-9;]*m", "", log.read_text(errors="replace"))
    return result.returncode, output


def compile_and_test(work, log, odin, fixtures, mode, names):
    command = [odin, "test", ".", "-vet", f"-o:{mode}", "-keep-executable", "-define:ODIN_TEST_TRACK_MEMORY=true",
               "-define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true", f"-define:EPUB_LENIENT_DIR={fixtures}",
               f"-out:{work / 'tests'}", "--", "-tests:" + ",".join(names)]
    return invoke(log, work, command)


def require_success(result, log):
    status, output = result
    if (status != 0 or f"Finished {len(TESTS)} tests in " not in output
            or "All tests were successful." not in output):
        raise RuntimeError(f"lenient checks failed; see {log}")


def mutate(mutation, work, evidence, inputs, odin, fixtures, mode):
    name, file, before, after, test, diagnostic = mutation
    source = work / name
    stage(source, inputs)
    path = source / file
    original = inputs[Path(file)]
    target = before.encode()
    if original.count(target) != 1:
        raise ValueError(f"expected one mutation site in {file} for {name}")
    path.write_bytes(original.replace(target, after.encode()))
    log = evidence / f"{name}.log"
    try:
        status, output = compile_and_test(source, log, odin, fixtures, mode, (test,))
        if (status <= 0 or "Finished 1 test in " not in output or diagnostic not in output
                or not re.search(rf"(?m)^ - epub\.{test}\s", output)):
            raise RuntimeError(f"{name} did not fail the intended assertion; see {log}")
    finally:
        path.write_bytes(original)


def main():
    work = raven_output.run_dir(sys.argv).resolve(strict=True) / "epub-lenient"
    work.mkdir()
    evidence = Path(tempfile.mkdtemp(prefix="epub-lenient-", dir=raven_output.output_dir())).resolve()
    print(f"Lenient EPUB logs: {evidence}", flush=True)
    fixtures = work / "fixtures"
    fixtures.mkdir()
    write_vectors(fixtures)
    write_books(fixtures)
    odin = subprocess.check_output(["mise", "which", "odin"], cwd=ROOT, text=True,
                                   timeout=TIMEOUT).strip()
    inputs = sources()

    modes = check_modes.modes()
    for mode in modes:
        source = work / mode
        stage(source, inputs)
        log = evidence / f"{mode}.log"
        require_success(compile_and_test(source, log, odin, fixtures, mode, TESTS), log)

    with ThreadPoolExecutor(max_workers=3) as pool:
        pending = [pool.submit(mutate, m, work, evidence, inputs, odin, fixtures, modes[0]) for m in MUTATIONS]
        for job in pending:
            job.result()

    baseline = work / modes[0]
    for name, *_ in MUTATIONS:
        if any((work / name / path).read_bytes() != content for path, content in inputs.items()):
            raise RuntimeError(f"mutation {name} did not restore the staged sources")
    if sources() != inputs:
        raise RuntimeError("EPUB sources changed during the check")
    log = evidence / "restored.log"
    require_success(invoke(log, baseline, [baseline / "tests", "-tests:" + ",".join(TESTS)]), log)


if __name__ == "__main__":
    main()
