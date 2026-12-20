# Отчёты по программированию на графических процессорах

Генераторы лабораторных находятся в lab1–lab5, курсовой — в kp. Шрифты Liberation лежат в GPU-reports/fonts. Для сборки PDF достаточно Python 3.9+ и ReportLab. Таблицы строятся по сохранённым measurements.json в каталогах работ. Курсовая также копируется в GPU-reports/coursework.

## Сборка PDF в WSL

Выполните из корня проекта.

```sh
python -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
.venv/bin/python build_all.py
```

## Повторные измерения в WSL

Нужны nvcc, g++, Nsight Systems (nsys), FFmpeg с libx264 и GPU с поддержкой sm_86 и достаточно памяти для сортировки 135 млн ключей. Скрипты перезаписывают измерения и иллюстрации. При смене стенда обновите hardware в report_template.py и проверьте выводы.

```sh
.venv/bin/python -m pip install numpy
.venv/bin/python build_bench.py
.venv/bin/python measure.py
.venv/bin/python profile_labs.py
.venv/bin/python build_all.py
```

Программы и тестовые сборки сохраняются в bin внутри каждой работы. Для ЛР №1 и №3 общий bench.cu вызывает ядра из исходников. Для ЛР №2 используется LAB2_TIMING. Для ЛР №4 и №5 build_bench.py вставляет таймеры в копии исходников в bin. Курсовая печатает время кадра самостоятельно. Значения в JSON указаны в миллисекундах, в PDF выводятся медианы. После замены PDF прежние файлы подписей .asc к нему не подходят.

### Профилирование ЛР 4 и 5

В установленной CUDA 13.5 нет nvprof. Скрипт `profile_labs.py` запускает Nsight Systems для штатных сборок и сохраняет сводки CUDA API в `lab4/nsys_api.csv` и `lab5/nsys_api.csv`. Полные трассы находятся в `lab4/bin/lab4.nsys-rep` и `lab5/bin/lab5.nsys-rep`. Сборка PDF использует CSV и `profile.json`. Время собственных ядер измеряется через CUDA Events в отдельных временных сборках. Профилирование запускать после завершения основных замеров.

### Курсовая

Для согласования округления на CPU и GPU все сборки курсовой используют `--fmad=false`. Скрипт `measure.py` проверяет совпадение `--default` с `kp/scene.txt`, обновляет 144 пары DATA и PNG в `kp/frames`, десять иллюстраций отчёта и MP4 в `kp`. Для обновления только курсовой после сборки выполните из корня проекта

```sh
.venv/bin/python - <<'PY'
from pathlib import Path
from tempfile import TemporaryDirectory
from measure import render

with TemporaryDirectory() as tmp:
    render(Path(tmp))
PY
.venv/bin/python build_all.py
```

## Как изменить отчёт

1. Откройте lab3/report.py. В начале файла задаются номер и строки темы. Дальше идут разделы в порядке вывода.
2. Поправьте текст или значения в строках r.table. Первая строка задаёт заголовки, второй аргумент задаёт относительные ширины столбцов.
3. Для нового скриншота сохраните PNG или JPEG в lab3/assets и добавьте вызов r.image в нужном месте.
4. Запустите `python lab3/report.py` в окружении с ReportLab. Скрипт заменит lab3/lab3_report.pdf. Чтобы сохранить копию, используйте `python lab3/report.py -o draft.pdf`. Путь после -o отсчитывается от текущей рабочей директории.

Общие ФИО, группа, преподаватель и год задаются в report_template.py. Там же меняются шрифты, поля, титульная страница и нумерация. Для отдельной сборки курсовой запустите `python kp/report.py`. Иллюстрации курсовой хранятся в GPU-reports/coursework/assets.

## Пример вставки перед вызовом r.cli()

```python
r.head("Результаты")
r.sub("Проверка корректности")
r.p("Контрольный пример для трёх элементов.")
r.markup("Длина вектора меньше 2<super>25</super>.")
r.code("./lab1 < input.txt")
r.table([["Индекс", "Минимум"], ["0", "1"], ["1", "2"]], [1, 2])
r.image("assets/run.png", "Рисунок 1. Вывод программы", width=380)
r.pair("assets/input.png", "assets/output.png", "До и после обработки")
r.note("Значения приведены в миллисекундах.")
r.page()
r.head("Приложение")
r.listing("lab1.cu")
```

Вставляйте только нужные вызовы до блока `if __name__ == "__main__"`. Пути к изображениям и листингам отсчитываются от report.py. Для r.listing положите рядом свой исходник в UTF-8. r.p принимает обычный текст, r.markup поддерживает разметку ReportLab. Для автопереноса страниц удалите ненужные r.page().

Для новой лабораторной скопируйте каталог lab1 в lab6, измените номер, тему и содержимое report.py. Удалите скопированный PDF. Скрипт build_all.py подхватит новый каталог автоматически.
