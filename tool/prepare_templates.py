"""Готовит шаблоны ПЛ легковых и спецтехники для программы: assets/pl_car.xlsx и assets/pl_spec.xlsx.

    python3 tool/prepare_templates.py <легковой.xlsx> <спецтехника.xlsx>

Меняются только нужные ячейки прямо в XML: рамки, ширины и печать остаются как в исходном бланке (openpyxl при
пересохранении портит разметку бланка спецтехники). Исходники приходят заполненными и со ссылкой на чужую книгу,
а репозиторий открытый — поэтому фамилии, внешняя книга и свойства файла вырезаются, вместо них метки {…}.
"""
import re
import sys
import zipfile
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "assets"


class Book:
    def __init__(self, path):
        with zipfile.ZipFile(path) as z:
            self.f = {n: z.read(n) for n in z.namelist()}

    def text(self, name):
        return self.f[name].decode("utf-8")

    def edit(self, name, fn):
        self.f[name] = fn(self.text(name)).encode("utf-8")

    def cell(self, sheet, ref, value=None, style=None, shrink=False):
        """Записать текст в ячейку (value=None — очистить). Стиль — свой, если не указан другой."""
        s = self.text(sheet)
        m = re.search(rf'<c r="{ref}"([^>]*?)(?:/>|>.*?</c>)', s, re.S)
        if not m:
            raise SystemExit(f"{sheet}: нет ячейки {ref}")
        st = style or re.search(r's="(\d+)"', m[1])[1]
        if shrink:
            st = self.shrunk(st)
        new = f'<c r="{ref}" s="{st}"/>' if value is None else f'<c r="{ref}" s="{st}" t="inlineStr"><is><t>{value}</t></is></c>'
        self.f[sheet] = (s[: m.start()] + new + s[m.end():]).encode("utf-8")

    def style(self, sheet, ref):
        return re.search(rf'<c r="{ref}"[^>]*?s="(\d+)"', self.text(sheet))[1]

    def shrunk(self, style):
        """Копия стиля ячейки с «автоподбором ширины»: длинная фамилия уменьшится, а не обрежется."""
        s = self.text("xl/styles.xml")
        m = re.search(r'<cellXfs count="(\d+)">(.*?)</cellXfs>', s, re.S)
        xfs = re.findall(r"<xf [^>]*?/>|<xf .*?</xf>", m[2], re.S)
        attrs = re.sub(r"/?>$", "", re.match(r"<xf [^>]*>", xfs[int(style)])[0]).replace(' applyAlignment="1"', "").rstrip("/ ")
        xf = f'{attrs} applyAlignment="1"><alignment shrinkToFit="1"/></xf>'
        self.f["xl/styles.xml"] = (s[: m.start()] + f'<cellXfs count="{len(xfs) + 1}">{m[2]}{xf}</cellXfs>' + s[m.end():]).encode("utf-8")
        return str(len(xfs))

    def clean(self, areas=None):
        """Убрать внешнюю книгу, формулы-пересчёт, имена с #REF!, данные принтера, автора и неиспользуемые строки."""
        drop = [n for n in self.f if re.search(r"externalLinks|calcChain|printerSettings|docProps/custom|worksheets/_rels", n)]
        for n in drop:
            del self.f[n]
        self.edit("[Content_Types].xml", lambda s: re.sub(r'<Override [^>]*(?:externalLink|calcChain|custom)[^>]*/>', "", s))
        self.edit("xl/_rels/workbook.xml.rels", lambda s: re.sub(r'<Relationship [^>]*(?:externalLink|calcChain)[^>]*/>', "", s))
        self.edit("_rels/.rels", lambda s: re.sub(r'<Relationship [^>]*custom[^>]*/>', "", s))

        def workbook(s):
            s = re.sub(r"<externalReferences>.*?</externalReferences>", "", s, flags=re.S)
            names = "".join(m for m in re.findall(r"<definedName .*?</definedName>", s, re.S) if "_xlnm.Print_Area" in m)
            for a, b in (areas or {}).items():
                names = names.replace(a, b)
            return re.sub(r"<definedNames>.*?</definedNames>", f"<definedNames>{names}</definedNames>" if names else "", s, flags=re.S)

        self.edit("xl/workbook.xml", workbook)
        used = set()
        for n in [n for n in self.f if n.startswith("xl/worksheets/")]:
            self.edit(n, lambda s: re.sub(r'(<pageSetup [^>]*?) r:id="[^"]*"', r"\1", s))
            used |= {int(i) for i in re.findall(r'<c [^>]*t="s"[^>]*><v>(\d+)</v>', self.text(n))}
        i = iter(range(10**6))
        self.edit("xl/sharedStrings.xml", lambda s: re.sub(
            r"<si>.*?</si>|<si/>", lambda m: m[0] if next(i) in used else "<si><t></t></si>", s, flags=re.S))
        self.f["docProps/app.xml"] = b'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties"><Application>Microsoft Excel</Application></Properties>'
        self.f["docProps/core.xml"] = b'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:creator>A-Group</dc:creator></cp:coreProperties>'
        for n in self.f:
            if n.startswith("xl/worksheets/") and "<f>" in self.text(n):
                raise SystemExit(f"{n}: осталась формула")

    def save(self, name):
        with zipfile.ZipFile(OUT / name, "w", zipfile.ZIP_DEFLATED) as z:
            for n, data in self.f.items():
                z.writestr(zipfile.ZipInfo(n, (2026, 12, 30, 0, 0, 0)), data, zipfile.ZIP_DEFLATED)


