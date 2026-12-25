"""Verify the transferable EPUB core against independently produced books.

The producer below writes real stored and deflated EPUBs with Japanese text,
a repeated spine path, NAV and NCX navigation, headings, nested formatting,
images and links. Every expected byte range, line, title and target is
written out here from the book text, never read back from the core.

The same public caller is built twice: against this checkout's root package
and against a scratch copy that holds only the production root and policy
sources, with no vendor directory. Both run in checked builds and, in the release check, speed builds. A
separate minimal Noko-style caller converts each book to ordered text in memory.

The import and closure audits with their seeded negative control live here as
helpers and run from check_packages.py (`mise run verify:packages`).

Usage: check_core.py [WORK_DIR]  (default: RAVEN_RUN_DIR from `raven builds run`)
"""
from pathlib import Path
import os
import re
import shutil
import struct
import subprocess
import sys
import zipfile

sys.path.append(str(Path(__file__).resolve().parents[2] / "scripts"))
import check_modes

ROOT = Path(__file__).resolve().parents[2]
DEPS = ROOT / ".agents/skills/odin-package-design/scripts/deps.py"
CONSUMER = ROOT / "tests/epub/core/consumer"
NOKO = ROOT / "tests/epub/noko"
CONSUMER_IMPORT = 'import e "../../../.."'

# Directories the library must never reach, directly or transitively.
FORBIDDEN = ("vendor", "tests")


def production():
    """Production sources of the library: the root package and policy, no tests."""
    for folder in (ROOT, ROOT / "policy"):
        for path in sorted(folder.glob("*.odin")):
            if not path.name.endswith("_test.odin"):
                yield path


def run_dir(argv):
    """An explicit fresh directory, or the private directory Raven supplies."""
    if len(argv) > 1:
        return Path(argv[1])
    given = os.environ.get("RAVEN_RUN_DIR")
    if not given:
        raise SystemExit("run through `.raven/raven builds run --` or pass a directory")
    return Path(given)


# ---- producer -----------------------------------------------------------

CH1 = ('<h1 id="top">第一章</h1><p>吾輩は<b>猫</b>である。<a href="ch2.xhtml#sec">次へ</a>'
       '<a href="https://example.com/">外部</a><a href="#top">頭</a></p>'
       '<p id="end"><i>名前</i>はまだ無い。<img src="cover.png" alt="表紙"/></p>')
CH2 = ('<h2>第二章</h2><ul><li>一</li><li>二</li></ul><p id="sec">本文<code>x</code></p>'
       '<p><a href="../../escape.xhtml">逃</a><a href="ch1.xhtml#end">戻る</a></p>')
PNG = bytes.fromhex("89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c489")
CONTAINER = ('<?xml version="1.0"?><container><rootfiles><rootfile full-path="本/book.opf" '
             'media-type="application/oebps-package+xml"/></rootfiles></container>')
NAV = ('<nav epub:type="toc"><ol><li><a href="ch1.xhtml#top">壱</a></li><li><a href="ch2.xhtml#sec">弐</a></li>'
       '<li><a href="ch1.xhtml#nope">無</a></li></ol></nav>')
NCX = ('<ncx><navMap>'
       '<navPoint id="a"><navLabel><text>壱</text></navLabel><content src="ch1.xhtml#top"/></navPoint>'
       '<navPoint id="b"><navLabel><text>弐</text></navLabel><content src="ch2.xhtml#sec"/></navPoint>'
       '<navPoint id="c"><navLabel><text>無</text></navLabel><content src="ch1.xhtml#nope"/></navPoint>'
       '</navMap></ncx>')


def opf(kind, spine="ch1 ch2 ch1"):
    items = ('<item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>'
             '<item id="ch2" href="ch2.xhtml" media-type="application/xhtml+xml"/>'
             '<item id="cover" href="cover.png" media-type="image/png"/>')
    toc = ""
    if kind == "nav":
        items += '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>'
    else:
        items += '<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>'
        toc = ' toc="ncx"'
    refs = "".join(f'<itemref idref="{i}"/>' for i in spine.split())
    return f'<package version="3.0"><manifest>{items}</manifest><spine{toc}>{refs}</spine></package>'


