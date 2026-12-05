"""CHIlighter: a phone-first conference program for CHI 2027.

Run with `uv run app.py`, then open http://localhost:5001.
"""
import os
import sys
from pathlib import Path

from fasthtml.common import *

# The program data is not part of the repository (see "Program data" in README.md).
PROGRAM = Path(__file__).parent / "data" / "chi2026_data" / "CHI_2026_program.min.json"
if not PROGRAM.exists():
    sys.exit(f'Program data not found: {PROGRAM}\nSee "Program data" in README.md.')

from apps.chi27 import setup_routes as setup_chi27

app, rt = fast_app(static_path="static")
setup_chi27(app, rt)


# Every page of the app lives under /chi27.
@rt("/")
def get():
    return RedirectResponse("/chi27", status_code=302)


if __name__ == "__main__":
    serve(port=int(os.environ.get("PORT", 5001)))
