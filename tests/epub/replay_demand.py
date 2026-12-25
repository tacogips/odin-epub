"""Translate checked ITF inputs and observations for the public Odin reader."""
from pathlib import Path
import os
import subprocess
import sys
import zipfile
import check_demand as model

sys.path.append(str(Path(__file__).resolve().parents[2] / "scripts"))
import check_modes


def fixture(path, titles=False, recovery=False, blocks=False, links=False, images=False):
    with zipfile.ZipFile(path, "x", compression=zipfile.ZIP_DEFLATED) as z:
        z.writestr("META-INF/container.xml", '<container><rootfile full-path="本/book.opf"/></container>')
        items = ''.join(f'<item id="x{i}" href="ch{i}.xhtml"/>' for i in range(5))
        refs = ''.join(f'<itemref idref="x{i}"/>' for i in range(5))
        if links:
            refs = '<itemref idref="x0"/><itemref idref="x1"/><itemref idref="x0"/>'
        z.writestr("本/book.opf", f'<package><metadata><title>試験</title><creator>山田 &quot;甲&quot;&#10;乙</creator><language>ja</language></metadata><manifest>{items}'
                   f'<item id="nav" properties="nav" href="nav"/></manifest><spine>{refs}</spine></package>')
        if links:
            z.writestr("本/ch0.xhtml", '<h2>題</h2><p id="現在">'
                       '<a href="#%E7%8F%BE%E5%9C%A8">今</a><a href="ch0.xhtml#現在">初</a>'
                       '<a href="./ch1.xhtml?x=1#%E6%AC%A1"><b>別</b>章</a>'
                       '<a href="https://example.org">外</a><a href="../../out">上</a>'
                       '<a href="missing.xhtml">無</a></p>')
            z.writestr("本/ch1.xhtml", '<p id="先頭">前</p><p id="次">到着</p><p id="次">後</p>')
            z.writestr("本/nav", '<nav type="toc"><ol>' + ''.join(
                f'<li><a href="ch1.xhtml#{anchor}">{n}</a></li>'
                for n, anchor in enumerate(("先頭", "次", "不明", "次"))) + '</ol></nav>')
            return
        if images:
            cases = [
                '<h1>題<img src="a.png" alt="図 &amp; 写真">名</h1>',
                '<a href="#x">前<img src="https://example.org/a.jpg" title="遠隔">後</a>',
                '<span>' * 110 + '<svg><image xlink:href="a.png" alt="深"/></svg>' + '</span>' * 110 + '<img>',
                '<img src="a.png" alt="A">' * 512,
                '<img src="a.png" alt="B">' * 513,
            ]
            for i, html in enumerate(cases):
                z.writestr(f"本/ch{i}.xhtml", html)
            return
        if blocks:
            cases = [
                '<ol start="9"><li>九<br>続き<li><p>十</p><ul><li>内側<li>最後</ul>戻る</ol>',
                '<blockquote>引用<br>次</blockquote><hr>',
                '<pre>\n  a\t&amp; b\n\nあ  \n</pre><p><a href="x"><code>ab cd</code></a></p>',
                '<ol start="4294967295"><li>max<li>overflow</ol>',
                '<ul>' * 17 + '<li>limit',
            ]
            for i, html in enumerate(cases):
                z.writestr(f"本/ch{i}.xhtml", html)
            return
        if recovery:
            cases = [
                '<HTML><HEAD><TITLE>書名<BODY><P>前<BR>後<P>次</HTML>',
                '<p>1 < 2 <ScRiPt defer>if (a < b) "<h1>fake</h1></scriptX>&amp;</sCRipt  > 終<b',
                '<h1>題<STYLE media=all>abc{content:"<b>bad"}</style>名</H1><p>本文<script>fake',
                '<P ID=test>one<B>two</p></i>three<BR>four' + '<span>'*120
                + '<rt>除外<b>除外</b><![CDATA[除外]]><br></rt>深<br>層' + '</span>'*120 + '末',
                '最初<!-- <p>消す -->と<![CDATA[<最後>]]><title>消す</title><p>次',
            ]
            for i, html in enumerate(cases):
                z.writestr(f"本/ch{i}.xhtml", html)
            return
        if titles:
            cases = [
                '<head><title>別名</title></head><body><h1> </h1><h2> 本 <em>  文</em>章 </h2><h1>後</h1></body>',
                '<head><title> </title><title> 題 &amp;   章  </title></head><body>本文</body>',
                '<body><title>非表示</title><p>本文</p></body>',
                '<body><h1>' + '字'*1365 + 'a</h1></body>',
                '<body><h1>' + '字'*1365 + 'ab</h1></body>',
            ]
            for i, html in enumerate(cases):
                z.writestr(f"本/ch{i}.xhtml", f'<html>{html}</html>')
            return
        z.writestr("本/nav", '<nav type="toc"><ol>' + ''.join(
            f'<li><a href="ch{i}.xhtml#here">頁{i}</a></li>' for i in range(5)) + '</ol></nav>')
        for i in range(5):
            z.writestr(f"本/ch{i}.xhtml", f'<html><head><title>Hidden</title></head><body>'
                       f'<h2>第{i}章</h2><p id="here">日本語 <em>text</em></p></body></html>')


