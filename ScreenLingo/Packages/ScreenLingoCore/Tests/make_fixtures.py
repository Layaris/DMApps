"""Writes the archives the library tests read. Run from this folder: python3 make_fixtures.py"""
import zipfile

FIXTURES = "ScreenLingoCoreTests/Fixtures/"
DATE = (2026, 1, 1, 0, 0, 0)


def write(path, entries, compression=zipfile.ZIP_DEFLATED):
    with zipfile.ZipFile(FIXTURES + path, "w") as archive:
        for name, content in entries:
            info = zipfile.ZipInfo(name, DATE)
            info.compress_type = zipfile.ZIP_STORED if name == "mimetype" else compression
            archive.writestr(info, content)


paragraphs = "\n".join(
    f"<p>Paragraph {n}: the quick brown fox, {n * n}.</p>" for n in range(400)
)
write("book.epub", [
    ("mimetype", "application/epub+zip"),
    ("META-INF/container.xml",
     '<?xml version="1.0"?><container><rootfiles>'
     '<rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>'
     "</rootfiles></container>"),
    ("OEBPS/content.opf", """<?xml version="1.0"?>
<package xmlns:dc="http://purl.org/dc/elements/1.1/"><metadata>
<dc:title>吾輩は猫である</dc:title><dc:creator>夏目漱石</dc:creator><dc:language>ja-JP</dc:language>
</metadata><manifest>
<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
<item id="c1" href="text/one%20a.xhtml" media-type="application/xhtml+xml"/>
<item id="c2" href="text/two.xhtml" media-type="application/xhtml+xml"/>
<item id="cover" href="img/cover.png" media-type="image/png" properties="cover-image"/>
</manifest><spine><itemref idref="c1"/><itemref idref="nav" linear="no"/><itemref idref="c2"/></spine></package>"""),
    ("OEBPS/nav.xhtml",
     '<html><body><nav><ol><li><a href="text/one%20a.xhtml#top">第一章</a></li>'
     '<li><a href="text/two.xhtml">Capitolo &amp; due</a></li></ol></nav></body></html>'),
    ("OEBPS/text/one a.xhtml",
     "<html><head><title>x</title></head><body><h2>一</h2>"
     "<p>吾輩は<ruby>猫<rt>ねこ</rt></ruby>である。名前はまだ無い。</p>"
     '<img src="../img/cover.png" alt=""/><p>Two\n  lines joined.</p></body></html>'),
    ("OEBPS/text/two.xhtml", f"<html><body>{paragraphs}</body></html>"),
    ("OEBPS/img/cover.png", b"\x89PNG"),
])
write("comic.cbz", [
    ("ch1/10.jpg", "ten"), ("ch1/2.jpg", "two"), ("ch2/1.png", "one"), ("__MACOSX/ch1/._2.jpg", "x"),
    ("info.xml", "<x/>"),
])
