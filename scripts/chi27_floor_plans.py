"""Turn the venue's floor plan PDF into the images the CHI 2027 prototype's Map view shows.

The PDF (CCIB-Floorplans.pdf, from the venue) has one A4 landscape page per
floor. Each page becomes static/chi27_assets/floors/<key>.webp, 2000px wide;
apps/chi27.py matches a floor of the programme export to its image by name
(_FLOOR_PLAN_KEYS there must list the same keys).

Needs pdftoppm (poppler) and magick (ImageMagick) on the PATH.

    python scripts/chi27_floor_plans.py ~/Downloads/CCIB-Floorplans.pdf
"""
import subprocess
import sys
import tempfile
from pathlib import Path

# page number in the PDF -> image name
PAGES = {
    1: "p0",
    2: "m1",
    3: "p1",
    4: "m2",
    5: "p2",
    6: "auditorium-lower",
    7: "auditorium-upper",
}
WIDTH = 2000
QUALITY = 80
OUT_DIR = Path(__file__).resolve().parent.parent / "static" / "chi27_assets" / "floors"


def main(pdf):
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(["pdftoppm", "-png", "-scale-to-x", str(WIDTH), "-scale-to-y", "-1",
                        str(pdf), str(Path(tmp) / "page")], check=True)
        for page, key in PAGES.items():
            src = Path(tmp) / f"page-{page}.png"
            out = OUT_DIR / f"{key}.webp"
            subprocess.run(["magick", str(src), "-quality", str(QUALITY), str(out)], check=True)
            print(f"page {page} -> {out.name} ({out.stat().st_size // 1024} KB)")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(Path(sys.argv[1]).expanduser())