def make_epub(path, kind="nav", compression=zipfile.ZIP_DEFLATED, container=CONTAINER, package=None,
              chapters=(CH1, CH2)):
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("mimetype", b"application/epub+zip", zipfile.ZIP_STORED)
        z.writestr("META-INF/container.xml", container, compression)
        z.writestr("本/book.opf", package if package is not None else opf(kind), compression)
        z.writestr("本/ch1.xhtml", chapters[0], compression)
        z.writestr("本/ch2.xhtml", chapters[1], compression)
        z.writestr("本/cover.png", PNG, zipfile.ZIP_STORED)
        z.writestr("本/nav.xhtml" if kind == "nav" else "本/toc.ncx", NAV if kind == "nav" else NCX, compression)
    return path


# ---- independent expectations ------------------------------------------

def esc(s):
    return s.replace("\\", "\\\\").replace("\n", "\\n")


def locate(text, parts):
    """Byte ranges of consecutive substrings, searched in document order."""
    data, at, out = text.encode(), 0, []
    for sub, *rest in parts:
        raw = sub.encode()
        start = data.index(raw, at)
        out.append((start, start + len(raw), *rest))
        at = start + len(raw)
    return out


def section(i, title, text, spans, blocks, links):
    lines = [f"SEC {i}|{esc(title)}|{esc(text)}"]
    for a, b, flags, role in locate(text, spans):
        lines.append(f"SPAN {i}|{a}|{b}|{flags}|{role}")
    for line, heading, pre in blocks:
        lines.append(f"BLK {i}|{line}|{heading}|{str(pre).lower()}")
    for n, (a, b, target) in enumerate(locate(text, [(s, t) for s, t in links])):
        if target is None:
            lines.append(f"LNK {i}|{n}|{a}|{b}|inert")
        else:
            index, fragment, href = target
            lines.append(f"LNK {i}|{n}|{a}|{b}|active|{index}|{esc(fragment)}|{esc(href)}")
    return lines


T1 = "第一章\n\n吾輩は猫である。次へ外部頭\n\n名前はまだ無い。[Image: 表紙]"
T2 = "第二章\n\n• 一\n• 二\n\n本文x\n\n逃戻る"
ONE_SPANS = [("第一章", "b----", "Heading_Major"), ("猫", "b----", "None"), ("次へ", "----l", "Link"),
             ("外部", "----l", "Link"), ("頭", "----l", "Link"), ("名前", "-i---", "None"),
             ("[Image: 表紙]", "-i---", "Image_Fallback")]


def one(i):
    # A repeated spine path keeps its own occurrence index for "#top".
    return section(i, "第一章", T1, ONE_SPANS, [(0, 1, False)],
                   [("次へ", (1, "sec", "ch2.xhtml#sec")), ("外部", None), ("頭", (i, "top", "#top"))])


def two(i):
    return section(i, "第二章", T2,
                   [("第二章", "b----", "Heading_Major"), ("•", "-----", "List_Marker"),
                    ("•", "-----", "List_Marker"), ("x", "---c-", "Code"), ("逃", "----l", "Link"),
                    ("戻る", "----l", "Link")],
                   [(0, 2, False)],
                   [("逃", None), ("戻る", (0, "end", "ch1.xhtml#end"))])


def expected_dump():
    cold = ["TOC0 0|0|壱|top|none", "TOC0 1|1|弐|sec|none", "TOC0 2|0|無|nope|none"]
    warm = ["TOC1 0|0|壱|top|line 0", "TOC1 1|1|弐|sec|line 5", "TOC1 2|0|無|nope|none"]
    sections = [*one(0), *two(1), *one(2)]
    pages = [f"PAGE 0|本/ch1.xhtml|第一章|{esc(T1)}", f"PAGE 1|本/ch2.xhtml|第二章|{esc(T2)}",
             f"PAGE 2|本/ch1.xhtml|第一章|{esc(T1)}"]
    rows = [r.replace("TOC1", "IROW") for r in warm]
    return "\n".join(["COUNT 3 3", *cold, *sections, *warm, "IMPORT_SAME_TEXT true", *pages, *rows,
                      "INDEXED_SAME_TEXT true"]) + "\n"


