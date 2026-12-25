"""Real EPUB archives for the public cover visit, with independent expectations.

Every archive is written by Python's zipfile with stored and deflated members,
Unicode and escaped paths. Every expected offer (position, archive key, length,
byte sum and first bytes) is derived here from the bytes written, never read back
from the reader. The offer order of each book is written out by hand from the
documented tiers: legacy metadata target, cover-image property, other images.

Used by check_core.py against the plain consumer built from this checkout and from
a vendor-free copy, in checked builds and, in the release check, speed builds.
"""
import re
import zipfile

import check_core as core

STORED, DEFLATED = zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED
MIB = 1 << 20
PNG = b"\x89PNG\r\n\x1a\n"
GIF = b"GIF89a" + b"legacy-gif-" * 30
JPG = b"\xff\xd8\xff\xe0" + "表紙".encode() * 20
PNG_A = PNG + b"image-a-" * 25
PNG_B = PNG + b"image-b-" * 25
PNG_H = PNG + b"image-hint-" * 25
PNG_L = PNG + b"image-legacy-" * 25
PNG_N = PNG + b"image-near-" * 25
PNG_U = PNG + b"image-upper-" * 25
PNG_X = PNG + b"image-bare-" * 25
WEBP = b"RIFF\x20\x00\x00\x00WEBPVP8 " + b"w" * 40
LIAR = b"<html>not a png</html>"

DONE, ABSENT = "Done|None|None", "Absent|None|None"
CORRUPT, LIMIT = "Failed|Corrupt|Asset", "Failed|Limit|Asset"
CANCELLED = "Abandoned|Cancelled|Visit"


def write_book(path, items, meta, files, patch=None):
    """items are (id, href, media-type or None, properties). files map names to (bytes, method)."""
    manifest = "".join(
        f'<item id="{i}" href="{h}"' + (f' media-type="{m}"' if m is not None else "") +
        (f' properties="{p}"' if p else "") + "/>" for i, h, m, p in items)
    package = ('<package version="3.0"><metadata>' + meta + '</metadata><manifest>'
               '<item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>'
               '<item id="c2" href="ch2.xhtml" media-type="application/xhtml+xml"/>'
               '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>' +
               manifest + '</manifest><spine><itemref idref="c1"/><itemref idref="c2"/></spine></package>')
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("mimetype", b"application/epub+zip", STORED)
        z.writestr("META-INF/container.xml", core.CONTAINER, DEFLATED)
        z.writestr("本/book.opf", package, DEFLATED)
        z.writestr("本/ch1.xhtml", core.CH1, DEFLATED)
        z.writestr("本/ch2.xhtml", core.CH2, DEFLATED)
        z.writestr("本/nav.xhtml", core.NAV, DEFLATED)
        for name, (data, method) in files.items():
            z.writestr(name, data, method)
    if patch:
        path.write_bytes(patch(path.read_bytes(), path))
    return path


def expected(path, names, result, sizes=None):
    """Offer lines from the archive's own header offsets and the bytes written."""
    lines = []
    with zipfile.ZipFile(path) as z:
        for i, name in enumerate(names):
            key = z.getinfo(name).header_offset + 1
            if sizes:
                length, total, head = sizes[name]
            else:
                data = z.read(name)
                length, total, head = len(data), sum(data), data[:4].hex()
            lines.append(f"OFFER {i}|{key}|{length}|{total}|{head}")
    return "\n".join(lines + ["RESULT " + result]) + "\n"


def flip_payload(name):
    def patch(data, path):
        with zipfile.ZipFile(path) as z:
            info = z.getinfo(name)
            start = info.header_offset + 30 + len(info.filename.encode()) + len(info.extra)
            middle = start + info.compress_size // 2
        out = bytearray(data)
        out[middle] ^= 0xFF
        return bytes(out)
    return patch


def corrupt_crc(name):
    return lambda data, _path: core.flip_crc(data, name)