def format_step(name, n, step):
    a, z = step["inp"], step["s"]
    published = sum(1 << i for i in z["published"])
    accepted = sum(1 << i for i in z["charged"])
    obs = [step["status"], z["live"], z["focus"], z["gen"], z["attempt"], *z["slots"],
           z["phase"], z["page"], z["issued"], z["active"], *z["pins"], z["target"] or "none",
           z["jump"], z["delivered"], published, z["reads"], z["stale"], accepted, accepted]
    return f'{name}/{n}|{a["op"]}|{a["index"]}|{a["handle"]}|' + ' '.join(map(str, obs))


def replay(itf, work):
    fixture(work / "book.epub")
    fixture(work / "images.epub", images=True)
    fixture(work / "links.epub", links=True)
    fixture(work / "blocks.epub", blocks=True)
    fixture(work / "titles.epub", titles=True)
    fixture(work / "recovery.epub", recovery=True)
    (work / "link.epub").symlink_to("book.epub")
    (work / "dir.epub").mkdir()
    os.mkfifo(work / "pipe.epub")
    traces = [(name, model.validate(itf / f"{name}.itf.json", count, end))
              for name, (count, end) in model.CASES.items()]
    model.witnesses([steps for _, steps in traces])
    for seed in ("12345", "67890"):
        for i in range(100):
            traces.append((f"{seed}-{i}", model.validate(itf / seed / f"{i}.itf.json", 41)))
    total = 0
    with (work / "steps").open("x") as out:
        for name, trace in traces:
            start = dict(s=trace[0]["prev"], status="done", inp=dict(op="init", index=0, handle=0))
            for n, step in enumerate([start, *trace]):
                print(format_step(name, n, step), file=out)
                total += 1
    for mode, flag in check_modes.select(("debug", "-debug"), ("speed", "-o:speed")):
        cmd = ["odin", "test", "tests/epub/reader", flag, "-vet", "-warnings-as-errors", "-define:EPUB_SERIAL_LIMIT=5",
               "-define:ODIN_TEST_THREADS=1", "-define:ODIN_TEST_TRACK_MEMORY=true",
               "-define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true", f"-define:EPUB_REPLAY_DIR={work.resolve()}",
               f"-out:{work / mode}"]
        proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=900)
        log = proc.stdout
        (work / f"{mode}.log").write_text(f"{cmd!r}\n{log}\nexit {proc.returncode}\n")
        marker = f"Compared {total} states from {len(traces)} traces"
        if (log.count("Verified image fallback and occurrence ceiling") != 1
                or log.count("Verified full import rollback, copied index and lazy reopen") != 1
                or log.count("Verified leased EPUB links") != 1
                or log.count("Verified chapter blocks and semantic roles") != 1
                or log.count("Verified chapter HTML recovery") != 1 or log.count("Verified chapter title priority and byte limits") != 1 or proc.returncode or log.splitlines().count(marker) != 1 or "Memory tracking is enabled." not in log
                or "skipped" in log.lower() or "All tests were successful." not in log
                or log.count("Verified file and byte snapshots, semantic ranges, TOC jump and retained views") != 1):
            raise RuntimeError(log[-2000:])
        print(mode, marker, flush=True)


if __name__ == "__main__":
    replay(Path(sys.argv[1]), Path(sys.argv[2]))