def car(path):
    b, s = Book(path), "xl/worksheets/sheet1.xml"
    # Левый экземпляр — выбранный месяц, правый — следующий: у каждого свои номер и срок.
    for n, cells in ((1, "E1 B2 D2 B4 C6 D7 B8 C10 C11 E22 C43"), (2, "M1 J2 L2 J4 K6 L7 J8 K10 K11 M22 K43")):
        tags = [f"{{number_{n}}}", f"{{from_{n}}}", f"{{to_{n}}}", "{organization}", "{brand}", "{reg_number}", "{driver1}",
                "{license1}", "{snils1}", "{driver1_short}", "{driver1_short}"]
        for ref, tag in zip(cells.split(), tags):
            b.cell(s, ref, tag)
    # Правый заголовок начинался в J и наезжал на номер — начинаем его столбцом левее.
    b.cell(s, "I1", "ПУТЕВОЙ ЛИСТ ЛЕГКОВОГО АВТОМОБИЛЯ", style=b.style(s, "J1"))
    b.cell(s, "J1")
    for ref in ("F16", "N16"):
        b.cell(s, ref, "{mechanic}")
    for ref in ("D29", "D34", "L29", "L34"):
        b.cell(s, ref, "{dispatcher}", shrink=True)
    b.clean()
    b.save("pl_car.xlsx")


def spec(path):
    b, s, back = Book(path), "xl/worksheets/sheet1.xml", "xl/worksheets/sheet2.xml"
    name = b.style(s, "AD16")
    for ref, tag in {
        "CA4": "{period}", "CW4": "{number_1}", "Q7": "{organization}", "AL14": "{car_text}", "AD16": "{driver1}",
        "AD20": "{driver2}", "CO45": "{mechanic}", "V47": "{dispatcher}", "CO47": "{driver1_short}",
        "CF53": "{driver1_short}", "CF55": "{mechanic}",
    }.items():
        b.cell(s, ref, tag)
    b.cell(s, "S18", "{license1}", style=name)
    b.cell(s, "S22", "{license2}", style=name)
    # Оборот: правее таблицы — остатки чужих формул; вторая смена 31-го числа (строка 64) не попадала в печать.
    for ref in re.findall(r'<c r="([A-Z]+\d+)"[^>]*>(?:<f>|<v>)', b.text(back)):
        col, row = re.match(r"([A-Z]+)(\d+)", ref).groups()
        if len(col) > 1 or col > "M" or int(row) > 64:
            b.cell(back, ref)
    b.clean({"$M$63": "$M$64"})
    b.save("pl_spec.xlsx")


if __name__ == "__main__":
    car(sys.argv[1])
    spec(sys.argv[2])