def books(work):
    p = "本/images/"
    ordinary = [
        ("img-a", "images/a%20b.png", "image/png", ""),
        ("hint", "images/%E8%A1%A8%E7%B4%99.jpg", "text/plain", "cover-image"),
        ("alias", "images/表紙.jpg", "image/jpeg", ""),
        ("legacy", "./images/../images/legacy.gif", None, ""),
        ("gone", "images/gone.png", "image/png", ""),
        ("escape", "../../escape.png", "image/png", ""),
        ("liar", "images/liar.png", "image/png", ""),
        ("web", "images/w.webp", "IMAGE/WEBP", ""),
        ("vec", "images/vector.svg", "image/svg+xml", ""),
        ("notes", "notes.txt", "text/plain", ""),
    ]
    files = {
        p + "legacy.gif": (GIF, STORED), p + "表紙.jpg": (JPG, DEFLATED), p + "a b.png": (PNG_A, DEFLATED),
        p + "liar.png": (LIAR, STORED), p + "w.webp": (WEBP, STORED),
        p + "vector.svg": (b"<svg/>" * 10, DEFLATED), "本/notes.txt": (b"notes", STORED),
    }
    meta = '<meta name="cover" content="  "/><meta name="Cover" content=" legacy "/>'
    clean_files = {k: v for k, v in files.items() if "liar" not in k}
    order = [p + "legacy.gif", p + "表紙.jpg", p + "a b.png", p + "w.webp"]
    ordinary_book = write_book(work / "cover-ordinary.epub", ordinary, meta, files)
    clean_book = write_book(work / "cover-clean.epub", [i for i in ordinary if i[0] != "liar"], meta, clean_files)
    none_book = write_book(
        work / "cover-none.epub",
        [("notes", "notes.txt", "text/plain", ""), ("bin", "readme", "application/octet-stream", ""),
         ("svg", "v.svg", "image/svg+xml", "")],
        '<meta name="cover" content="absent"/>',
        {"本/cover.png": (PNG_A, STORED), "本/images/cover.jpg": (JPG, STORED), "本/v.svg": (b"<svg/>", STORED)})
    q = "本/i/"
    tiers = write_book(
        work / "cover-tiers.epub",
        [("t3b", "i/b.png", "image/png", ""), ("t3a", "i/a.png", " image/PNG ", ""),
         ("t2", "i/hint.png", "text/plain", "foo \t COVER-IMAGE"), ("t1", "i/legacy.png", None, ""),
         ("near", "i/near.png", "image/png", "cover-images"), ("bare", "i/bare.png", "image/", ""),
         ("T3", "i/upper.png", "image/png", "")],
        '<meta name="creator" content="t1"/><meta name=" COVER " content=" "/>'
        '<meta name="CoVeR" content=" t1 "/><meta name="cover" content="t3a"/>',
        {q + "b.png": (PNG_B, STORED), q + "a.png": (PNG_A, DEFLATED), q + "hint.png": (PNG_H, DEFLATED),
         q + "legacy.png": (PNG_L, STORED), q + "near.png": (PNG_N, DEFLATED), q + "bare.png": (PNG_X, STORED),
         q + "upper.png": (PNG_U, DEFLATED)})
    tier_order = [q + n for n in ("legacy.png", "hint.png", "b.png", "a.png", "near.png", "upper.png")]
    hints = [("t3b", "i/b.png", "image/png", ""), ("hint", "i/hint.png", "text/plain", "cover-image")]
    hint_files = {q + "b.png": (PNG_B, STORED), q + "hint.png": (PNG_H, DEFLATED)}
    # A legacy target that names no item never promotes a later metadata element.
    missing = write_book(work / "cover-missing-target.epub", hints,
                         '<meta name="cover" content="Missing"/><meta name="cover" content="t3b"/>', hint_files)
    cased = write_book(work / "cover-cased-target.epub", hints,
                       '<meta name="cover" content="T3B"/>', hint_files)
    hint_order = [q + "hint.png", q + "b.png"]
    mixed = [("legacy", "i/legacy.gif", None, ""), ("hint", "i/hint.jpg", "image/jpeg", "cover-image"),
             ("img", "i/img.png", "image/png", "")]
    mixed_meta = '<meta name="cover" content="legacy"/>'
    mixed_files = {q + "legacy.gif": (GIF, STORED), q + "hint.jpg": (JPG, DEFLATED), q + "img.png": (PNG_A, DEFLATED)}
    bad_crc = write_book(work / "cover-bad-crc.epub", mixed, mixed_meta, mixed_files, corrupt_crc(q + "legacy.gif"))
    empty = write_book(work / "cover-empty.epub",
                       [("legacy", "i/empty.png", None, ""), ("img", "i/img.png", "image/png", "")], mixed_meta,
                       {q + "empty.png": (b"", STORED), q + "img.png": (PNG_A, DEFLATED)})
    bad_deflate = write_book(work / "cover-bad-deflate.epub", mixed[1:], '', {q + "hint.jpg": (JPG * 50, DEFLATED),
                             q + "img.png": (PNG_A, DEFLATED)}, flip_payload(q + "hint.jpg"))
    return {"ordinary": ordinary_book, "clean": clean_book, "none": none_book, "tiers": tiers, "missing": missing,
            "cased": cased, "bad_crc": bad_crc, "empty": empty, "bad_deflate": bad_deflate}, {
        "order": order, "tier_order": tier_order, "hint_order": hint_order, "q": q}