# ---- import audit -------------------------------------------------------

IMPORT = re.compile(r'^\s*import\s+(?:[A-Za-z_][A-Za-z_0-9]*\s+)?"([^"]+)"', re.M)


def import_violations(name, text):
    """Core sources use Odin packages only, platform IO only in *_darwin files."""
    bad = []
    for target in IMPORT.findall(text):
        platform = target.startswith("core:sys/") or target == "core:os"
        if target == "policy" or (target.startswith(("core:", "base:")) and not platform):
            continue
        if platform and name.endswith("_darwin.odin"):
            continue
        bad.append(target)
    return bad


FOREIGN = re.compile(r"\bforeign\b")


def scan_tree():
    """Every production file counts, whatever its build tag, except tests."""
    seen = 0
    for path in production():
        seen += 1
        text = path.read_text()
        bad = import_violations(path.name, text)
        if bad:
            raise ValueError(f"{path.relative_to(ROOT)} imports {bad}")
        if FOREIGN.search(text):
            raise ValueError(f"{path.relative_to(ROOT)} declares foreign code")
    if seen < 30:
        raise ValueError(f"import scan saw only {seen} production files")
    # Seeded controls: the scanner must reject these, including under a foreign tag.
    for name, text in (("a.odin", 'package x\nimport "../../vendor/other/rich"\n'),
                       ("b.odin", '#+build windows\npackage x\nimport r "../policy2"\n'),
                       ("c.odin", 'package x\nimport "core:os"\n'),
                       ("d.odin", 'package x\nimport "vendor:other"\n')):
        if not import_violations(name, text):
            raise ValueError(f"import scanner accepted {name}")
    if import_violations("e_darwin.odin", 'package x\nimport p "core:sys/posix"\nimport "policy"\n'):
        raise ValueError("import scanner rejected the permitted platform file")
    print(f"Scanned {seen} production files: Odin standard packages only, no foreign declarations")


def run(cmd, cwd=ROOT, **kw):
    return subprocess.run([str(c) for c in cmd], cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True, timeout=900, **kw)


def deps(entry, *rules, cwd=None):
    cmd = [sys.executable, "-B", DEPS, entry]
    for flag, dirs in rules:
        for d in dirs:
            cmd += [flag, d]
    return run(cmd, cwd=cwd) if cwd else run(cmd)


def exact_dirs(label, done, expected):
    """deps.py lists every local compiler directory. Requiring the root alone
    matches any consumer below it, so compare the whole set."""
    if done.returncode:
        raise ValueError(f"{label} closure audit failed:\n" + done.stdout)
    got = sorted(done.stdout.split())
    if got != sorted(expected):
        raise ValueError(f"{label} compiler directories {got}, expected {sorted(expected)}")


def audit_real_tree(work):
    scan_tree()
    # The root and policy are the only local directories production reaches.
    # Vendor, tests and fixtures are excluded and no test source may compile in.
    entries = (("root", ".", [".", "policy"], FORBIDDEN),
               ("policy", "policy", ["policy"], FORBIDDEN),
               ("plain consumer", "tests/epub/core/consumer",
                [".", "policy", "tests/epub/core/consumer"], FORBIDDEN[:1]),
               ("noko caller", "tests/epub/noko", [".", "policy", "tests/epub/noko"], FORBIDDEN[:1]))
    for label, entry, expected, forbidden in entries:
        done = deps(entry, ("--forbid", forbidden), ("--forbid-tests-under", (".",)))
        (work / f"deps-{label.replace(' ', '-')}.log").write_text(done.stdout)
        exact_dirs(label, done, expected)
    print("Compiler closure: root reaches only policy, consumers add only themselves")


# ---- isolated build -----------------------------------------------------

