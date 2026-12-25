"""Independent ZIP input generated in memory. Never read a user's books."""
import io
import os
from pathlib import Path
import stat
import struct
import subprocess
import sys
import zipfile

sys.path.append(str(Path(__file__).resolve().parents[2] / "scripts"))
import check_modes


class Streaming(io.BytesIO):
    def seek(self, *args):
        raise io.UnsupportedOperation("force trailing descriptors")


class UnsignedStreaming(Streaming):
    def write(self, data):
        # zipfile writes the complete signed descriptor in one operation.
        # Strip its signature while retaining the independent stdlib writer.
        if len(data) == 16 and data[:4] == b"PK\x07\x08":
            data = data[4:]
        return super().write(data)


def fixture(out):
    with zipfile.ZipFile(out, "w") as archive:
        archive.comment = b"nonempty ZIP comment"
        archive.writestr("mimetype", b"application/epub+zip")
        archive.writestr("text/第二章.xhtml", "<p>日本語</p>" * 20000, zipfile.ZIP_DEFLATED)
        archive.writestr("text/", b"")
        archive.writestr("empty", b"", zipfile.ZIP_DEFLATED)
        archive.writestr("assets/header", b"unchanged")
    return out.getvalue()


def book(out):
    with zipfile.ZipFile(out, "w") as z:
        z.writestr("mimetype", b"application/epub+zip")
        z.writestr("META-INF/container.xml",
                   '<container><rootfiles><rootfile full-path="本/book.opf"/></rootfiles></container>')
        z.writestr("本/book.opf", """<package xmlns:dc="urn:dc">
            <metadata><dc:title>試験 &amp; 本</dc:title><dc:creator>太郎</dc:creator></metadata>
            <manifest><item id="a" href="第一章.xhtml"/>
            <item id="n" properties="nav" href="目次.xhtml"/>
            <item id="nc" media-type="application/x-dtbncx+xml" href="toc.ncx"/></manifest>
            <spine><itemref idref="a"/><itemref idref="a" linear="no"/></spine></package>""",
                   zipfile.ZIP_DEFLATED)
        z.writestr("本/目次.xhtml", """<html xmlns:epub="urn:epub"><body><nav epub:type="toc"><ol>
            <li><a href="第一章.xhtml#%E7%AB%A0">章の先頭</a></li>
            <li><a href="第一章.xhtml#note">注</a></li>
            </ol></nav></body></html>""", zipfile.ZIP_DEFLATED)
        z.writestr("本/toc.ncx", """<ncx><navMap><navPoint>
            <navLabel><text>予備の目次</text></navLabel><content src="第一章.xhtml"/>
            </navPoint></navMap></ncx>""")
        z.writestr("本/第一章.xhtml", b"chapter123")
    image = out.getvalue()
    with zipfile.ZipFile(io.BytesIO(image)) as archive:
        if archive.testzip():
            raise ValueError("invalid book fixture")
        chapter = archive.getinfo("本/第一章.xhtml")
        offset = chapter.header_offset + 30 + len(chapter.filename.encode()) + len(chapter.extra)
    if image[offset:offset+10] != b"chapter123":
        raise ValueError("unexpected chapter position")
    # Only the chapter CRC is wrong. Indexing must succeed before demand.
    return image[:offset] + b"!" + image[offset+1:]


def main():
    given = os.environ.get("RAVEN_RUN_DIR")
    if len(sys.argv) > 1:
        given = sys.argv[1]
    if not given:
        raise SystemExit("run through `.raven/raven builds run --` or pass a directory")
    work = Path(given).resolve(strict=True) / "zip"
    work.mkdir()
    print("ZIP checks", work.name, flush=True)
    for name, stream in (("classic", io.BytesIO()), ("descriptors", Streaming()),
                         ("unsigned", UnsignedStreaming())):
        (work / (name + ".epub")).write_bytes(book(type(stream)()))
        data = fixture(stream)
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            if archive.testzip() or any(bool(z.flag_bits & 8) != (name != "classic")
                                        for z in archive.infolist()):
                raise ValueError("invalid reference archive")
            central = archive.start_dir
            second = archive.infolist()[1].header_offset
        (work / name).write_bytes(data)
        # Alter one structural property per fixture. Use Python's header
        # offsets to avoid relying on the implementation under test.
        variants = {
            "truncated": data[:-1],
            "trailing": data + b"!",
            "symlink": data[:central+38] + struct.pack("<I", stat.S_IFLNK << 16) + data[central+42:],
            "name": data[:second+30] + b"?" + data[second+31:],
        }
        damaged = bytearray(data)
        if name != "classic":
            if (damaged[second-16:second-12] == b"PK\x07\x08") != (name == "descriptors"):
                raise ValueError("unexpected descriptor signature")
            damaged[second-12] ^= 1
        else:
            damaged[14] ^= 1
        variants["crc"] = damaged
        for case, image in variants.items():
            (work / f"{name}-{case}").write_bytes(image)
    for mode in check_modes.modes():
        cmd = ["odin", "test", ".", "-vet", "-o:" + mode, "-define:ODIN_TEST_TRACK_MEMORY=true",
               "-define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true", "-define:EPUB_ZIP_TEST_DIR=" + str(work),
               "-out:" + str(work / mode)]
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=480)
        text = result.stdout + result.stderr
        (work / (mode + ".log")).write_text(f"{cmd!r}\n{text}\nexit {result.returncode}\n")
        if result.returncode or "All tests were successful." not in text:
            raise RuntimeError(text[-1800:])
        for name in ("classic", "descriptors", "unsigned"):
            if text.splitlines().count("EPUB indexed " + name) != 1:
                raise ValueError(f"missing lazy index evidence for {mode} {name}")
            if text.splitlines().count("ZIP verified " + name) != 1:
                raise ValueError(f"missing ZIP evidence for {mode} {name}")
        print(mode, "all ZIP variants matched", flush=True)


if __name__ == "__main__":
    main()