def big(work):
    """Archives at the per-item and total byte limits. Deflated zeros stay small on disk."""
    q = "本/i/"
    sig = (PNG[:4].hex(), sum(PNG))

    def png(n):
        return PNG + bytes(n - len(PNG))

    def sized(path, sizes):
        items = [(f"s{k}", f"i/s{k}.png", "image/png", "") for k in range(len(sizes))]
        files = {f"{q}s{k}.png": (png(n), DEFLATED) for k, n in enumerate(sizes)}
        return write_book(path, items, "", files)

    exact = [16 * MIB, 16 * MIB, 16 * MIB, 15 * MIB, MIB]
    cases = {
        "item-exact": (sized(work / "cover-item-exact.epub", [16 * MIB]), "a", [16 * MIB], DONE),
        "item-over": (sized(work / "cover-item-over.epub", [16 * MIB + 1]), "a", [], LIMIT),
        "total-exact": (sized(work / "cover-total-exact.epub", exact), "", exact, ABSENT),
        "total-over": (sized(work / "cover-total-over.epub", exact[:4] + [MIB + 1]), "", exact[:4], LIMIT),
    }
    # Four damaged 16 MiB members still pay their whole debit. The good one then cannot load.
    items = [(f"d{k}", f"i/d{k}.png", "image/png", "") for k in range(4)] + [("g", "i/g.png", "image/png", "")]
    files = {f"{q}d{k}.png": (bytes(16 * MIB), DEFLATED) for k in range(4)}
    files[q + "g.png"] = (PNG_A, DEFLATED)
    cases["damage-debit"] = (write_book(work / "cover-damage-debit.epub", items, "", files), "", [], LIMIT)
    return cases, sig


