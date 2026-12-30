"""Extract local attachments from stdin without following external references."""
import io
import json
import posixpath
import re
import sys
import zipfile
from pathlib import Path
from urllib.parse import unquote
from xml.etree import ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parent))
from research import Page

LIMIT = 500_000


def html_text(raw):
    page = Page()
    page.feed(raw.decode("utf-8-sig", errors="replace"))
    page.close()
    return page.text()


def xml(raw):
    if b"<!DOCTYPE" in raw.upper() or b"<!ENTITY" in raw.upper():
        raise ValueError("Unsupported document XML declarations.")
    return ET.fromstring(raw)


def runs(node):
    return "".join(part.text or "" for part in node.iterfind(".//{*}t"))


def office(archive, kind):
    names = archive.namelist()
    if kind == "docx":
        doc = xml(archive.read("word/document.xml"))
        for paragraph in doc.iterfind(".//{*}p"):
            yield runs(paragraph)
    elif kind == "pptx":
        slides = [name for name in names if re.fullmatch(r"ppt/slides/slide[0-9]+\.xml", name)]
        for name in sorted(slides, key=lambda path: int(re.search(r"\d+", path)[0])):
            yield "Slide " + re.search(r"\d+", name)[0]
            for paragraph in xml(archive.read(name)).iterfind(".//{*}p"):
                yield runs(paragraph)
    elif kind == "xlsx":
        strings = []
        if "xl/sharedStrings.xml" in names:
            strings = [runs(item) for item in xml(archive.read("xl/sharedStrings.xml"))]
        book = xml(archive.read("xl/workbook.xml"))
        rels = xml(archive.read("xl/_rels/workbook.xml.rels"))
        targets = {r.get("Id"): r.get("Target") for r in rels if r.get("TargetMode") != "External"}
        for sheet in book.iterfind(".//{*}sheet"):
            key = next((v for k, v in sheet.attrib.items() if k.endswith("}id")), None)
            if key not in targets:
                continue
            path = posixpath.normpath(posixpath.join("xl", targets[key])).lstrip("/")
            yield "Sheet " + sheet.get("name", "")
            for row in xml(archive.read(path)).iterfind(".//{*}row"):
                fields = []
                for cell in row.findall("{*}c"):
                    value = cell.findtext("{*}v") or ""
                    if cell.get("t") == "s":
                        value = strings[int(value)]
                    elif cell.get("t") == "inlineStr":
                        value = runs(cell)
                    elif not value and cell.findtext("{*}f"):
                        value = "=" + cell.findtext("{*}f")
                    fields.append(cell.get("r", "") + "=" + value)
                yield " | ".join(fields)
    else:
        container = xml(archive.read("META-INF/container.xml"))
        path = container.find(".//{*}rootfile").attrib["full-path"]
        book = xml(archive.read(path))
        items = {i.get("id"): i.get("href") for i in book.iterfind(".//{*}item")}
        for chapter in book.iterfind(".//{*}itemref"):
            href = items[chapter.get("idref")]
            name = posixpath.normpath(posixpath.join(posixpath.dirname(path), unquote(href)))
            yield html_text(archive.read(name))


def extract(raw, kind):
    if kind in ("html", "htm"):
        return html_text(raw)
    with zipfile.ZipFile(io.BytesIO(raw)) as archive:
        entries = archive.infolist()
        if len(entries) > 5000 or sum(e.file_size for e in entries) > 48_000_000:
            raise ValueError("Expanded document exceeds the reader limit.")
        lines = []
        count = 0
        for line in office(archive, kind):
            if line.strip():
                lines.append(line)
                count += len(line) + 1
                if count > LIMIT:
                    break
        return "\n".join(lines)


if __name__ == "__main__":
    try:
        text = extract(sys.stdin.buffer.read(25_000_001), sys.argv[1])
        print(json.dumps({"text": text[:LIMIT], "clipped": len(text) > LIMIT}, ensure_ascii=False))
    except Exception:
        print(json.dumps({"error": "Check the file format, encryption, and expanded size (48 MB maximum)."}))