def stage(base, seeded):
    """Copy only production core sources next to the consumer, in scratch."""
    src = base / "src"
    for path in production():
        dest = src / "epub" / path.relative_to(ROOT)
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(path, dest)
    (base / "consumer").mkdir(parents=True)
    text = (CONSUMER / "main.odin").read_text()
    if text.count(CONSUMER_IMPORT) != 1:
        raise ValueError("expected exactly one root import in the plain consumer")
    (base / "consumer/main.odin").write_text(text.replace(CONSUMER_IMPORT, 'import e "../src/epub"'))
    # A compiling package that stands for any forbidden dependency.
    (src / "banned/forbidden").mkdir(parents=True)
    (src / "banned/forbidden/forbidden.odin").write_text("package forbidden\n\nMarker :: 1\n")
    if seeded:
        (src / "hop").mkdir()
        (src / "hop/hop.odin").write_text('package hop\n\nimport _ "../banned/forbidden"\n')
        (src / "epub/seed_hop.odin").write_text('package epub\n\nimport _ "../hop"\n')
    return base


def rel(path):
    return path.relative_to(ROOT) if path.is_absolute() and path.is_relative_to(ROOT) else path


def isolated_audit(base):
    # deps.py insists on real paths under its working directory, and .raven is a
    # symlink to external scratch, so audit from inside the staged tree itself.
    src, entry = Path("src"), Path("consumer")
    return deps(entry, ("--require", (src / "epub", src / "epub/policy")), ("--forbid", (src / "banned/forbidden",)),
                ("--forbid-tests-under", (src,)), cwd=(ROOT / base).resolve())


def seeded_controls(work):
    clean = stage(work / "clean", False)
    done = isolated_audit(clean)
    (work / "isolated-clean.log").write_text(done.stdout)
    if done.returncode:
        raise ValueError("clean isolated closure rejected:\n" + done.stdout)
    if sorted(done.stdout.split()) != ["consumer", "src/epub", "src/epub/policy"]:
        raise ValueError("unexpected isolated compiler directories:\n" + done.stdout)
    seeded = stage(work / "seeded", True)
    check = run(["odin", "check", rel(seeded / "consumer"), "-vet", "-warnings-as-errors"])
    if check.returncode:
        raise ValueError("seeded forbidden import must compile on its own:\n" + check.stdout)
    done = isolated_audit(seeded)
    (work / "isolated-seeded.log").write_text(done.stdout)
    named = "forbidden src/banned/forbidden"
    if done.returncode == 0 or named not in done.stdout.splitlines():
        raise ValueError("seeded transitive import was not rejected by name:\n" + done.stdout)
    fresh = stage(work / "again", False)
    done = isolated_audit(fresh)
    if done.returncode:
        raise ValueError("clean sources rejected after the seeded run:\n" + done.stdout)
    print("Seeded negative control rejected the transitive import by name, clean sources pass again")
    return clean


def build(package, mode, work, name):
    exe = work / f"{name}-{mode}"
    flag = "-debug" if mode == "checked" else "-o:speed"
    done = run(["odin", "build", rel(package), "-vet", "-warnings-as-errors", flag, f"-out:{exe}"])
    (work / f"build-{name}-{mode}.log").write_text(done.stdout)
    if done.returncode:
        raise ValueError(f"{name} {mode} build failed:\n{done.stdout}")
    return exe


# ---- bad bytes ----------------------------------------------------------

def flip_crc(data, name):
    """Corrupt the stored CRC-32 of one member in both its local and central headers."""
    raw = name.encode()
    out = bytearray(data)
    local = data.index(b"PK\x03\x04")
    while True:
        n, m = struct.unpack_from("<HH", data, local + 26)
        if data[local + 30:local + 30 + n] == raw:
            out[local + 14] ^= 0xFF
            break
        local = data.index(b"PK\x03\x04", local + 4)
    central = data.index(b"PK\x01\x02")
    while True:
        n = struct.unpack_from("<H", data, central + 28)[0]
        if data[central + 46:central + 46 + n] == raw:
            out[central + 16] ^= 0xFF
            return bytes(out)
        central = data.index(b"PK\x01\x02", central + 4)


