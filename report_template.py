import argparse
import os
from pathlib import Path

# ---- Настройки отчёта ----
STUDENT = "Ермеков Георгий Александрович"
GROUP = "М8О-401Б-23"
TEACHER = "А.Ю. Морозов"
YEAR = 2026
from reportlab.lib.pagesizes import A4
from reportlab.lib import colors
from reportlab.lib.enums import TA_CENTER, TA_JUSTIFY, TA_LEFT
from reportlab.lib.styles import ParagraphStyle
from reportlab.platypus import SimpleDocTemplate, Paragraph, Spacer, PageBreak, Table, TableStyle, Preformatted, KeepTogether
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from xml.sax.saxutils import escape

# ---- Шрифты ----
# Сначала ищем Liberation — эти шрифты использованы в исходном отчёте.
# Можно указать свой каталог через REPORT_FONT_DIR или папку fonts рядом со скриптом.
BASE = Path(__file__).resolve().parent
FONT_DIRS = [
    Path(os.environ.get("REPORT_FONT_DIR", str(BASE / "fonts"))),
    Path("/usr/share/fonts/truetype/liberation2"),
    Path("/usr/share/fonts/truetype/liberation"),
    Path("/usr/share/fonts/TTF"),
    Path("/usr/share/fonts/liberation"),
    Path("/usr/share/fonts/truetype/msttcorefonts"),
    Path(os.environ.get("WINDIR", "C:/Windows")) / "Fonts",
]
FONT_SETS = [
    ("LiberationSerif-Regular.ttf", "LiberationSerif-Bold.ttf",
     "LiberationSerif-Italic.ttf", "LiberationMono-Regular.ttf"),
    ("times.ttf", "timesbd.ttf", "timesi.ttf", "cour.ttf"),
    ("Times_New_Roman.ttf", "Times_New_Roman_Bold.ttf",
     "Times_New_Roman_Italic.ttf", "Courier_New.ttf"),
]

def register_fonts():
    for names in FONT_SETS:
        for directory in FONT_DIRS:
            paths = [directory / name for name in names]
            if all(path.is_file() for path in paths):
                for alias, path in zip(("T", "TB", "TI", "M"), paths):
                    pdfmetrics.registerFont(TTFont(alias, str(path)))
                return
    raise SystemExit(
        "Не найдены шрифты. В Arch Linux установи ttf-liberation; "
        "в Debian/Ubuntu — fonts-liberation. "
        "В Windows проверь папку Windows/Fonts или укажи REPORT_FONT_DIR."
    )

register_fonts()
pdfmetrics.registerFontFamily('T',normal='T',bold='TB',italic='TI',boldItalic='TB')

# ---- Оформление (размеры в пунктах) ----
P=ParagraphStyle('body',fontName='T',fontSize=12,leading=15,alignment=TA_JUSTIFY,firstLineIndent=18,spaceAfter=7)
L=ParagraphStyle('left',parent=P,alignment=TA_LEFT,firstLineIndent=0)
H=ParagraphStyle('heading',fontName='TB',fontSize=14,leading=17,spaceBefore=10,spaceAfter=7)
S=ParagraphStyle('sub',fontName='TB',fontSize=12,leading=15,spaceBefore=6,spaceAfter=4)
C=ParagraphStyle('caption',fontName='T',fontSize=10.5,leading=13,alignment=TA_LEFT,spaceBefore=5,spaceAfter=6)
TC=ParagraphStyle('cell',fontName='T',fontSize=10.5,leading=12)
TH=ParagraphStyle('th',parent=TC,fontName='TB')
CODE=ParagraphStyle('code',fontName='M',fontSize=9.5,leading=12,spaceBefore=3,spaceAfter=8,leftIndent=8)
from reportlab.platypus import Image
from textwrap import wrap

WIDTH = 460
H.keepWithNext = S.keepWithNext = True
P.leading = 14
P.spaceAfter = 5
CODE.fontSize = 9
CODE.leading = 11
C.alignment = TA_CENTER