def check(exe, work, label, large):
    books_, facts = books(work)
    q, order = facts["q"], facts["order"]
    clean_run = lambda book, script: core.run([exe, "--cover", books_[book], script])

    def need(case, done, want):
        if done.returncode or done.stdout != want + "STABLE true\nLEAKS 0\n":
            got, expect = done.stdout.splitlines(), (want + "STABLE true\nLEAKS 0\n").splitlines()
            diff = next((f"got {g!r} want {w!r}" for g, w in zip(got, expect) if g != w), f"lengths {len(got)} vs {len(expect)}")
            raise ValueError(f"{label} cover {case}: exit {done.returncode}, {diff}")

    # Ordinary books: stored and deflated images, Unicode and escaped paths, duplicates,
    # missing, unsafe, unsupported and mislabeled members, interruption and acceptance.
    for script, count, result in (("", 4, CORRUPT), ("dda", 3, DONE), ("dc", 2, CANCELLED), ("a", 1, DONE),
                                  ("c", 1, CANCELLED)):
        need(f"ordinary {script!r}", clean_run("ordinary", script), expected(books_["ordinary"], order[:count], result))
    for script, count, result in (("", 4, ABSENT), ("ddd", 4, ABSENT), ("ddda", 4, DONE)):
        need(f"clean {script!r}", clean_run("clean", script), expected(books_["clean"], order[:count], result))
    need("none", clean_run("none", ""), expected(books_["none"], [], ABSENT))
    need("tiers", clean_run("tiers", ""), expected(books_["tiers"], facts["tier_order"], ABSENT))
    need("tiers accept", clean_run("tiers", "ddddda"), expected(books_["tiers"], facts["tier_order"][:6], DONE))
    for name in ("missing", "cased"):
        need(name, clean_run(name, ""), expected(books_[name], facts["hint_order"], ABSENT))
    # Damage is remembered, never offered, and a later offer decides.
    img, hint = q + "img.png", q + "hint.jpg"
    need("bad crc", clean_run("bad_crc", ""), expected(books_["bad_crc"], [hint, img], CORRUPT))
    need("bad crc accepted", clean_run("bad_crc", "a"), expected(books_["bad_crc"], [hint], DONE))
    need("empty", clean_run("empty", ""), expected(books_["empty"], [img], CORRUPT))
    need("empty accepted", clean_run("empty", "a"), expected(books_["empty"], [img], DONE))
    need("bad deflate", clean_run("bad_deflate", ""), expected(books_["bad_deflate"], [img], CORRUPT))
    need("bad deflate accepted", clean_run("bad_deflate", "a"), expected(books_["bad_deflate"], [img], DONE))

    guard = core.run([exe, "--cover-guard", books_["clean"]])
    want = """nested|Rejected|Busy
close|Busy
destroy|Busy
request|Rejected|Busy
request-toc|Rejected|Busy
retry|Rejected|Busy
refresh|Rejected|Busy
cancel|Rejected|Busy
begin|Rejected|Busy
finish|Rejected|Busy
abandon|Rejected|Busy
acquire|Rejected|Busy
release|Busy
take-jump|Rejected|Busy
import|Busy|true
rasters|0
view|None|第一章
worker-run|Completed|None
visit|Absent|None|None
after-view|None|第一章
after-finish|Ready
after-release|None
after-close|None
after-destroy|None
LEAKS 0
"""
    if guard.returncode or guard.stdout != want:
        got = guard.stdout.splitlines()
        diff = next((f"got {g!r} want {w!r}" for g, w in zip(got, want.splitlines()) if g != w), "length")
        raise ValueError(f"{label} cover reentry and lease protocol: exit {guard.returncode}, {diff}")
    states = core.run([exe, "--cover-state", books_["clean"]])
    want = """nil-book|Rejected|Invalid
zero-book|Rejected|Invalid
nil-visitor|Rejected|Invalid
copied|Rejected|Invalid
fresh|Done|None
closed|Rejected|Closed
destroyed|Rejected|Invalid
"""
    if states.returncode or states.stdout != want:
        raise ValueError(f"{label} cover handle states:\n{states.stdout}")
    for book, script in (("ordinary", "dd"), ("clean", "")):
        sweep = core.run([exe, "--cover-oom", books_[book], script])
        if sweep.returncode or not re.fullmatch(r"COVER OOM sweep: [1-9]\d* refused limits then success without leaks\n",
                                                sweep.stdout):
            raise ValueError(f"{label} cover allocation failure sweep {book}:\n{sweep.stdout}")
    print(f"{label}: cover books, reentry, handle and allocation probes matched independent keys, bytes, order and outcomes")
    if not large:
        return
    cases, (head, total) = big(work)
    for name, (path, script, sizes, result) in cases.items():
        names = [f"{q}s{k}.png" for k in range(len(sizes))]
        sizes_by_name = {n: (size, total, head) for n, size in zip(names, sizes)}
        want = expected(path, names, result, sizes_by_name) + "LEAKS 0\n"
        done = core.run([exe, "--cover-once", path, script])
        if done.returncode or done.stdout != want:
            raise ValueError(f"{label} cover limit {name}: exit {done.returncode}\n{done.stdout[-600:]}")
    print(f"{label}: cover limits at exact and one-over sizes, cumulative debits without refunds")
