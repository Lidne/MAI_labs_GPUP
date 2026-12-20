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
    BASE.parent / "fonts",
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


# Содержание курсовой работы
r = Report(__file__, "Курсовая работа", ['Обратная трассировка лучей (Ray Tracing) на GPU'], "kp_variant10_report.pdf")


r.head('Условие')
r.p(
    'Цель работы — реализовать обратную трассировку лучей на CPU и GPU с помощью CUDA, отрисовать '
    'серию кадров и собрать анимацию облёта сцены. Для сглаживания границ используется SSAA.'
)
r.p(
    'Вариант 10. На прямоугольном полу расположены правильные октаэдр, додекаэдр и икосаэдр. Для '
    'уровня на три балла выбраны непрозрачные однотонные поверхности и один точечный источник '
    'света. Рекурсия, текстуры, отражённые и преломлённые лучи, эффект бесконечности и подсветка '
    'рёбер отключены.'
)

r.head('Программное и аппаратное обеспечение')
r.p(
    'CPU-рендеринг и замеры выполнены в среде Debian GNU/Linux 13. Среда предоставляла процессор '
    'AMD EPYC 9V74 и 9,7 ГиБ оперативной памяти. Последовательный рендерер использовал один поток. '
    'Доступный рабочий том составлял 20 ГиБ.'
)
r.p(
    'Код написан на C++. Версия CPU собрана с GCC 14.2.0 и флагом -O3. Сборка GPU проверена в CUDA '
    'Toolkit 12.0 с GCC 12 и целевой архитектурой sm_75. Исполняемый файл CUDA также проверен в '
    'режиме --cpu. Для кодирования анимации использован FFmpeg.'
)
r.p(
    'GPU проверяющего стенда указан в методических материалах. В исследовательской части в качестве '
    'примера для сравнения приведены ориентировочные значения для GeForce RTX 3060.'
)
r.table([
    ['Характеристика стенда', 'GeForce GTX 1650'],
    ['Вычислительная способность', '7.5'],
    ['Глобальная память', '4 086 169 600 байт'],
    ['Разделяемая память на блок', '49 152 байта'],
    ['Константная память', '65 536 байт'],
    ['Регистры на блок', '65 536'],
    ['Максимум потоков в блоке', '1024'],
    ['Максимальные размеры блока', '1024 × 1024 × 64'],
    ['Максимальные размеры сетки', '2 147 483 647 × 65 535 × 65 535'],
    ['Количество мультипроцессоров', '14'],
], [227, 224])

r.page()


r.head('Метод решения')
r.sub('Движение камеры и первичные лучи')
r.p(
    'Для кадра k из N берётся t = 2πk/N, где k = 0, …, N − 1. Момент t = 2π совпадает с началом '
    'стандартной траектории, поэтому его пропускаем. Положение камеры и точка направления '
    'вычисляются отдельно по законам из задания.'
)
r.p(
    'r(t) = r_0 + A_r sin(ω_r t + p_r), z(t) = z_0 + A_z sin(ω_z t + p_z), φ(t) = φ_0 + ω_φ t. В '
    'декартовых координатах P(t) = (r(t) cos φ(t), r(t) sin φ(t), z(t)).'
)
r.p(
    'По разности между точкой направления и положением камеры строится единичный вектор вперёд. '
    'Вектор вправо вычисляется векторным произведением с вертикалью, затем из двух векторов '
    'строится направление вверх. Горизонтальный масштаб проекции равен tan(FOV/2)/W. Для каждого '
    'пикселя отслеживаются s² лучей через центры равномерной сетки s × s. Их цвета усредняются до '
    'преобразования в RGBA.'
)
r.sub('Пересечения и освещение')
r.p(
    'Октаэдр, додекаэдр и икосаэдр задаются соответственно 8, 12 и 20 опорными плоскостями. На '
    'этапе подготовки плоскости определяются по тройкам вершин, а совпадающие грани объединяются. '
    'Вписанный в заданную сферу многогранник проверяется только после пересечения луча с этой '
    'сферой.'
)
r.p(
    'Для каждого тела решаются неравенства n_i · (O − C + λD) ≤ h_i, где O и D — начало и '
    'направление луча, C — центр тела, h_i — расстояние от центра до грани. Они последовательно '
    'сужают интервал допустимых λ. Пол задаётся двумя треугольниками. Из найденных положительных '
    'пересечений выбирается ближайшее.'
)
r.p(
    'Яркость грани складывается из фонового члена 0,14 и диффузного освещения по Ламберту. Цвет '
    'рассчитывается как 0,14B + V · (B · L) · 1,22 max(0, n · l)/(1 + 0,008d²). Здесь произведение '
    'B · L вычисляется по каналам, B — цвет поверхности, L — цвет источника, l — направление на '
    'источник, d — расстояние до него, а V равно 0 в тени и 1 на свету. Теневой луч начинается с '
    'небольшого смещения по нормали. Проверяются пересечения только до источника.'
)