def bad_cases(work):
    good = make_epub(work / "good.epub").read_bytes()
    cases = {
        "truncated": good[:len(good) // 2],
        "not-a-zip": b"definitely not an archive" * 8,
        "empty": b"",
        "bad-crc": flip_crc(good, "本/ch1.xhtml"),
        "no-container": make_epub(work / "t1.epub", container="<container/>").read_bytes(),
        "invalid-opf": make_epub(work / "t2.epub", package="<package><manifest></package").read_bytes(),
    }
    return cases


def check_bad(exe, work, mode):
    for name, data in bad_cases(work).items():
        path = work / f"bad-{name}.epub"
        path.write_bytes(data)
        done = run([exe, "--bad", path])
        if done.returncode:
            raise ValueError(f"{mode} {name}: consumer exit {done.returncode}\n{done.stdout}")
        lines = done.stdout.splitlines()
        if name == "bad-crc":
            ok = any(l.startswith("ERR Corrupt|") for l in lines) or any(l.startswith("FAIL 0|Corrupt|") for l in lines)
        else:
            ok = bool(lines) and lines[0].startswith("ERR ") and not lines[0].startswith("ERR None") \
                 and lines[0].endswith("|true")
        if name == "truncated" and not (lines and lines[0].split("|")[0] in ("ERR Corrupt", "ERR Unsupported")):
            ok = False
        if not ok:
            raise ValueError(f"{mode} {name}: untyped or accepted bad input:\n{done.stdout}")
        # No section text may leak from a rejected archive.
        if "SEC " in done.stdout and name != "bad-crc":
            raise ValueError(f"{mode} {name}: produced sections\n{done.stdout}")
    print(f"{mode}: {len(bad_cases(work))} bad inputs gave typed causes and no sections")


def check_books(exe, work, mode):
    expected = expected_dump()
    books = {"nav-deflated": make_epub(work / "nav-deflated.epub"),
             "nav-stored": make_epub(work / "nav-stored.epub", compression=zipfile.ZIP_STORED),
             "ncx-deflated": make_epub(work / "ncx-deflated.epub", kind="ncx"),
             "ncx-stored": make_epub(work / "ncx-stored.epub", kind="ncx", compression=zipfile.ZIP_STORED)}
    for name, path in books.items():
        done = run([exe, path])
        (work / f"{mode}-{name}.log").write_text(done.stdout)
        if done.returncode or done.stdout != expected:
            got = done.stdout.splitlines()
            want = expected.splitlines()
            diff = next((f"line {i}: got {g!r} want {w!r}" for i, (g, w) in enumerate(zip(got, want)) if g != w),
                        f"lengths {len(got)} vs {len(want)}")
            raise ValueError(f"{mode} {name}: exit {done.returncode}, {diff}")
    print(f"{mode}: 4 real books match independent bytes, ranges, lines and targets")
    done = run([exe, "--oom", books["nav-deflated"]])
    (work / f"{mode}-oom.log").write_text(done.stdout)
    if done.returncode or "OOM sweep:" not in done.stdout:
        raise ValueError(f"{mode} allocation failure sweep:\n{done.stdout}")
    print(f"{mode}: {done.stdout.strip()}")


EXPECTED_STALE = """acquire|Ready|None
view|None|第一章
acquire-occupied|Rejected|Invalid
request-range|Rejected|Invalid
destroy-open|Busy
close|None
acquire-closed|Rejected|Closed
request-closed|Rejected|Closed
destroy-pinned|Busy
view-copy|Invalid
release-copy|Invalid
release|None
view-released|Invalid
release-twice|Invalid
destroy|None
close-destroyed|Invalid
acquire-destroyed|Rejected|Invalid
view-after-destroy|Invalid
LEAKS 0
"""


def check_stale(exe, work, mode):
    """Ownership: copied, released, closed and destroyed handles are refused and nothing leaks."""
    path = make_epub(work / "stale.epub")
    done = run([exe, "--stale", path])
    (work / f"{mode}-stale.log").write_text(done.stdout)
    if done.returncode or done.stdout != EXPECTED_STALE:
        got, want = done.stdout.splitlines(), EXPECTED_STALE.splitlines()
        diff = next((f"got {g!r} want {w!r}" for g, w in zip(got, want) if g != w), f"lengths {len(got)} vs {len(want)}")
        raise ValueError(f"{mode} stale/close protocol: exit {done.returncode}, {diff}")
    print(f"{mode}: stale, closed and destroyed handles refused with typed causes, no leaks")


def check_limits(exe, work, mode):
    """An oversize anchor id fails only that chapter with Limit; over-deep nesting is tolerated, not failed."""
    big = f'<p id="{"a" * 3000}">深</p>'
    done = run([exe, "--demand", make_epub(work / "bigid.epub", chapters=(CH1, big))])
    (work / f"{mode}-bigid.log").write_text(done.stdout)
    lines = done.stdout.splitlines()
    fails = [l for l in lines if l.startswith("FAIL ")]
    if done.returncode or not fails or not all(l.startswith("FAIL 1|Limit|") for l in fails):
        raise ValueError(f"{mode} oversize id was not a typed Limit failure of chapter 1:\n{done.stdout}")
    if not any(l.startswith("SEC 0|第一章|") for l in lines):
        raise ValueError(f"{mode} the failing chapter must not take chapter 0 with it:\n{done.stdout}")
    # Nesting past the element stack keeps its text (counted excess frames), as the retained parser does.
    deep = "<div>" * 120 + "深" + "</div>" * 120
    done = run([exe, "--demand", make_epub(work / "deep.epub", chapters=(CH1, deep))])
    (work / f"{mode}-deep.log").write_text(done.stdout)
    if done.returncode or "FAIL " in done.stdout or "SEC 1|" not in done.stdout or "深" not in done.stdout:
        raise ValueError(f"{mode} over-deep nesting must keep its text:\n{done.stdout}")
    print(f"{mode}: oversize id fails one chapter with Limit, over-deep nesting keeps its text")


def check_noko(exe, work, mode):
    """The documented in-memory caller yields ordered Japanese text and no archive paths on disk."""
    expected = [l for l in expected_dump().splitlines() if l.startswith("PAGE ")]
    before = sorted(p.name for p in work.iterdir())
    for kind, compression in (("nav", zipfile.ZIP_DEFLATED), ("ncx", zipfile.ZIP_STORED)):
        book = make_epub(work / f"noko-{kind}.epub", kind=kind, compression=compression)
        done = run([exe, book], cwd=work)
        if done.returncode or done.stdout.splitlines() != expected:
            raise ValueError(f"{mode} noko {kind}: exit {done.returncode}\n{done.stdout}")
    bad = work / "noko-bad.epub"
    bad.write_bytes(b"not an archive")
    if run([exe, bad], cwd=work).returncode != 1:
        raise ValueError(f"{mode} noko caller accepted a bad archive")
    created = {p.name for p in work.iterdir()} - set(before)
    if created - {"noko-nav.epub", "noko-ncx.epub", "noko-bad.epub"}:
        raise ValueError(f"{mode} noko caller wrote files: {sorted(created)}")
    print(f"{mode}: in-memory caller read T1,T2,T1 Japanese pages in spine order, wrote nothing")


def main(work):
    import cover_books
    work.mkdir(parents=True, exist_ok=True)
    clean = stage(work / "copy", False)
    for mode in check_modes.select("checked", "speed"):
        built = {"checkout": build(CONSUMER, mode, work, "checkout"),
                 "vendor-free": build(clean / "consumer", mode, work, "isolated")}
        for target, exe in built.items():
            label = f"{target} {mode}"
            check_books(exe, work, label)
            check_bad(exe, work, label)
            check_stale(exe, work, label)
            check_limits(exe, work, label)
            # The byte-limit archives expand to over 100 MiB, so only the checkout build runs them.
            cover_books.check(exe, work, label, target == "checkout")
        check_noko(build(NOKO, mode, work, "noko"), work, mode)
    print("EPUB core verified")


if __name__ == "__main__":
    main(run_dir(sys.argv) / "core")
