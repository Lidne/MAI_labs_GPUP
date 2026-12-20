"""Совместимость с прежним расположением генератора курсовой."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from kp.report import r

if __name__ == "__main__":
    if len(sys.argv) == 1:
        r.build(Path(__file__).with_name('kp_variant10_report.pdf'))
    else:
        r.cli()