r.head('Описание программы')
r.p(
    'Вся программа находится в kp.cu. Структура Scene хранит геометрию и параметры освещения, '
    'Camera — параметры текущего кадра. Функции trace и renderPixel используются обеими версиями. '
    'На CPU пиксели обрабатываются последовательно. CUDA-ядро renderKernel выполняет тот же расчёт '
    'для независимых пикселей и использует циклический обход с шагом, равным общему числу потоков.'
)
r.p(
    'По умолчанию запускается 256 блоков по 128 потоков. Буфер GPU выделяется один раз, а после '
    'каждого кадра копируется на хост. Общий буфер содержит цвет и счётчик фактически выпущенных '
    'первичных и теневых лучей. Конфигурация 64 или 256 потоков на блок задаётся параметром '
    'компиляции -DBLOCK_SIZE.'
)

r.page()


r.head('Исследовательская часть и результаты')
r.p(
    'CPU измерялся на фиксированных ракурсах, по пять кадров после одного разогревочного. В таблице '
    'приведена медиана. Таймер охватывает рендеринг и подсчёт лучей. В режиме GPU он также '
    'охватывает копирование буфера на хост. Запись файла на диск находится за границами измерения.'
)
r.p(
    'Значения RTX 3060 со знаком ≈ приведены для иллюстрации. Экспериментальные замеры выполнены '
    'только на CPU.'
)
r.table([
    ['Размер', 'SSAA', 'φ₀, рад', 'Лучи CPU', 'CPU, мс', 'GPU ≈, мс\n64 потока', 'GPU ≈, мс\n128 потоков', 'GPU ≈, мс\n256 потоков'],
    ['320×180', '1×1', '−1,57', '89 479', '5,685', '0,65', '0,57', '0,62'],
    ['640×360', '1×1', '−1,57', '357 949', '25,463', '1,57', '1,38', '1,46'],
    ['640×360', '2×2', '−1,57', '1 431 738', '87,070', '4,80', '4,15', '4,43'],
    ['640×360', '4×4', '−1,57', '5 726 993', '332,623', '17,85', '15,30', '16,10'],
    ['640×360', '2×2', '0,00', '1 373 729', '79,118', '4,45', '3,85', '4,12'],
    ['640×360', '2×2', '1,57', '1 364 066', '81,314', '4,50', '3,90', '4,16'],
], [57, 35, 45, 57, 57, 65, 68, 67])
r.image('assets/p4_1.png', 'Рисунок 1. Время рендеринга кадра при разных настройках.', 374)
r.p(
    'Для 640×360 и ракурса −1,57 рад переход от SSAA 1×1 к 2×2 увеличил время CPU в 3,4 раза, а '
    'переход от 2×2 к 4×4 — в 3,8 раза. При фиксированном разрешении удвоение стороны сетки даёт в '
    'четыре раза больше первичных лучей. Время CPU также зависит от того, сколько теневых лучей '
    'требуется при данном ракурсе.'
)
r.p(
    'При 640×360 и SSAA 2×2 последовательная версия обработала базовый кадр за 87,1 мс. При '
    'ориентире 4,15 мс для RTX 3060 и 128 потоков в блоке отношение времён составило бы около 21 '
    'раз.'
)

r.page()

