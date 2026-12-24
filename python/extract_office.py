#!/usr/bin/env python3
"""Zero-dependency Office document extractor (.xlsx, .pptx, .docx, .odt) to Markdown."""

from __future__ import annotations

import re
import sys
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path


def clean_cell(text: str) -> str:
    return re.sub(r"\s+", " ", text).strip().replace("|", "\\|")


def iter_tag(elem: ET.Element, local: str):
    """Iterate elements matching `local` name regardless of XML namespace."""
    suffix = "}" + local
    return (e for e in elem.iter() if e.tag == local or e.tag.endswith(suffix))


def col_index(cell_ref: str) -> int:
    letters = re.match(r"^([A-Z]+)", cell_ref or "")
    if not letters:
        return 0
    idx = 0
    for ch in letters.group(1):
        idx = idx * 26 + (ord(ch) - ord("A") + 1)
    return idx - 1


def extract_xlsx(path: Path) -> str:
    out: list[str] = []
    with zipfile.ZipFile(path) as zf:
        shared: list[str] = []
        if "xl/sharedStrings.xml" in zf.namelist():
            root = ET.fromstring(zf.read("xl/sharedStrings.xml"))
            for si in root.findall("{*}si"):
                shared.append("".join(t.text or "" for t in iter_tag(si, "t")))

        # Map sheet names to worksheet XML paths via workbook + rels.
        sheets: list[tuple[str, str]] = []
        if "xl/workbook.xml" in zf.namelist():
            rels: dict[str, str] = {}
            if "xl/_rels/workbook.xml.rels" in zf.namelist():
                rel_root = ET.fromstring(zf.read("xl/_rels/workbook.xml.rels"))
                for rel in rel_root.findall("{*}Relationship"):
                    target = rel.attrib.get("Target", "").lstrip("/")
                    rels[rel.attrib.get("Id", "")] = (
                        target if target.startswith("xl/") else f"xl/{target}"
                    )
            wb_root = ET.fromstring(zf.read("xl/workbook.xml"))
            for sh in wb_root.findall(".//{*}sheet"):
                name = sh.attrib.get("name", "Sheet")
                rid = next(
                    (
                        v
                        for k, v in sh.attrib.items()
                        if k.endswith("}id") or k == "r:id"
                    ),
                    "",
                )
                target = rels.get(rid, "")
                if target in zf.namelist():
                    sheets.append((name, target))

        if not sheets:
            # Fallback if workbook.xml is missing or non-standard.
            sheet_files = sorted(
                n
                for n in zf.namelist()
                if re.match(r"^xl/worksheets/sheet\d+\.xml$", n)
            )
            sheets = [(Path(n).stem, n) for n in sheet_files]

        for name, xml_path in sheets:
            out.append(f"## Sheet: {name}\n")
            root = ET.fromstring(zf.read(xml_path))
            rows: list[list[str]] = []
            max_cols = 0
            for row in root.findall(".//{*}sheetData/{*}row"):
                cells: dict[int, str] = {}
                for c in row.findall("{*}c"):
                    idx = col_index(c.attrib.get("r", ""))
                    ctype = c.attrib.get("t", "")
                    val = ""
                    if ctype == "s":
                        v = c.find("{*}v")
                        if v is not None and v.text and v.text.isdigit():
                            si = int(v.text)
                            val = shared[si] if si < len(shared) else ""
                    elif ctype == "inlineStr":
                        val = "".join(t.text or "" for t in iter_tag(c, "t"))
                    else:
                        v = c.find("{*}v")
                        val = v.text or "" if v is not None else ""
                    cells[idx] = clean_cell(val)
                    max_cols = max(max_cols, idx + 1)
                if cells:
                    rows.append([cells.get(i, "") for i in range(max_cols)])

            if not rows or max_cols == 0:
                out.append("*(empty sheet)*\n")
                continue

            # Pad every row to the same column count so Markdown tables render cleanly.
            padded = [r + [""] * (max_cols - len(r)) for r in rows]
            out.append("| " + " | ".join(padded[0]) + " |")
            out.append("| " + " | ".join(["---"] * max_cols) + " |")
            for r in padded[1:]:
                out.append("| " + " | ".join(r) + " |")
            out.append("")
    return "\n".join(out).strip() + "\n"


def extract_pptx(path: Path) -> str:
    out: list[str] = []
    with zipfile.ZipFile(path) as zf:
        slides = [
            n for n in zf.namelist() if re.match(r"^ppt/slides/slide\d+\.xml$", n)
        ]
        slides.sort(key=lambda n: int(re.search(r"(\d+)\.xml$", n).group(1)))
        for idx, slide_path in enumerate(slides, 1):
            out.append(f"## Slide {idx}\n")
            root = ET.fromstring(zf.read(slide_path))
            paras: list[str] = []
            for p in iter_tag(root, "p"):
                text = "".join(t.text or "" for t in iter_tag(p, "t")).strip()
                if text:
                    paras.append(text)
            if paras:
                out.append(f"### {paras[0]}\n")
                for line in paras[1:]:
                    out.append(f"- {line}")
            else:
                out.append("*(no text on slide)*")
            out.append("")
    return "\n".join(out).strip() + "\n"


def extract_docx(path: Path) -> str:
    out: list[str] = []
    with zipfile.ZipFile(path) as zf:
        if "word/document.xml" not in zf.namelist():
            return ""
        root = ET.fromstring(zf.read("word/document.xml"))
        for p in iter_tag(root, "p"):
            text = "".join(t.text or "" for t in iter_tag(p, "t")).strip()
            if text:
                out.append(text)
    return "\n\n".join(out) + "\n"


def extract_odt(path: Path) -> str:
    out: list[str] = []
    with zipfile.ZipFile(path) as zf:
        if "content.xml" not in zf.namelist():
            return ""
        root = ET.fromstring(zf.read("content.xml"))
        for elem in root.iter():
            if elem.tag.endswith("}p") or elem.tag.endswith("}h"):
                text = "".join(elem.itertext()).strip()
                if text:
                    prefix = "## " if elem.tag.endswith("}h") else ""
                    out.append(f"{prefix}{text}")
    return "\n\n".join(out) + "\n"


def main() -> int:
    if len(sys.argv) < 2:
        print("Usage: extract_office.py <file>", file=sys.stderr)
        return 1
    path = Path(sys.argv[1])
    ext = path.suffix.lower().lstrip(".")
    extractors = {
        "xlsx": extract_xlsx,
        "pptx": extract_pptx,
        "docx": extract_docx,
        "odt": extract_odt,
    }
    fn = extractors.get(ext)
    if not fn:
        print(f"Unsupported office format: .{ext}", file=sys.stderr)
        return 2
    sys.stdout.write(fn(path))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