class Report:
    def __init__(self, source, title, topics, filename):
        self.base = Path(source).resolve().parent
        self.title = title
        self.topics = topics
        self.filename = filename
        self.story = [PageBreak()]

    def p(self, text):
        self.story.append(Paragraph(escape(text), P))

    def markup(self, text):
        self.story.append(Paragraph(text, P))

    def head(self, text):
        self.story.append(Paragraph(escape(text), H))

    def sub(self, text):
        self.story.append(Paragraph(escape(text), S))

    def note(self, text):
        self.story.append(Paragraph(escape(text), C))

    def page(self):
        self.story.append(PageBreak())

    def code(self, text):
        limit = int((WIDTH - 12) / pdfmetrics.stringWidth('M', 'M', CODE.fontSize))
        lines = []
        for line in text.expandtabs(4).splitlines():
            lines.extend(wrap(line, limit, break_on_hyphens=False) or [''])
        self.story.append(Preformatted('\n'.join(lines), CODE))

    def listing(self, name):
        self.code((self.base / name).read_text(encoding='utf-8-sig'))

    def table(self, rows, widths=None):
        widths = widths or [1] * len(rows[0])
        if any(len(row) != len(widths) for row in rows):
            raise ValueError(f'Проверь число столбцов в таблице {rows[0]}')
        data = [[Paragraph(escape(str(cell)).replace('\n', '<br/>'), TH if i == 0 else TC)
                 for cell in row] for i, row in enumerate(rows)]
        table = Table(data, colWidths=[WIDTH*w/sum(widths) for w in widths],
                      repeatRows=1, spaceBefore=4, spaceAfter=6)
        table.setStyle(TableStyle([
            ('GRID', (0, 0), (-1, -1), 0.5, colors.HexColor('#646464')),
            ('BACKGROUND', (0, 0), (-1, 0), colors.HexColor('#EDEFF1')),
            ('VALIGN', (0, 0), (-1, -1), 'MIDDLE'),
            ('LEFTPADDING', (0, 0), (-1, -1), 4),
            ('RIGHTPADDING', (0, 0), (-1, -1), 4),
        ]))
        self.story.append(table)

    def image(self, name, caption='', width=WIDTH):
        picture = Image(str(self.base / name))
        picture._restrictSize(min(width, WIDTH), 570)
        items = [picture]
        if caption:
            items.append(Paragraph(escape(caption), C))
        self.story.append(KeepTogether(items))

    def pair(self, left, right, caption=''):
        pictures = [Image(str(self.base / name)) for name in (left, right)]
        for picture in pictures:
            picture._restrictSize(WIDTH/2 - 8, 260)
        row = Table([pictures], colWidths=[WIDTH/2]*2,
                    style=[('ALIGN', (0, 0), (-1, -1), 'CENTER'),
                           ('LEFTPADDING', (0, 0), (-1, -1), 0),
                           ('RIGHTPADDING', (0, 0), (-1, -1), 0)])
        self.story.append(KeepTogether([row, Paragraph(escape(caption), C)]))

    def cover(self, c, doc):
        w, h = A4
        c.setFont('T', 14)
        c.drawCentredString(w/2, h-83, 'МОСКОВСКИЙ АВИАЦИОННЫЙ ИНСТИТУТ')
        c.drawCentredString(w/2, h-102, '(НАЦИОНАЛЬНЫЙ ИССЛЕДОВАТЕЛЬСКИЙ УНИВЕРСИТЕТ)')
        c.drawCentredString(w/2, h-140, 'Институт №8 «Компьютерные науки»')
        c.setFont('TB', 14)
        c.drawCentredString(w/2, h-251, self.title)
        c.drawCentredString(w/2, h-269, 'по курсу «Программирование на графических процессорах»')
        for i, line in enumerate(self.topics):
            c.drawCentredString(w/2, h-341-22*i, line)
        c.setFont('T', 14)
        lines = wrap('Выполнил: ' + STUDENT, 29) + [f'Группа: {GROUP}', f'Преподаватель: {TEACHER}']
        for i, line in enumerate(lines):
            c.drawString(w/2-12, h-547-19*i, line)
        c.drawCentredString(w/2, 160, f'Москва, {YEAR}')

    def build(self, output=None):
        path = Path(output) if output else self.base / self.filename
        path.parent.mkdir(parents=True, exist_ok=True)
        margin = (A4[0] - WIDTH)/2 - 6
        doc = SimpleDocTemplate(str(path), pagesize=A4, leftMargin=margin, rightMargin=margin,
                                topMargin=48, bottomMargin=48, author=STUDENT,
                                title=self.title + '. ' + self.topics[0])

        def footer(c, doc):
            c.setFont('T', 10)
            c.drawCentredString(A4[0]/2, 29, str(doc.page))

        doc.build(self.story.copy(), onFirstPage=self.cover, onLaterPages=footer)
        print(path.resolve())

    def cli(self):
        parser = argparse.ArgumentParser(description=self.title)
        parser.add_argument('-o', '--output', type=Path)
        self.build(parser.parse_args().output)


class LabReport(Report):
    def __init__(self, source, number, topics):
        super().__init__(source, f'Лабораторная работа №{number}', topics, f'lab{number}_report.pdf')
