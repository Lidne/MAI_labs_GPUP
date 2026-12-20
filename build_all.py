"""Сборка лабораторных и курсовой по сохранённым замерам."""
from pathlib import Path
import shutil
import subprocess
import sys


def main():
    root = Path(__file__).resolve().parent
    for script in sorted(root.glob("lab[0-9]*/report.py")):
        subprocess.run([sys.executable, str(script)], check=True)

    subprocess.run([sys.executable, str(root / 'kp/report.py')], check=True)
    shutil.copyfile(root / 'kp/kp_report.pdf', root / 'GPU-reports/coursework/kp_variant10_report.pdf')


if __name__ == "__main__":
    main()