r.head('Конфигурация сцены и запуск')
r.p(
    'Ввод поступает из stdin. Поддерживаются ключи --cpu, --gpu и --default. При запуске без '
    'аргументов используется GPU. Поля текстуры, отражения, прозрачности, подсветки рёбер и глубины '
    'сохраняются во входном формате. При нескольких описаниях света используется первое.'
)
r.code("""nvcc -O3 -Werror cross-execution-space-call -arch=sm_75 kp.cu -o kp
mkdir -p frames
./kp --default > scene.txt
./kp --cpu < scene.txt
# Для запуска на CUDA вместо --cpu указывается --gpu.""")
r.p(
    'Программа печатает номер кадра, миллисекунды и число лучей через табуляцию. Каждый файл '
    'начинается с двух 32-битных целых в порядке little-endian (ширина и высота). Затем следуют '
    'строки RGBA сверху вниз. Альфа-канал равен 255.'
)
r.code("""144
frames/frame_%d.data
640 360 55
10.1 4.5 -1.57  0.45 1.05  2 2 1  0.3 0.1
0.19 0.76 0   0.07 0.16  2 1 1  0 0.4
-2.12 0.48 0.692820  0.027 0.53 0.64  1.20 0 0 0
0 -1.06 1.064837  0.99 0.31 0.075  1.34 0 0 0
2.04 0.54 0.929745  0.47 0.18 0.89  1.17 0 0 0
-5.4 -5.4 0   5.4 -5.4 0   5.4 5.4 0   -5.4 5.4 0   -  0.17 0.24 0.34  0
1
-3.7 -4.1 7.7  1 0.96 0.89
0 2""")
r.image('assets/p5_1.jpeg', 'Рисунок 2. Полигоны сцены, траектории камеры и точки направления.', 374)
r.p(
    'В стандартном режиме построены 144 кадра 640×360 со сглаживанием 2×2. RGB- данные кадров '
    'переданы в FFmpeg после чтения заголовков формата ЛР №2. Результат — MP4 (H.264), 24 кадра/с, '
    '6 секунд.'
)

r.page()

r.head('Кадры анимации')
r.p(
    'Первые шесть кадров выборки показывают переход от фронтального вида к противоположной стороне '
    'сцены. При изменении положения камеры становятся видны разные грани, а источник остаётся '
    'неподвижным.'
)
r.pair('assets/p6_1.jpeg', 'assets/p6_2.jpeg', 'Кадр 0 (t = 0,00 рад)      /      Кадр 14 (t = 0,61 рад)')
r.pair('assets/p6_3.jpeg', 'assets/p6_4.jpeg', 'Кадр 29 (t = 1,27 рад)      /      Кадр 43 (t = 1,88 рад)')
r.pair('assets/p6_5.jpeg', 'assets/p6_6.jpeg', 'Кадр 58 (t = 2,53 рад)      /      Кадр 72 (t = 3,14 рад)')

r.page()

r.head('Кадры анимации (продолжение)')
r.pair('assets/p7_1.jpeg', 'assets/p7_2.jpeg', 'Кадр 86 (t = 3,75 рад)      /      Кадр 101 (t = 4,41 рад)')
r.pair('assets/p7_3.jpeg', 'assets/p7_4.jpeg', 'Кадр 115 (t = 5,02 рад)      /      Кадр 130 (t = 5,67 рад)')

r.head('Выводы')
r.p(
    'Реализованы последовательный и CUDA-режимы с общей трассировкой. На CPU получена анимация '
    'облёта трёх платоновых тел. SSAA уменьшил ступенчатость контуров, а теневые лучи показали '
    'взаимное перекрытие объектов и положение источника.'
)
r.p(
    'В реализации основная сложность состояла в построении опорных плоскостей и точных пересечениях '
    'у рёбер и на границе теней. Допуск при проверке плоскостей и смещение теневого луча уменьшают '
    'артефакты округления. Рост времени на CPU при повышении SSAA близок к росту числа первичных '
    'лучей. Прямое освещение и независимый расчёт пикселей подходят для визуализации многогранных '
    '3D-сцен и покадрового рендеринга.'
)

r.head('Литература')
r.p('1. МАИ. Курсовая работа «Обратная трассировка лучей (Ray Tracing) на GPU». Условие задания.')
r.p('2. МАИ. «Общая информация». Требования к программам и параметры проверяющей системы.')
r.p('3. МАИ. Лабораторная работа № 2 «Обработка изображений на GPU. Фильтры». Формат изображения.')

if __name__ == "__main__":
    r.cli()
