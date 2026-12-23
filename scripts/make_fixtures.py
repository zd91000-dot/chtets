"""Создаёт небольшие книги для тестов. Нужна только стандартная библиотека."""
import os, struct, zipfile
out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "Fixtures")
os.makedirs(out, exist_ok=True)
p = lambda n: os.path.join(out, n)

def z(name, files):
    with zipfile.ZipFile(p(name), "w", zipfile.ZIP_DEFLATED) as a:
        for k, v in files.items(): a.writestr(k, v)

X = '<?xml version="1.0" encoding="utf-8"?>'
page = lambda b: X + f'<html xmlns="http://www.w3.org/1999/xhtml"><head><title>т</title><style>p{{}}</style></head><body>{b}</body></html>'
z("book.epub", {
    "mimetype": "application/epub+zip",
    "META-INF/container.xml": X + '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>',
    "OPS/book.opf": X + '<package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/"><metadata><dc:title>Тестовая книга</dc:title><dc:creator>Иван Автор</dc:creator></metadata><manifest><item id="n" href="toc.ncx" media-type="application/x-dtbncx+xml"/><item id="a" href="text/one%20a.xhtml" media-type="application/xhtml+xml"/><item id="b" href="text/two.xhtml" media-type="application/xhtml+xml"/></manifest><spine toc="n"><itemref idref="a"/><itemref idref="b"/></spine></package>',
    "OPS/toc.ncx": X + '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap><navPoint><navLabel><text>Первая</text></navLabel><content src="text/one%20a.xhtml"/></navPoint><navPoint><navLabel><text>Вторая</text></navLabel><content src="text/one%20a.xhtml#two"/></navPoint></navMap></ncx>',
    "OPS/text/one a.xhtml": page('<h1>Первая</h1><p>Привет,&nbsp;мир<sup><a href="#n">1</a></sup>!</p><h1 id="two">Вторая</h1><p>Конец &amp; начало.</p>'),
    "OPS/text/two.xhtml": page("<p>Продолжение второй.</p>"),
})
fb2 = '''<?xml version="1.0" encoding="windows-1251"?>
<FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0" xmlns:l="http://www.w3.org/1999/xlink"><description><title-info>
<author><first-name>Анна</first-name><last-name>Тестова</last-name></author><book-title>Старая кодировка</book-title><lang>ru</lang></title-info></description>
<body><section><title><p>Глава 1</p></title><p>Первый абзац<a l:href="#n1" type="note">[1]</a> книги.</p></section>
<section><title><p>Глава 2</p></title><p>Второй абзац.</p></section></body><body name="notes"><section><p>Сноска</p></section></body></FictionBook>'''.encode("cp1251")
open(p("book.fb2"), "wb").write(fb2)
z("book.fb2.zip", {"книга.fb2": fb2})
W = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"'
par = lambda t, s="": f'<w:p>{s and f"<w:pPr><w:pStyle w:val=%s/></w:pPr>" % (chr(34)+s+chr(34))}<w:r><w:t>{t}</w:t></w:r></w:p>'
z("book.docx", {"word/document.xml": X + f'<w:document {W}><w:body>' + par("Раз", "Heading1") + par("Текст один.") + par("Два", "Heading1") + par("Текст два.") + '</w:body></w:document>'})
open(p("koi8.txt"), "wb").write(("Глава 1\n\nЭто обычный русский текст в старой кодировке.\n\nГлава 2\n\nЕщё немного текста для проверки.").replace("ё", "е").encode("koi8-r"))

# MOBI: PalmDoc-сжатие. Литералы и одна ссылка назад.
html = "<html><body><h1>Начало</h1><p>Текст книги Kindle.</p><h1>Конец</h1><p>Последние слова.</p></body></html>".encode()

def mobi(name, raw, version, fdst=None):
    packed = b"".join(bytes([len(raw[i:i+8])]) + raw[i:i+8] for i in range(0, len(raw), 8))
    title = "Книга Kindle".encode()
    h = bytearray(232 + 16)
    struct.pack_into(">HHIHHI", h, 0, 2, 0, len(raw), 1, 4096, 0)
    h[16:20] = b"MOBI"; struct.pack_into(">III", h, 20, 232, 2, 65001); struct.pack_into(">I", h, 36, version)
    struct.pack_into(">II", h, 84, len(h), len(title))
    recs = [None, packed]
    if fdst:
        struct.pack_into(">I", h, 192, 2)
        recs.append(b"FDST" + struct.pack(">IIIIII", 12, 2, 0, fdst, fdst, len(raw)))
    recs[0] = bytes(h) + title
    head = bytearray(78); head[60:68] = b"BOOKMOBI"; struct.pack_into(">H", head, 76, len(recs))
    off = 78 + 8 * len(recs); table = b""
    for i, r in enumerate(recs): table += struct.pack(">II", off, i); off += len(r)
    open(p(name), "wb").write(bytes(head) + table + b"".join(recs))

mobi("book.mobi", html, 6)
mobi("book.azw3", html + b"p { color: red }", 8, fdst=len(html))

T = 'xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"'
z("book.odt", {"content.xml": X + f'<office:document-content {T}><office:body><office:text><text:h>Раз</text:h><text:p>Текст<text:s/>один.</text:p><text:h>Два</text:h><text:p>Текст два.</text:p></office:text></office:body></office:document-content>'})
open(p("book.html"), "w", encoding="utf-8").write('<!DOCTYPE html><html><head><title>Моя страница</title><script>if (a<b) x()</script></head><body><h2>Раз</h2><p>Один &lt; два.</p><!-- нет --><h2>Два</h2><p>Конец.</p></body></html>')
rtf = lambda t: "".join(c if ord(c) < 128 else "\\u%d?" % ord(c) for c in t)
open(p("book.rtf"), "w").write("{\\rtf1\\ansi\\uc1 " + "\\par\n".join(map(rtf, ["Глава 1", "Начало.", "Глава 2", "Конец."])) + "\\par}")
