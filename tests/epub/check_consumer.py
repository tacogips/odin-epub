"""Build a headless public consumer and check its actual input and native closure."""
from pathlib import Path
import hashlib
import struct
import subprocess
import sys
import zipfile


def fixture(path, chapters=9):
    with zipfile.ZipFile(path, "x", compression=zipfile.ZIP_DEFLATED) as z:
        z.writestr("META-INF/container.xml", '<container><rootfile full-path="本/manifest.opf"/></container>')
        items = "".join(f'<item id="p{i}" href="{i}.xhtml"/>' for i in range(chapters))
        spine = "".join(f'<itemref idref="p{i}"/>' for i in range(chapters))
        z.writestr("本/manifest.opf", f'<package><manifest>{items}<item id="n" href="nav" properties="nav"/>'
                   f'</manifest><spine>{spine}</spine></package>')
        nav = "".join(f'<li><a href="{i}.xhtml#here">目次{i}</a></li>' for i in range(chapters))
        z.writestr("本/nav", f'<nav type="toc"><ol>{nav}</ol></nav>')
        for i in range(chapters):
            z.writestr(f"本/{i}.xhtml", f'<h1>章{i}</h1><p id="here"><b>本文{i}</b></p>')


def codec(exe, book, work):
    def field(text):
        data = text.encode()
        return struct.pack("<I", len(data)) + data

    digest = hashlib.sha256(book.read_bytes()).digest()
    expected = b"BKEP" + struct.pack("<5I", 1, 1, 0, 9, 9) + digest
    for i in range(9):
        expected += field(f"本/{i}.xhtml") + field(f"章{i}")
    row = len(expected)
    for i in range(9):
        expected += struct.pack("<4I", i, 0, 1, 2) + field(f"目次{i}") + field("here")
    sidecar = work / "nine.bkep"
    subprocess.run([exe, "--encode", book, sidecar], check=True, timeout=60)
    if sidecar.read_bytes() != expected:
        raise ValueError("index bytes differ from the independent V1 layout")
    subprocess.run([exe, "--decode", book, sidecar], check=True, timeout=60)
    cases = [expected[:-1], expected + b"x", expected[:55]]
    for offset, value in ((0, 0), (4, 2), (8, 256), (12, 1), (16, 8193), (20, 16385),
                          (56, 0xffffffff), (row, 9), (row+4, 16), (row+8, 2),
                          (row+12, 16777217), (row+16, 4097)):
        data = bytearray(expected)
        struct.pack_into("<I", data, offset, value)
        cases.append(data)
    for offset in (24, 60, row+20):
        data = bytearray(expected)
        data[offset] ^= 255
        cases.append(data)
    bad = work / "invalid.bkep"
    for i, data in enumerate(cases):
        bad.write_bytes(data)
        code = subprocess.run([exe, "--decode", book, bad], timeout=60).returncode
        if code != 3:
            raise ValueError(f"invalid index {i}: exit {code}")
    print(f"Verified cross-process V1 index and {len(cases)} specific rejections")


def check(work):
    work.mkdir()
    book = work / "nine.epub"
    fixture(book)
    entry = "tests/epub/consumer"
    # Package closure and native links are checked by `verify:packages`.
    exe = work / "consumer"
    subprocess.run(["odin", "build", entry, "-vet", "-warnings-as-errors", f"-out:{exe}"], check=True)
    subprocess.run([exe, book], check=True, timeout=60)
    codec(exe, book, work)


if __name__ == "__main__":
    check(Path(sys.argv[1]) / "consumer")  # a fresh directory, as given by check_demand.main
