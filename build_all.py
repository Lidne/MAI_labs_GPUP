"""Сборка всех лабораторных. Курсовая запускается отдельно."""
from pathlib import Path
import subprocess
import sys


def main():
    root = Path(__file__).resolve().parent
    for script in sorted(root.glob("lab[0-9]*/report.py")):
        subprocess.run([sys.executable, str(script)], check=True)


if __name__ == "__main__":
    main()
