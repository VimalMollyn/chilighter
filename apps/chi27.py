"""CHI 2027 program redesign — phone-first prototype running on CHI 2026 data.

Planned views: Conference (home), Day, Session, Content, Author, Affiliation,
Settings (onboarding), Global Search. Only the Conference View is built so far;
the others are placeholder pages.

State (starred items, toggles, later keywords) lives in localStorage — no login.
"""
import gzip
import hashlib
import json
import math
import re
import unicodedata
from html import escape as _esc
from urllib.parse import quote, urlencode
from collections import Counter
import itertools
from datetime import datetime, timedelta, timezone
from pathlib import Path
from zoneinfo import ZoneInfo

from fasthtml.common import *
from starlette.responses import FileResponse, HTMLResponse, Response

_DATA_DIR = Path(__file__).parent.parent / "data" / "chi2026_data"
DATA_PATH = _DATA_DIR / "CHI_2026_program.min.json"
THUMBS_DIR = _DATA_DIR / "thumbs"

# The CHI 2027 logo, from the conference's own site
# (chi2027.acm.org/wp-content/themes/chi2027-custom/images/big-banner-logo2.svg),
# with the "May 10-14 | Pittsburgh" line under it removed and the image cropped
# to the "CHI 27" mark.
# Kept in static/ so it deploys with the code; served gzipped from
# /chi27/assets/<name> with a content hash in the address.
# (No ".svg" in that address: FastHTML's own static-file route claims every
# path ending in a file extension it knows.)
_ASSET_DIR = Path(__file__).resolve().parent.parent / "static" / "chi27_assets"
_ASSETS = {}    # name -> (gzipped bytes, version)
for _name in ("logo",):
    if (_ASSET_DIR / f"chi27-{_name}.svg").exists():
        _gz = gzip.compress((_ASSET_DIR / f"chi27-{_name}.svg").read_bytes(), 6)
        _ASSETS[_name] = (_gz, hashlib.md5(_gz).hexdigest()[:10])


def _asset(name):
    return f"/chi27/assets/{name}?v={_ASSETS[name][1]}" if name in _ASSETS else ""


# Floor plans for the Map view, from the venue's own PDF (CCIB-Floorplans.pdf,
# one A4 landscape page per floor): scripts/chi27_floor_plans.py turns each page
# into static/chi27_assets/floors/<key>.webp, 2000px wide. A floor of the
# programme export is matched to its page by a word in its name ("Convention
# Centre - P1", "Auditorium - Lower Level"). Served from /chi27/floors/<key>
# (again no file extension in the address) with a content hash.
_FLOOR_PLAN_KEYS = (("P0", "p0"), ("P1", "p1"), ("P2", "p2"), ("M1", "m1"), ("M2", "m2"),
                    ("Lower", "auditorium-lower"), ("Upper", "auditorium-upper"))
_FLOOR_PLANS = {}   # key -> (path, version)
for _word, _key in _FLOOR_PLAN_KEYS:
    _path = _ASSET_DIR / "floors" / f"{_key}.webp"
    if _path.exists():
        _FLOOR_PLANS[_key] = (_path, hashlib.md5(_path.read_bytes()).hexdigest()[:10])


def _floor_key(name):
    """Which of our plans shows the floor called `name` ("" if none)."""
    words = name.split()
    return next((key for word, key in _FLOOR_PLAN_KEYS if word in words and key in _FLOOR_PLANS), "")


# Where each room is on its floor's page, as fractions of the page's width and
# height: the centre of the room's label in the venue's PDF (read off with
# `pdftotext -bbox`). Two small neighbouring rooms share one label there
# ("133-134"), and the programme's six "Area 1 + 2 + 3: ..." rooms are zones of
# one hall, marked at its middle (Area 2). A room is matched by a word or
# number in its name: "P1 - Room 133", "M2 - Room M211/212", "Banquet Hall".
_PLAN_SPOTS = {
    "p0": {"area": (0.522, 0.364), "entrance": (0.437, 0.616)},
    "p1": {"111": (0.589, 0.764), "112": (0.500, 0.691), "113": (0.352, 0.565), "114": (0.314, 0.536),
           "115": (0.271, 0.500), "116": (0.228, 0.465), "117": (0.172, 0.415),
           "118 119": (0.615, 0.511), "120 121": (0.658, 0.471), "122 123": (0.698, 0.434),
           "124 125": (0.733, 0.399), "127 128": (0.855, 0.465), "129 130": (0.821, 0.505),
           "131 132": (0.782, 0.547), "133 134": (0.746, 0.594)},
    "p2": {"211": (0.560, 0.699), "212": (0.467, 0.633), "banquet": (0.292, 0.460)},
    "m1": {"vip": (0.628, 0.780)},
    "m2": {"211 212": (0.536, 0.577), "213 214": (0.427, 0.500), "215 216": (0.380, 0.466),
           "217": (0.349, 0.450), "218": (0.302, 0.414), "219 220": (0.290, 0.398), "221": (0.264, 0.388)},
    "auditorium-lower": {"auditorium": (0.658, 0.518)},
}
# The title strip across the top of every page (184 of 1414px), which the Map
# view's cards leave out (see .floor-plan-page in the styles).
_PLAN_STRIP = 184 / 1414


def _room_spot(key, name):
    """(x, y) of the room called `name` on the page of the floor `key`, or None."""
    words = set(re.findall(r"[a-z]+|[0-9]+", name.lower()))
    return next((spot for label, spot in _PLAN_SPOTS.get(key, {}).items() if words & set(label.split())), None)

# First-page thumbnails, named by DOI: "10.1145_3772318.3793420.avif"
_THUMB_FILES = (
    {p.name for p in THUMBS_DIR.iterdir() if p.suffix == ".avif"}
    if THUMBS_DIR.exists() else set()
)


def _thumb(doi):
    if not doi:
        return None
    name = doi.rsplit("doi.org/", 1)[-1].replace("/", "_") + ".avif"
    return name if name in _THUMB_FILES else None


# ---------------------------------------------------------------------------
# Load data once at import
# ---------------------------------------------------------------------------
with open(DATA_PATH) as f:
    _raw = json.load(f)

_timeslots = {ts["id"]: ts for ts in _raw["timeSlots"]}
_rooms = {r["id"]: r["name"] for r in _raw["rooms"]}
_contents = {c["id"]: c for c in _raw["contents"]}
_type_names = {ct["id"]: ct["name"] for ct in _raw["contentTypes"]}

_TYPE_SHORT = {
    "Plenary and Keynote": "Keynote",
    "Interactive Demos": "Demos",
    "Student Research Competition": "SRC",
    "Student Mentoring Program": "Mentoring",
    "SIGCHI Awards": "Awards",
}


# The pruned export has no abstracts, affiliations or floor maps. The Content
# View reads those from the full export when it is present next to it; without
# it the page still works, just without those parts.
FULL_PATH = _DATA_DIR / "CHI_2026_program.json"
_DETAILS = {}      # content id -> {"abstract": str, "people": [(person id, name, [institutions])], "award": str | None}
_AWARD_KINDS = {"BEST_PAPER": "best", "HONORABLE_MENTION": "hm"}
_ROOM_MAPS = {}    # room id -> floor map image URL
_FLOORS = []       # the venue's floors in order: {"id", "name", "key", "plan", "img", "rooms": [room id]}
_ROOM_FLOOR = {}   # room id -> floor id


def _institutions(author):
    """Every institution an author lists on a paper, in the order given (some
    list two), each once."""
    found = {}
    for af in author.get("affiliations", []):
        name = (af.get("institution") or "").strip()
        if name:
            found.setdefault(name.lower(), name)
    return list(found.values())


if FULL_PATH.exists():
    with open(FULL_PATH) as f:
        _full = json.load(f)
    _people = {
        p["id"]: " ".join(x for x in (p.get("firstName"), p.get("middleInitial"), p.get("lastName")) if x)
        for p in _full.get("people", [])
    }
    for _c in _full.get("contents", []):
        _DETAILS[_c["id"]] = {
            "abstract": (_c.get("abstract") or "").strip(),
            "people": [
                (a["personId"], _people.get(a["personId"], ""), _institutions(a))
                for a in _c.get("authors", []) if _people.get(a.get("personId"))
            ],
            "award": _AWARD_KINDS.get(_c.get("award")),
        }
    # (floor names carry their order as a prefix: "3. Convention Centre - P1")
    # "plan" is our own picture of the floor ("key" says which, see _floor_key),
    # "img" the export's (smaller, on files.sigchi.org), used only where we have
    # none of our own.
    for _fl in sorted(_full.get("floors", []), key=lambda x: x.get("name", "")):
        _fname = re.sub(r"^\d+\.\s*", "", _fl.get("name", ""))
        _fkey, _img = _floor_key(_fname), _fl.get("mapImageUrl") or ""
        _plan = f"/chi27/floors/{_fkey}?v={_FLOOR_PLANS[_fkey][1]}" if _fkey else ""
        if not (_plan or _img):
            continue
        _FLOORS.append({"id": _fl["id"], "name": _fname, "key": _fkey, "plan": _plan, "img": _img,
                        "rooms": list(_fl.get("roomIds", []))})
        for _rid in _fl.get("roomIds", []):
            _ROOM_MAPS[_rid] = _plan or _img
            _ROOM_FLOOR[_rid] = _fl["id"]
    del _full, _people


def _wall(ms):
    """Timestamps encode venue wall-clock time as if UTC; keep them naive."""
    return datetime.fromtimestamp(ms / 1000, tz=timezone.utc).replace(tzinfo=None)


def _item(cid):
    c = _contents.get(cid)
    if not c:
        return None
    type_name = _type_names.get(c.get("typeId"), "")
    return {
        "id": cid,
        "title": c["title"],
        "type": type_name,
        "authors": c.get("authors", []),
        "doi": c.get("doi", ""),
        "thumb": _thumb(c.get("doi", "")),
        # Best Paper / Honorable Mention, from the full export (the pruned one has no awards).
        "award": _DETAILS.get(cid, {}).get("award"),
    }


# date -> list of session dicts
_days = {}


def _add(sid, name, start_ms, end_ms, room_id, content_ids):
    start, end = _wall(start_ms), _wall(end_ms)
    items = [i for i in map(_item, content_ids) if i]
    types = Counter(i["type"] for i in items if i["type"])
    _days.setdefault(start.date(), []).append({
        "sid": sid,
        "name": name,
        "start": start,
        "end": end,
        "room": _rooms.get(room_id, ""),
        "room_id": room_id,
        "room_map": _ROOM_MAPS.get(room_id, ""),
        "type": types.most_common(1)[0][0] if types else "Event",
        "items": items,
    })


# The pruned export drops session ids, so sessions are addressed by position.
for _n, _s in enumerate(_raw["sessions"]):
    _ts = _timeslots.get(_s.get("timeSlotId"))
    if _ts:
        _add(f"s{_n}", _s["name"], _ts["startDate"], _ts["endDate"],
             _s.get("roomId"), _s.get("contentIds", []))
for _e in _raw["events"]:
    if _e.get("startDate") and _e.get("endDate"):
        _add(f"e{_e['id']}", _e["name"], _e["startDate"], _e["endDate"],
             _e.get("roomId"), _e.get("contentIds", []))

DAYS = []
for _date, _sessions in sorted(_days.items()):
    _sessions.sort(key=lambda x: (x["start"], x["end"], x["name"]))
    DAYS.append({
        "date": _date,
        "start": min(x["start"] for x in _sessions),
        "end": max(x["end"] for x in _sessions),
        "sessions": _sessions,
        "content_ids": [i["id"] for x in _sessions for i in x["items"]],
    })

# Exact time of each item within its session (same rules as apps/chi.py):
# Paper/Journals talks are fixed 12-minute slots; a single item spans the whole
# session; other small multi-item sessions divide the window evenly. Big
# browse-at-will sessions (posters, demos) get no per-item time.
_TALK_MINUTES = 12
_TALK_TYPES = {"Paper", "Journals"}
_MAX_TIMED_ITEMS = 8

for _sess in [x for d in DAYS for x in d["sessions"]]:
    _items, _start, _end = _sess["items"], _sess["start"], _sess["end"]
    for _idx, _it in enumerate(_items):
        if len(_items) == 1:
            _it["start"], _it["end"] = _start, _end
        elif _it["type"] in _TALK_TYPES:
            _a = min(_start + timedelta(minutes=_TALK_MINUTES * _idx), _end)
            _it["start"], _it["end"] = _a, min(_a + timedelta(minutes=_TALK_MINUTES), _end)
        elif len(_items) <= _MAX_TIMED_ITEMS:
            _step = (_end - _start) / len(_items)
            _it["start"], _it["end"] = _start + _step * _idx, _start + _step * (_idx + 1)
        else:
            _it["start"] = _it["end"] = None

# The prototype pretends it is mid-conference so "Now" has something to jump to.
# This is the default start; the user can pick another day and time in Settings
# (kept in the browser as chi27.now). The clock then runs on at normal speed
# (see chi27Now in _JS_NAV). ?now=2026-04-15T11:00 is a fixed override.
_mid = DAYS[len(DAYS) // 2]["date"] if DAYS else datetime.now().date()
DEFAULT_NOW = f"{_mid.isoformat()}T11:00"

_FMT = "%Y-%m-%dT%H:%M"


_HEAT_COL_MAX = 8  # longer sessions (the 111 "Video Presentations (Papers)") become a patch of squares


def _heat_cells(items):
    # Colour comes from the client (scores live on the device).
    return "".join(f'<i data-id="{i["id"]}"></i>' for i in items)


def _heat_col(x, inner, cls="heat-col", style=""):
    """One session in the heatmap. The column carries the session's id, kind and
    name: with a mouse, hovering picks out the whole column and a click opens
    the session (single papers are not targets here)."""
    kind = _TYPE_SHORT.get(x["type"], x["type"])
    style = f' style="{style}"' if style else ""
    return (f'<span class="{cls}"{style} data-sid="{x["sid"]}" data-k="{_esc(kind, quote=True)}" '
            f'data-t="{_esc(x["name"], quote=True)}">{inner}</span>')


_HEAT_ROWS = 7      # a stripe-only block is as tall as a seven-talk session


def _heat_stripe(x):
    """A session that is neither a list of timed talks nor a long list of items
    (workshop, panel, meet-up, keynote...): one long vertical stripe for the
    whole time block. The client colours it by its best-matching item."""
    ids = ",".join(str(i["id"]) for i in x["items"])
    return _heat_col(x, f'<i class="s" data-ids="{ids}"></i>')


_HEAT_KINDS = {
    "Paper": "Papers", "Workshop": "Workshops", "Meet-Ups": "Meet-ups", "Interactive Demos": "Demos",
    "SIGCHI Awards": "Awards", "Plenary and Keynote": "Keynote", "Event": "Events",
    "Student Research Competition": "SRC", "Student Mentoring Program": "Mentoring",
}


def _heat_label(group):
    """What a time block is, in a few words: the session's own name if there is
    only one, otherwise its kinds of session ("Posters · Demos", "Workshops & more")."""
    if len(group) == 1:
        return group[0]["name"]
    kinds = [k for k, _ in Counter(x["type"] for x in group).most_common()]
    names = [_HEAT_KINDS.get(k, k) for k in kinds]
    return " · ".join(names) if len(names) <= 2 else names[0] + " & more"


def _ampm(t):
    return f"{t.hour % 12 or 12}:{t.minute:02d} {'AM' if t.hour < 12 else 'PM'}"


def _is_talks(x):
    """A session drawn as a column of cells, one per talk."""
    return x["type"] in ("Paper", "Journals") and 0 < len(x["items"]) <= _HEAT_COL_MAX


def _is_tiles(x):
    """Posters, demos and any other session too long for a column: a little
    square per item. (One stripe for the lot would take the colour of its
    single best item.)"""
    return bool((x["type"] in ("Posters", "Interactive Demos") and x["items"]) or len(x["items"]) > _HEAT_COL_MAX)


def _heatmap(d):
    """Timetable heatmap of the day: time runs down, parallel sessions run
    across. A talk session (papers, journals) is a column of cells, one per
    talk in order, coloured by score; posters, demos and other long sessions
    are a patch of little squares; every other session is one long stripe. Each of these is one
    target: the session. Time blocks holding a single plain event (lunch,
    breaks) are left out."""
    blocks = []
    for start, group in itertools.groupby(d["sessions"], key=lambda x: x["start"]):
        group = list(group)
        if len(group) == 1 and group[0]["type"] == "Event":
            continue
        talks = [x for x in group if _is_talks(x)]
        # (the little squares are packed into the block's height)
        tiles = [x for x in group if _is_tiles(x)]
        others = [x for x in group if not _is_talks(x) and not _is_tiles(x)]
        cols = "".join(_heat_col(x, _heat_cells(x["items"])) for x in talks)
        cols += "".join(_heat_stripe(x) for x in others)
        # Alone in a block the squares are as big as paper cells (7 rows); next
        # to other sessions they shrink (13 rows) so the stripes keep their width.
        alone = not talks and not others
        t_rows, t_gap, t_grow = (7, 2, 1.0) if alone else (13, 1, 0.8)
        for x in tiles:
            t_cols = -(-len(x["items"]) // t_rows)
            cols += _heat_col(x, _heat_cells(x["items"]), "heat-col heat-tiles",
                              f"flex-grow:{t_cols * t_grow:.1f};--r:{t_rows};--g:{t_gap}px")
        others = others + tiles     # (they also set the block's height, like stripes)
        # Label only the first and last row: when the block starts and ends.
        rows = max([len(x["items"]) for x in talks] + ([_HEAT_ROWS] if others else []))
        end = max(x["end"] for x in group)
        labels = [_ampm(start)] + [""] * (rows - 2) + [_ampm(end)] * (rows > 1)
        times = "".join(f"<span>{t}</span>" for t in labels)
        blocks.append(f'<div class="heat-block" data-t="{start:%H%M}" data-e="{end:%H%M}">'
                      f'<span class="heat-time">{times}</span>'
                      f'<span class="heat-cols">{cols}'
                      f'<b class="heat-label">{_esc(_heat_label(group))}</b></span></div>')
    return Div(NotStr("".join(blocks)), cls="heat", aria_hidden="true") if blocks else ""


def _day_row(d):
    date = d["date"]
    return A(
        Div(
            Div(
                Div(
                    Span(f"{date.strftime('%a')}, {date.strftime('%B')} {date.day}", cls="day-name"),
                    Span("Today", cls="today-pill"),
                    cls="day-name-row",
                ),
                cls="day-main",
            ),
            Span("›", cls="chev"),
            cls="day-head",
        ),
        _heatmap(d),
        href=f"/chi27/day/{date.isoformat()}",
        cls="day-row frow",
        data_date=date.isoformat(),
        data_end=d["end"].strftime(_FMT),
        data_ids=",".join(str(i) for i in d["content_ids"]),
    )


_DAY_ROWS = NotStr("".join(to_xml(_day_row(d)) for d in DAYS))

_AWARD_LABELS = {"best": "Best Paper", "hm": "Honorable Mention"}
# Award symbols: Font Awesome Free 6.7.2 solid "trophy" and "award" (path data
# unchanged). Font Awesome Free 6.7.2 by @fontawesome - https://fontawesome.com
# License - https://fontawesome.com/license/free (Icons: CC BY 4.0)
# Copyright 2024 Fonticons, Inc.
# award -> (colour, width of the icon's 512-high viewBox, path)
_AWARD_ICONS = {
    "best": ("#e0a800", 576, "M400 0L176 0c-26.5 0-48.1 21.8-47.1 48.2c.2 5.3 .4 10.6 .7 15.8L24 64C10.7 64 0 74.7 0 88c0 92.6 33.5 157 78.5 200.7c44.3 43.1 98.3 64.8 138.1 75.8c23.4 6.5 39.4 26 39.4 45.6c0 20.9-17 37.9-37.9 37.9L192 448c-17.7 0-32 14.3-32 32s14.3 32 32 32l192 0c17.7 0 32-14.3 32-32s-14.3-32-32-32l-26.1 0C337 448 320 431 320 410.1c0-19.6 15.9-39.2 39.4-45.6c39.9-11 93.9-32.7 138.2-75.8C542.5 245 576 180.6 576 88c0-13.3-10.7-24-24-24L446.4 64c.3-5.2 .5-10.4 .7-15.8C448.1 21.8 426.5 0 400 0zM48.9 112l84.4 0c9.1 90.1 29.2 150.3 51.9 190.6c-24.9-11-50.8-26.5-73.2-48.3c-32-31.1-58-76-63-142.3zM464.1 254.3c-22.4 21.8-48.3 37.3-73.2 48.3c22.7-40.3 42.8-100.5 51.9-190.6l84.4 0c-5.1 66.3-31.1 111.2-63 142.3z"),
    "hm": ("#9a9aa1", 384, "M173.8 5.5c11-7.3 25.4-7.3 36.4 0L228 17.2c6 3.9 13 5.8 20.1 5.4l21.3-1.3c13.2-.8 25.6 6.4 31.5 18.2l9.6 19.1c3.2 6.4 8.4 11.5 14.7 14.7L344.5 83c11.8 5.9 19 18.3 18.2 31.5l-1.3 21.3c-.4 7.1 1.5 14.2 5.4 20.1l11.8 17.8c7.3 11 7.3 25.4 0 36.4L366.8 228c-3.9 6-5.8 13-5.4 20.1l1.3 21.3c.8 13.2-6.4 25.6-18.2 31.5l-19.1 9.6c-6.4 3.2-11.5 8.4-14.7 14.7L301 344.5c-5.9 11.8-18.3 19-31.5 18.2l-21.3-1.3c-7.1-.4-14.2 1.5-20.1 5.4l-17.8 11.8c-11 7.3-25.4 7.3-36.4 0L156 366.8c-6-3.9-13-5.8-20.1-5.4l-21.3 1.3c-13.2 .8-25.6-6.4-31.5-18.2l-9.6-19.1c-3.2-6.4-8.4-11.5-14.7-14.7L39.5 301c-11.8-5.9-19-18.3-18.2-31.5l1.3-21.3c.4-7.1-1.5-14.2-5.4-20.1L5.5 210.2c-7.3-11-7.3-25.4 0-36.4L17.2 156c3.9-6 5.8-13 5.4-20.1l-1.3-21.3c-.8-13.2 6.4-25.6 18.2-31.5l19.1-9.6C65 70.2 70.2 65 73.4 58.6L83 39.5c5.9-11.8 18.3-19 31.5-18.2l21.3 1.3c7.1 .4 14.2-1.5 20.1-5.4L173.8 5.5zM272 192a80 80 0 1 0 -160 0 80 80 0 1 0 160 0zM1.3 441.8L44.4 339.3c.2 .1 .3 .2 .4 .4l9.6 19.1c11.7 23.2 36 37.3 62 35.8l21.3-1.3c.2 0 .5 0 .7 .2l17.8 11.8c5.1 3.3 10.5 5.9 16.1 7.7l-37.6 89.3c-2.3 5.5-7.4 9.2-13.3 9.7s-11.6-2.2-14.8-7.2L74.4 455.5l-56.1 8.3c-5.7 .8-11.4-1.5-15-6s-4.3-10.7-2.1-16zm248 60.4L211.7 413c5.6-1.8 11-4.3 16.1-7.7l17.8-11.8c.2-.1 .4-.2 .7-.2l21.3 1.3c26 1.5 50.3-12.6 62-35.8l9.6-19.1c.1-.2 .2-.3 .4-.4l43.2 102.5c2.2 5.3 1.4 11.4-2.1 16s-9.3 6.9-15 6l-56.1-8.3-32.2 49.2c-3.2 5-8.9 7.7-14.8 7.2s-11-4.3-13.3-9.7z"),
}


def _award_css():
    """One background image per award, with a thin white edge so the symbol
    stays readable on a coloured dash."""
    out = ["/*! Award icons: Font Awesome Free 6.7.2 by @fontawesome - https://fontawesome.com "
           "License - https://fontawesome.com/license/free (Icons: CC BY 4.0) Copyright 2024 Fonticons, Inc. */"]
    for award, (colour, width, d) in _AWARD_ICONS.items():
        # (explicit width and height give the image its own proportions, and the
        # element takes the same ones, so no browser can stretch it)
        svg = (f"%3Csvg xmlns='http://www.w3.org/2000/svg' width='{width + 80}' height='592' "
               f"viewBox='-40 -40 {width + 80} 592'%3E"
               f"%3Cpath fill='{colour.replace('#', '%23')}' stroke='%23fff' stroke-width='80' "
               f"stroke-linejoin='round' paint-order='stroke' d='{d}'/%3E%3C/svg%3E")
        out.append(f'.aw-{award} {{ aspect-ratio: {width + 80} / 592; '
                   f'background-image: url("data:image/svg+xml,{svg}"); }}')
    return "\n".join(out) + "\n"


_MAX_SLOTS = 80     # two rows of dashes on the widest screen; CSS clips to two rows
_GRID_SLOTS = 8     # more papers than this: equal-width dashes on a grid


def _award_icon(award):
    """Trophy (best paper) or award rosette (honorable mention); drawn by CSS, see _AWARD_ICONS."""
    return I(cls=f"aw aw-{award}", role="img", aria_label=_AWARD_LABELS[award])


def _slot(item):
    icon = _award_icon(item["award"]) if item["award"] else ""
    return Span(icon, cls="slot slot-aw" if icon else "slot", title=item["title"], data_id=item["id"])


def _session_row(sess):
    start, end = sess["start"], sess["end"]
    type_name = sess["type"]
    items = sess["items"]
    slots = [_slot(i) for i in items[:_MAX_SLOTS]]
    # Talk sessions keep fixed-size slots so papers line up across sessions;
    # other small sessions stretch their few slots across the card.
    fill = type_name not in ("Paper", "Journals") and len(items) <= _GRID_SLOTS
    if len(items) > _GRID_SLOTS:
        # Big sessions (posters, demos): every dash the same size, at most two
        # rows, with the total alongside because not all of them fit.
        slot_row = Div(Div(*slots, cls="slot-grid"),
                       Span(f"{len(items)} total", cls="slot-more") if len(items) > 24 else "",
                       cls="slots-many")
    else:
        slot_row = Div(*slots, cls="slots slots-fill" if fill else "slots") if slots else ""
    return A(
        Div(
            Span(f"{start:%H:%M}", cls="sess-time"),
            Span(_TYPE_SHORT.get(type_name, type_name), cls="sess-type"),
            Span(sess["room"], cls="sess-room"),
            cls="sess-meta",
        ),
        Div(sess["name"], cls="sess-title"),
        slot_row,
        href=f"/chi27/session/{sess['sid']}",
        cls="sess frow",
        data_t=f"{start:%H%M}",
        data_end=max(start, end).strftime(_FMT),
        data_ids=",".join(str(i["id"]) for i in items),
        data_sid=sess["sid"],
    )


def _day_list(day):
    groups = []
    for start, group in itertools.groupby(day["sessions"], key=lambda x: x["start"]):
        # a small time heading wherever a new time slot begins
        groups.append(Div(Div(_ampm(start), cls="time-break"), *[_session_row(x) for x in group],
                          cls="time-group"))
    return NotStr(to_xml(Div(*groups, id="row-list", cls="sess-list")))


_DAY_LISTS = {d["date"].isoformat(): _day_list(d) for d in DAYS}
_SESSIONS = {x["sid"]: x for d in DAYS for x in d["sessions"]}
# The most talks in any paper or journal session (7 in 2026): a talk's dash in
# the Day view is that fraction of the row, so the fullest sessions fill it.
_TALK_COLS = max([len(x["items"]) for x in _SESSIONS.values()
                  if x["type"] in ("Paper", "Journals") and len(x["items"]) <= _GRID_SLOTS] or [7])

# content id -> (item, session). An item can sit in several sessions (e.g. its
# talk session and a big video-presentations event); the smallest one wins,
# since that is where it is actually presented.
_CONTENT = {}
for _x in sorted(_SESSIONS.values(), key=lambda x: len(x["items"]), reverse=True):
    for _it in _x["items"]:
        _CONTENT[_it["id"]] = (_it, _x)

# ---------------------------------------------------------------------------
# On-device keyword matching. The Settings page downloads this index once and
# scores every paper against the user's keywords in the browser; the scores
# are kept in localStorage, so no other page needs it.
# Text is normalised the same way on both sides: lower-case, anything that is
# not a letter or digit becomes a space, simple plurals lose their "s".
# ---------------------------------------------------------------------------
def _stem(w):
    """Fold plurals: devices→device, watches→watch, technologies→technology.
    Must stay identical to `stem` in the settings script."""
    if len(w) <= 3 or w.endswith(("ss", "is", "us")):
        return w
    if len(w) > 4 and w.endswith("ies"):
        return w[:-3] + "y"
    if w.endswith(("ches", "shes", "xes", "zes", "sses")):
        return w[:-2]
    return w[:-1] if w.endswith("s") else w


def _norm_text(text):
    """Lower-case, accents folded (so "Jurgen" finds "Jürgen"), plurals folded.
    Must stay identical to `norm` in the settings script."""
    text = re.sub("[\u0300-\u036f]", "", unicodedata.normalize("NFD", (text or "").lower()))
    return " ".join(_stem(w) for w in re.sub(r"[^a-z0-9]+", " ", text).split())


def _index_fields(cid, strong):
    """What a keyword can match besides a paper's title and abstract, as
    normalised fields joined by "|". Strong fields count like the title: each
    author's name and each affiliation. Weak ones count like the abstract: the
    session's name, the kind of content and the award."""
    item, sess = _CONTENT[cid]
    if strong:
        fields = list(item["authors"]) + [inst for _, _, insts in _DETAILS.get(cid, {}).get("people", []) for inst in insts]
    else:
        fields = [sess["name"], item["type"] or sess["type"], _AWARD_LABELS.get(item["award"], "")]
    return "|".join(dict.fromkeys(f for f in map(_norm_text, fields) if f))


_INDEX_IDS = sorted(_CONTENT)
_INDEX_GZ = gzip.compress(json.dumps({
    "ids": _INDEX_IDS,
    "t": [_norm_text(_CONTENT[c][0]["title"]) for c in _INDEX_IDS],
    "a": [_norm_text(_DETAILS.get(c, {}).get("abstract", "")) for c in _INDEX_IDS],
    "m": [_index_fields(c, True) for c in _INDEX_IDS],     # authors | affiliations
    "x": [_index_fields(c, False) for c in _INDEX_IDS],    # session | type | award
}, separators=(",", ":")).encode(), 6)

# Both data files are fetched with a content hash in the URL, so browsers can
# cache them for a long time and still pick up a new programme immediately.
_INDEX_V = hashlib.md5(_INDEX_GZ).hexdigest()[:10]

# The CHI keyword list, for the topic picker (the walk-through and Settings):
# areas of CHI to tap instead of typing keywords. apps/chi27_topics.txt says
# how it is written. A topic is kept as one keyword that stands for all of its
# terms; a term written "^word" only counts in titles and session names.
# SWITCHED OFF for now (saved for later): with _TOPICS_ON False the list is not
# loaded, so Settings has no Topics card and the walk-through no topics step;
# everything else about it is still in place. Set it to True to bring it back.
_TOPICS_ON = False
_TOPICS_PATH = Path(__file__).resolve().parent / "chi27_topics.txt"
_TOPIC_AREAS = []    # [(area, [{"id", "name", "terms": [...]}])]
if _TOPICS_ON and _TOPICS_PATH.exists():
    for _line in _TOPICS_PATH.read_text().splitlines():
        _line = _line.strip()
        if not _line or _line.startswith(";"):
            continue
        if _line.startswith("#"):
            _TOPIC_AREAS.append((_line[1:].strip(), []))
            continue
        _parts = [x.strip() for x in _line.split("|")]
        if len(_parts) != 3 or not _TOPIC_AREAS:
            continue
        _TOPIC_AREAS[-1][1].append({
            # (an id that stays the same if topics are added or reordered)
            "id": "t" + hashlib.md5(f"{_TOPIC_AREAS[-1][0]}|{_parts[0]}".encode()).hexdigest()[:6],
            "name": _parts[0],
            "terms": list(dict.fromkeys(t.strip() for t in ";".join(_parts[1:]).split(";") if t.strip())),
        })
_TOPICS_JSON = json.dumps({t["id"]: [t["name"], t["terms"]] for _, _ts in _TOPIC_AREAS for t in _ts},
                          separators=(",", ":"))

# The walk-through shows the week view on a little phone, coloured for an
# imaginary attendee: these keywords, at this moment of the conference
# (mid-morning on the fourth day, so the "Now" line is in view).
_DEMO_KEYWORDS = ("haptics", "wearables", "virtual reality", "gesture")
_DEMO_CACHE = {}
# On the two days that are in view on that phone (the third and fourth), what is
# coloured is not left to the keywords: it is copied, cell by cell, from a real
# attendee's week view (a screenshot the organisers supplied), so the picture
# reads as theirs did - one paper session lit from top to bottom, and a red
# workshop in each afternoon block, in different places.
# day (0 = first) -> time block ("HHMM" it starts) -> what is coloured in it:
#   "cells":   {(column, row): tier}  the block's paper sessions in order, and
#              the talks in each, both counted from 1
#   "stripes": {n: tier}              the n-th of its workshop-like sessions
# Tiers: "m" yellow, "w" orange, "h" red. The little squares (posters, demos)
# on those days, and everything on the other days, follow the keywords.
_DEMO_PICTURE = {
    2: {
        "0900": {"cells": {(6, 1): "h", (22, 1): "w", (1, 2): "w", (8, 2): "w", (9, 2): "w", (10, 2): "w",
                           (22, 2): "h", (1, 3): "h", (22, 3): "h", (9, 4): "h", (16, 4): "h", (22, 4): "w",
                           (4, 5): "h", (22, 6): "w", (6, 7): "w", (9, 7): "m"}},
        "1115": {"cells": {(11, 1): "m", (5, 2): "w", (11, 2): "m", (11, 3): "m", (7, 4): "w", (4, 5): "w",
                           (7, 5): "h", (11, 5): "m", (16, 5): "m", (25, 5): "w", (11, 6): "m", (11, 7): "m",
                           (24, 7): "w"}},
        # (one workshop, running through both afternoon blocks: 11th in the first, 14th in the second)
        "1415": {"stripes": {11: "h"}},
        "1630": {"stripes": {14: "h"}},
    },
    3: {
        "0900": {"cells": {(4, 1): "w", (12, 2): "h", (15, 2): "w", (18, 2): "w", (9, 3): "w", (18, 4): "m",
                           (22, 4): "m", (5, 5): "w", (12, 5): "w"}},
        "1115": {"cells": {(5, 1): "h", (11, 1): "w", (16, 1): "m", (6, 2): "w", (9, 2): "h", (16, 2): "m",
                           (12, 3): "m", (16, 3): "m", (16, 4): "m", (5, 5): "w", (16, 5): "m", (2, 6): "w",
                           (16, 6): "m", (22, 6): "m", (16, 7): "m"}},
    },
}
# (a score inside each colour's default range: yellow 1-4, orange 4-7, red 7-10)
_DEMO_TIER_SCORE = {"m": 25, "w": 55, "h": 85}


def _demo_scores():
    """Scores for _DEMO_KEYWORDS, worked out like the settings script does
    (computeScores there): title, author or affiliation hits count double,
    rarer keywords count more, and any match scores 30-100."""
    if "scores" in _DEMO_CACHE:
        return _DEMO_CACHE["scores"]
    ix = json.loads(gzip.decompress(_INDEX_GZ))
    n = len(ix["ids"])
    title = [f" {x} " for x in ix["t"]]
    abstract = [f" {x} " for x in ix["a"]]
    strong = [[f" {f} " for f in x.split("|")] if x else [] for x in ix["m"]]
    weak = [[f" {f} " for f in x.split("|")] if x else [] for x in ix["x"]]

    def in_field(field, term, words):
        return f" {term} " in field or (len(words) > 1 and all(f" {w} " in field for w in words))

    raw = [0.0] * n
    for kw in _DEMO_KEYWORDS:
        term = _norm_text(kw)
        words = term.split()
        twice, once = [], []
        for i in range(n):
            if in_field(title[i], term, words) or any(in_field(f, term, words) for f in strong[i]):
                twice.append(i)
            elif f" {term} " in abstract[i] or any(in_field(f, term, words) for f in weak[i]):
                once.append(i)
        df = len(twice) + len(once)
        if not df:
            continue
        w = math.log(1 + n / df)
        for i in twice:
            raw[i] += 2 * w
        for i in once:
            raw[i] += w
    nonzero = sorted((x for x in raw if x > 0), reverse=True)
    scores = {}
    if nonzero:
        ref = nonzero[min(len(nonzero) - 1, n // 100)] or nonzero[0]
        scores = {ix["ids"][i]: round(30 + 70 * min(1, raw[i] / ref) ** 1.4) for i in range(n) if raw[i] > 0}
    # The days in view: talks and workshops as in _DEMO_PICTURE, nothing else.
    # (First everything there is cleared, then the picture is put in: a workshop
    # that runs through two time blocks is one item listed in both, so colouring
    # it in one block colours it in the other - at another place along the row,
    # as the blocks do not hold the same sessions.)
    picture = {}
    for at, blocks in _DEMO_PICTURE.items():
        if at >= len(DAYS):
            continue
        for start, group in itertools.groupby(DAYS[at]["sessions"], key=lambda x: x["start"]):
            group = list(group)
            talks = [x for x in group if _is_talks(x)]
            others = [x for x in group if not _is_talks(x) and not _is_tiles(x)]
            for x in talks + others:
                for item in x["items"]:
                    scores.pop(item["id"], None)
            # (the little squares: a sprinkle of the keywords' matches, in all three
            # colours, as sparse as in the attendee's own picture)
            for x in group:
                if _is_tiles(x):
                    for item in x["items"]:
                        if scores.pop(item["id"], None) and item["id"] % 4 == 0:
                            picture[item["id"]] = _DEMO_TIER_SCORE["mwh"[item["id"] % 3]]
            want = blocks.get(f"{start:%H%M}", {})
            for (col, row), tier in want.get("cells", {}).items():
                if col <= len(talks) and row <= len(talks[col - 1]["items"]):
                    picture[talks[col - 1]["items"][row - 1]["id"]] = _DEMO_TIER_SCORE[tier]
            for nth, tier in want.get("stripes", {}).items():
                if nth <= len(others) and others[nth - 1]["items"]:
                    picture[others[nth - 1]["items"][0]["id"]] = _DEMO_TIER_SCORE[tier]
    scores.update(picture)
    _DEMO_CACHE["scores"] = scores
    return scores

# person id -> {"name", "insts" (every affiliation they list on any of their
# papers, the one on most papers first), "cids" in programme order}
_AUTHORS = {}
for _cid in sorted(_CONTENT, key=lambda c: (_CONTENT[c][0]["start"] or _CONTENT[c][1]["start"], c)):
    for _pid, _name, _insts in _DETAILS.get(_cid, {}).get("people", []):
        _a = _AUTHORS.setdefault(_pid, {"name": _name, "insts": Counter(), "cids": []})
        _a["cids"].append(_cid)
        _a["insts"].update(_insts)
for _a in _AUTHORS.values():
    _a["insts"] = [_inst for _inst, _ in _a["insts"].most_common()]

# affiliation key (lower-cased name) -> {"name", "cids" in programme order, "people": {pid: papers}}
# Affiliations are matched on the exact institution string from the export,
# so differently-spelled names of one institution are separate entries.
_AFFS = {}
for _cid in sorted(_CONTENT, key=lambda c: (_CONTENT[c][0]["start"] or _CONTENT[c][1]["start"], c)):
    for _pid, _name, _insts in _DETAILS.get(_cid, {}).get("people", []):
        for _inst in _insts:      # someone with two affiliations counts for both
            _f = _AFFS.setdefault(_inst.lower(), {"name": _inst, "cids": [], "people": Counter()})
            if _cid not in _f["cids"][-1:]:
                _f["cids"].append(_cid)
            _f["people"][_pid] += 1

# Global Search runs on the device too: the Search page downloads this once
# (display titles, authors and where each paper is) and filters it as you type.
_SEARCH_SESSIONS = sorted(_SESSIONS.values(), key=lambda x: (x["start"], x["name"]))
_SEARCH_GZ = gzip.compress(json.dumps({
    # [sid, name, "Wed 11:15", room, type]
    "sessions": [[x["sid"], x["name"], f"{x['start']:%a %H:%M}", x["room"], _TYPE_SHORT.get(x["type"], x["type"])]
                 for x in _SEARCH_SESSIONS],
    # [id, title, authors, sid of the session it is presented in,
    #  award: 0 none / 1 best paper / 2 honorable mention,
    #  its own start and end time ("11:39", "11:51") or "", its DOI ("10.1145/…") or ""]
    "papers": [[c, _CONTENT[c][0]["title"], ", ".join(_CONTENT[c][0]["authors"]), _CONTENT[c][1]["sid"],
                {"best": 1, "hm": 2}.get(_CONTENT[c][0]["award"], 0),
                f'{_CONTENT[c][0]["start"]:%H:%M}' if _CONTENT[c][0]["start"] else "",
                f'{_CONTENT[c][0]["end"]:%H:%M}' if _CONTENT[c][0]["end"] else "",
                (_CONTENT[c][0]["doi"] or "").rsplit("doi.org/", 1)[-1]]
               for c in _INDEX_IDS],
    # the date behind each day name used in the session times above
    "days": {f"{d['date']:%a}": d["date"].isoformat() for d in DAYS},
    # [person id, name, affiliations ("A; B"), number of papers]
    "authors": [[pid, a["name"], "; ".join(a["insts"]), len(a["cids"])] for pid, a in _AUTHORS.items()],
    # [name, number of papers, number of people]
    "affiliations": [[f["name"], len(f["cids"]), len(f["people"])] for f in _AFFS.values()],
}, separators=(",", ":"), ensure_ascii=False).encode(), 6)

_SEARCH_V = hashlib.md5(_SEARCH_GZ).hexdigest()[:10]

_RIBBON_PATH = '<path d="M1 0h8v15l-4-3.2L1 15z"/>'


_MAX_AUTHORS = 6


def _author_line(names):
    """Author list for a paper card: more than six becomes the first six, et al."""
    if len(names) > _MAX_AUTHORS:
        return ", ".join(names[:_MAX_AUTHORS]) + ", et al."
    return ", ".join(names)


def _rim(cid):
    """Where on its 15-second way round an award card's border starts: different
    for every paper and the same on every visit (so nothing jumps on a reload).
    The Starred page's script uses the same sum."""
    return f"--rim:-{int(cid) * 7919 % 1500 / 100:g}s"


def _paper_row(item, sess=None):
    """One paper card: score strip, details, thumbnail. In the Session View it
    shows the talk time; pass `sess` (Author View) to show day, time and
    session instead."""
    award = item["award"]
    start, end = item["start"], item["end"]
    time_str = ""
    if sess:
        at = start or sess["start"]
        time_str = f"{at:%a %H:%M} · {sess['name']}"
    elif start:
        time_str = f"{start:%H:%M}" if end <= start else f"{start:%H:%M}–{end:%H:%M}"
    thumb = ""
    if item["thumb"]:
        # (an award winner's symbol sits on the picture's top right corner)
        thumb = Div(Img(src=f"/chi27/thumbs/{item['thumb']}", alt="", loading="lazy", decoding="async"),
                    Span(_award_icon(award), cls="thumb-award") if award else "",
                    cls="paper-thumb")
    return A(
        Div(
            Span("", cls="score-num"),
            # (the card is a link, so this is a span acting as a button; the
            # script stars the paper and stops the link from opening)
            Span(_ICON_STAR, cls="paper-star", role="button", tabindex="0",
                 aria_label="Star this paper", aria_pressed="false"),
            cls="paper-score",
            title="Score out of 10: how well this matches your keywords",
        ),
        Div(
            Div(
                Span(time_str, cls="paper-time") if time_str else "",
                # (the award's name, in words; its symbol is the badge on the picture)
                Span(_AWARD_LABELS[award], cls=f"paper-award award-{award}") if award else "",
                cls="paper-meta",
            ),
            Div(item["title"], cls="paper-title"),
            Div(_author_line(item["authors"]), cls="paper-authors") if item["authors"] else "",
            cls="paper-body",
        ),
        thumb,
        href=f"/chi27/content/{item['id']}",
        cls="paper frow" + (f" award award-{award}" if award else ""),
        **({"style": _rim(item["id"])} if award else {}),
        data_start=start.strftime(_FMT) if start else "",
        data_end=end.strftime(_FMT) if end else "",
        data_ids=str(item["id"]),
    )


_ICON_STAR = NotStr(
    '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3.2l2.7 5.6 6.1.8-4.5 4.3 1.1 6.1L12 17.1 6.6 20l1.1-6.1L3.2 9.6l6.1-.8z"/></svg>'
)
# "Starred" in the bottom bar: a small star beside a list (the plain star is the star/unstar button)
_ICON_STARRED = NotStr(
    '<svg viewBox="0 0 24 24" aria-hidden="true">'
    '<path fill="currentColor" stroke-width="1" d="M7.5 6.3l1.4 3.7 4 .2-3.1 2.5 1 3.8-3.3-2.2-3.3 2.2 1-3.8-3.1-2.5 4-.2z"/>'
    '<path d="M16 8h5.5M16 12h5.5M16 16h5.5"/></svg>'
)
_ICON_NOW = NotStr(
    '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="8.5"/><path d="M12 7v5l3.2 2"/></svg>'
)
_ICON_GEAR = NotStr(
    '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="3"/>'
    '<path d="M19.4 13.5a7.6 7.6 0 000-3l2-1.5-2-3.4-2.3.9a7.6 7.6 0 00-2.6-1.5L14 2.5h-4l-.5 2.5a7.6 7.6 0 00-2.6 1.5l-2.3-.9-2 3.4 2 1.5a7.6 7.6 0 000 3l-2 1.5 2 3.4 2.3-.9a7.6 7.6 0 002.6 1.5l.5 2.5h4l.5-2.5a7.6 7.6 0 002.6-1.5l2.3.9 2-3.4z"/></svg>'
)
_ICON_MAP = NotStr(
    '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M9 4.5L3.5 6.5v13L9 17.5l6 2 5.5-2v-13L15 6.5z"/><path d="M9 4.5v13M15 6.5v13"/></svg>'
)
_ICON_CAL = NotStr(
    '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="4" y="5.5" width="16" height="14.5" rx="2.5"/>'
    '<path d="M4 10h16M8.5 3.5v4M15.5 3.5v4M12 12.5v5M9.5 15h5"/></svg>'
)
# A sheet with a folded corner and a "PDF" label band
_ICON_PDF = NotStr(
    '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6.5 3h7.5l4.5 4.5V21h-12z"/><path d="M14 3v4.5h4.5"/>'
    '<rect class="pdf-band" x="3" y="11.5" width="15" height="6.5" rx="1.5"/>'
    '<text class="pdf-text" x="10.5" y="16.6" text-anchor="middle">PDF</text></svg>'
)
_ICON_FILTER = NotStr(
    '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 7h16M7 12h10M10 17h4"/></svg>'
)
_ICON_SEARCH = NotStr(
    '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="6.5"/><path d="M16 16l4.5 4.5"/></svg>'
)


def _head(title, *extra):
    return Head(
        Title(title),
        Meta(charset="utf-8"),
        Meta(name="viewport", content="width=device-width, initial-scale=1, viewport-fit=cover"),
        Meta(name="theme-color", content="#f5f5f7"),
        Style(_CSS + _award_css() + f":root {{ --talk-cols: {_TALK_COLS}; }}\n"),
        *extra,
    )


# "Add to calendar" on a paper's page: the Add to Calendar Button library
# (add-to-calendar-button.com, Elastic License 2.0), loaded from the jsDelivr
# CDN at a pinned version and checked against its hash. It runs entirely in the
# visitor's browser and offers Apple, Google, Microsoft 365, Outlook.com, Yahoo
# and a plain iCal file. If it has not loaded (offline, CDN blocked), the button
# stays what it was before: a link to our own .ics file for the paper.
_ATCB_SCRIPT = Script(
    src="https://cdn.jsdelivr.net/npm/add-to-calendar-button@3.7.0",
    integrity="sha384-KjW4MZ/htv1xErD1bCdsJQ1mcIydfASwHogRsGV08SN1tKyIUCWTWPPfvbA764ZC",
    crossorigin="anonymous", defer=True, **{"async": True},
)


def _doc(page):
    return HTMLResponse("<!doctype html>\n" + to_xml(page))


def _bottom_bar(page_filter=True, current="", room=None):
    """`room`: the room the page is about (a session's), so that Map opens at it."""
    return Div(
        Div(
            Label(
                _ICON_FILTER,
                Input(type="search", id="page-filter", placeholder="Page filter",
                      autocomplete="off", autocapitalize="off", aria_label="Filter this page"),
                cls="search-box",
            ) if page_filter else Div(cls="bar-spacer"),
            A(_ICON_STARRED, Span("Starred"), href="/chi27/starred",
              cls="bar-btn bar-btn-named" + (" current" if current == "starred" else ""),
              aria_label="Everything you have starred"),
            Button(_ICON_NOW, Span("Now"), id="now-toggle", cls="bar-btn bar-btn-named",
                   type="button", aria_label="Jump to what is happening now"),
            # (floor plans come with the full export; without it there is no Map view)
            A(_ICON_MAP, Span("Map"), href=f"/chi27/map?room={room}" if room in _ROOM_FLOOR else "/chi27/map",
              cls="bar-btn bar-btn-named bar-btn-map" + (" current" if current == "map" else ""),
              aria_label="Floor plans of the venue") if _FLOORS else "",
            A(_ICON_GEAR, Span("Settings"), href="/chi27/settings", cls="bar-btn bar-btn-named", aria_label="Settings"),
            cls="bottom-bar-inner",
        ),
        cls="bottom-bar",
    )


def _top_bar(title, subtitle, back_href, back_label, wide=False, search=True):
    """Persistent header: back button, centred title, home button.

    `wide` gives the title all the space between the two side controls and
    keeps it on one line with an ellipsis (for long session names).
    With no title, the back label gets the whole bar instead."""
    return Div(
        Div(
            A(NotStr('<svg viewBox="0 0 12 20" aria-hidden="true"><path d="M10 2L2 10l8 8"/></svg>'),
              Span(back_label), href=back_href, cls="top-back"),
            Div(Div(title, cls="top-title"), Div(subtitle, cls="top-sub") if subtitle else "",
                cls="top-center") if title else "",
            Div(
                A(_ICON_SEARCH, href="/chi27/search", cls="top-home top-search",
                  aria_label="Search the whole program") if search else "",
                A(NotStr('<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3.5 11.2L12 4l8.5 7.2"/><path d="M5.8 9.6V20h4.4v-5.4h3.6V20h4.4V9.6"/></svg>'),
                  href="/chi27", cls="top-home", aria_label="Home"),
                cls="top-actions",
            ),
            cls="top-bar-inner",
        ),
        cls="top-bar top-bar-wide" if wide else "top-bar" if title else "top-bar top-bar-back",
    )


def _natural(text):
    """Sort key that puts "Room 9" before "Room 10"."""
    return [int(x) if x.isdigit() else x.lower() for x in re.split(r"(\d+)", text)]


def _floor_card(floor, room=None):
    """One floor in the Map view: its name, its plan (tap for the full-size
    image) and the rooms on it. `room` is the room the view was opened for, if
    it is on this floor: it is named under the heading, marked in the list and
    pinned on the plan."""
    rooms = sorted(((r, _rooms[r]) for r in floor["rooms"] if _rooms.get(r)), key=lambda x: _natural(x[1]))
    src = floor["plan"] or floor["img"]
    spot = _room_spot(floor["key"], _rooms.get(room, "")) if room and floor["plan"] else None
    pin = ""
    if spot:
        # (in the card's box, which shows the page without its title strip)
        pin = Span(cls="floor-pin",
                   style=f"left:{spot[0]:.1%};top:{(spot[1] - _PLAN_STRIP) / (1 - _PLAN_STRIP):.1%}")
    return Div(
        H2(floor["name"], cls="floor-name"),
        Div(B(_rooms[room]), " is on this floor", cls="floor-note") if room else "",
        A(Img(src=src, alt=f"Floor plan: {floor['name']}",
              loading="eager" if room else "lazy", decoding="async"),
          pin,
          href=src, target="_blank", rel="noopener",
          cls="floor-plan floor-plan-page" if floor["plan"] else "floor-plan",
          aria_label=f"Open the floor plan of {floor['name']} full size"),
        Div(*[Span(name, cls="floor-room here" if rid == room else "floor-room") for rid, name in rooms],
            cls="floor-rooms") if rooms else "",
        id=f"floor-{floor['id']}", cls="floor here" if room else "floor",
    )


def _sim_now(now):
    try:
        return datetime.strptime(now, _FMT).strftime(_FMT) if now else DEFAULT_NOW
    except ValueError:
        return DEFAULT_NOW


def _scripts(sim_now, view, day=""):
    return (Script(NotStr(
                f"const SIM_NOW={json.dumps(sim_now)};const VIEW={json.dumps(view)};"
                f"const DAY={json.dumps(day)};"
                f"const DAY_DATES={json.dumps([d['date'].isoformat() for d in DAYS])};")),
            Script(NotStr(_JS)))


def _placeholder(title, note, back_href="/chi27", back_label="CHI 2027"):
    return _doc(Html(
        _head(f"{title} · CHI 2027"),
        Body(
            _top_bar(title, "", back_href, back_label),
            Div(P(note, cls="app-subtitle"), cls="container with-top-bar"),
            Script(NotStr(_JS_NAV)),
        ),
    ))


VENUE_TZ = ZoneInfo("Europe/Madrid")  # CHI 2026 was in Barcelona


def _ics(item, sess):
    """A one-event iCalendar file for this item (works with Apple, Google and
    Outlook calendars — no sign-in needed)."""
    def esc(text):
        return (text.replace("\\", "\\\\").replace(";", "\\;").replace(",", "\\,")
                    .replace("\r", "").replace("\n", "\\n"))

    def utc(dt):
        return dt.replace(tzinfo=VENUE_TZ).astimezone(timezone.utc).strftime("%Y%m%dT%H%M%SZ")

    start, end = item["start"] or sess["start"], item["end"] or sess["end"]
    if end <= start:
        end = start + timedelta(minutes=30)
    description = "\n".join(x for x in (
        ", ".join(item["authors"]),
        f"Session: {sess['name']}",
        item["doi"],
    ) if x)
    lines = [
        "BEGIN:VCALENDAR",
        "VERSION:2.0",
        "PRODID:-//CHI 2027 Program//EN",
        "METHOD:PUBLISH",
        "BEGIN:VEVENT",
        f"UID:chi27-{item['id']}@chi27",
        f"DTSTAMP:{datetime.now(timezone.utc):%Y%m%dT%H%M%SZ}",
        f"DTSTART:{utc(start)}",
        f"DTEND:{utc(end)}",
        f"SUMMARY:{esc(item['title'])}",
        f"LOCATION:{esc(sess['room'])}",
        f"DESCRIPTION:{esc(description)}",
        "END:VEVENT",
        "END:VCALENDAR",
    ]
    return "\r\n".join(lines) + "\r\n"


def _cal_links(item, sess, start, end):
    """Straight-to-the-calendar links for one event, used once a visitor has a
    remembered calendar (the same links the calendar library builds). Apple and
    plain iCal are not here: for those the button's own link, our .ics, does it."""
    def utc(dt):
        return dt.replace(tzinfo=VENUE_TZ).astimezone(timezone.utc)

    notes = [x for x in (", ".join(item["authors"]), f"Session: {sess['name']}", item["doi"]) if x]
    q = lambda params: urlencode(params, quote_via=quote)      # (%20, not +: Outlook shows a + as a plus)
    office = q({"path": "/calendar/action/compose", "rru": "addevent",
                "startdt": f"{utc(start):%Y-%m-%dT%H:%M:%SZ}", "enddt": f"{utc(end):%Y-%m-%dT%H:%M:%SZ}",
                "subject": item["title"], "location": sess["room"], "body": "<br>".join(notes)})
    return {
        "google": "https://calendar.google.com/calendar/r/eventedit?" + q({
            "dates": f"{start:%Y%m%dT%H%M%S}/{end:%Y%m%dT%H%M%S}", "ctz": VENUE_TZ.key,
            "text": item["title"], "location": sess["room"], "details": "<br>".join(notes)}),
        "ms365": "https://outlook.office.com/calendar/0/deeplink/compose?" + office,
        "outlookcom": "https://outlook.live.com/calendar/0/deeplink/compose?" + office,
        "yahoo": "https://calendar.yahoo.com/?" + q({
            "v": "60", "st": f"{utc(start):%Y%m%dT%H%M%SZ}", "et": f"{utc(end):%Y%m%dT%H%M%SZ}",
            "title": item["title"], "in_loc": sess["room"], "desc": " ".join(notes)}),
    }


def _content_page(item, sess, sim_now):
    """Content View: everything about one paper, then its first page."""
    cid = item["id"]
    award = item["award"]
    details = _DETAILS.get(cid, {})
    date = sess["start"].date()

    people = details.get("people")
    if people:
        authors = [
            Div(A(name, href=f"/chi27/author/{pid}", cls="author-name"),
                Div(*[A(inst, href="/chi27/affiliation?" + urlencode({"name": inst}), cls="author-aff")
                      for inst in insts], cls="author-affs") if insts else "",
                cls="author")
            for pid, name, insts in people
        ]
    else:
        authors = [Div(Span(name, cls="author-name"), cls="author") for name in item["authors"]]

    start, end = item["start"] or sess["start"], item["end"] or sess["end"]
    when = f"{start:%a} {start:%H:%M}" if end <= start else f"{start:%a} {start:%H:%M}–{end:%H:%M}"
    doi_id = item["doi"].rsplit("doi.org/", 1)[-1] if item["doi"] else ""
    # The event as the calendar library wants it (same content as our .ics file).
    cal_end = end if end > start else start + timedelta(minutes=30)
    cal_event = json.dumps({
        "name": item["title"],
        "description": "[br]".join(x for x in (", ".join(item["authors"]), f"Session: {sess['name']}",
                                              f"[url]{item['doi']}[/url]" if item["doi"] else "") if x),
        "startDate": f"{start:%Y-%m-%d}", "startTime": f"{start:%H:%M}",
        "endDate": f"{cal_end:%Y-%m-%d}", "endTime": f"{cal_end:%H:%M}",
        "timeZone": VENUE_TZ.key,
        "location": sess["room"],
        "iCalFileName": f"chi27-{cid}",
    })
    cal_links = json.dumps(_cal_links(item, sess, start, cal_end))

    return _doc(Html(
        _head(f"{item['title']} · CHI 2027", _ATCB_SCRIPT),
        Body(
            _top_bar("", "", f"/chi27/session/{sess['sid']}", sess["name"]),
            Div(
                Div(
                    # the score and the star, in the same coloured bar as on the paper's card in a session
                    Div(Span("", cls="score-num"),
                        Span(_ICON_STAR, cls="paper-star", role="button", tabindex="0",
                             aria_label="Star this paper", aria_pressed="false"),
                        cls="paper-score detail-score",
                        title="Score out of 10: how well this matches your keywords"),
                    Div(
                        Div(
                            Div(
                                Span(_award_icon(award), _AWARD_LABELS[award],
                                     cls=f"paper-award award-{award}") if award else "",
                                H1(item["title"], cls="detail-title"),
                                cls="detail-headline",
                            ),
                            cls="detail-head",
                        ),
                        Div(
                            Div(*authors, cls="authors", id="authors") if authors else "",
                            Button("Affiliations", id="aff-toggle", cls="aff-toggle", type="button",
                                   aria_expanded="false") if people and any(p[2] for p in people) else "",
                            Div(
                                A(sess["name"], href=f"/chi27/session/{sess['sid']}", cls="detail-link detail-session"),
                                Div(
                                    A(when, href=f"/chi27/day/{date.isoformat()}", cls="detail-link"),
                                    Span(sess["room"], cls="detail-room") if sess["room"] else "",
                                    cls="detail-when",
                                ),
                                cls="detail-where",
                            ),
                            Details(Summary("Abstract"), P(details["abstract"]), cls="abstract")
                            if details.get("abstract") else "",
                            cls="detail-body",
                        ),
                        cls="detail-main",
                    ),
                    cls="detail", data_id=str(cid),
                ),
                # The first page is itself the way into the PDF.
                A(Img(src=f"/chi27/thumbs/{item['thumb']}", alt="First page of the paper — open the PDF"),
                  Span(_award_icon(award), cls="thumb-award") if award else "",
                  href=f"https://dl.acm.org/doi/pdf/{doi_id}", target="_blank", rel="noopener",
                  cls="hero") if item["thumb"] else "",
                cls="container with-top-bar",
            ),
            # This page's bottom bar holds the paper's own actions instead of
            # search / star filter / Now.
            Div(
                Div(
                    A(_ICON_CAL, Span("Calendar"), href=f"/chi27/ical/{cid}", cls="act-btn act-cal",
                      id="cal-btn", data_event=cal_event, data_links=cal_links),
                    A(_ICON_MAP, Span("Map"), href=f"/chi27/map?room={sess['room_id']}",
                      cls="act-btn act-map") if sess["room_map"] else "",
                    A(_ICON_PDF, Span("PDF"), href=f"https://dl.acm.org/doi/pdf/{doi_id}", target="_blank",
                      rel="noopener", cls="act-btn act-pdf") if doi_id else "",
                    # (Settings sits at the right end here too, as on every other page)
                    A(_ICON_GEAR, Span("Settings"), href="/chi27/settings", cls="act-btn act-settings"),
                    cls="bottom-bar-inner action-bar",
                ),
                cls="bottom-bar",
            ),
            *_scripts(sim_now, "content", date.isoformat()),
        ),
    ))


def setup_routes(app, rt):

    def week_page(now, demo, framed=False):
        # ?demo=1: the example the walk-through shows on its little phone - the
        # same page, with example scores and a fixed time instead of the visitor's.
        sim_now = (f"{DAYS[min(3, len(DAYS) - 1)]['date'].isoformat()}T10:20" if demo else _sim_now(now))
        sim_dt = datetime.strptime(sim_now, _FMT)
        sim_label = f"{sim_dt:%a} {_ampm(sim_dt)}"
        return _doc(Html(
            _head("CHI 2027 Program", Script(NotStr(_JS_SPLIT_EARLY))),
            Body(
                # A fixed header, like the top bar on the other pages: the
                # conference's logo in place of the name (the name itself if
                # the file is missing), and Search.
                Div(
                    Div(
                        H1(Img(src=_asset("logo"), alt="CHI 2027",
                               cls="app-logo") if _asset("logo") else "CHI 2027", cls="app-title"),
                        A(_ICON_SEARCH, href="/chi27/search", cls="top-home top-search",
                          aria_label="Search the whole program"),
                        cls="top-bar-inner home-bar-inner",
                    ),
                    cls="top-bar home-bar",
                ),
                Div(
                    Div(_DAY_ROWS, id="row-list", cls="day-list"),
                    Div(id="empty-state", cls="empty-state"),
                    P(f"Simulated time: {sim_label}", cls="sim-note"),
                    cls="container with-home-bar",
                ),
                # (the week view has nothing to filter by text. In the left-hand
                # frame of a wide screen it has no bar at all: the frame beside
                # it has the same buttons, and they would be there twice)
                "" if framed else _bottom_bar(page_filter=False),
                Script(NotStr("window.CHI27_DEMO=" + json.dumps({"scores": _demo_scores()}, separators=(",", ":"))))
                if demo else "",
                *_scripts(sim_now, "conference"),
                **({"cls": "in-week"} if framed else {}),
            ),
        ))

    @rt("/chi27")
    def get(now: str = "", demo: str = ""):
        return week_page(now, demo)

    # Wide screens show two frames side by side (see "split" in the script). The
    # left one is the week view, which needs an address of its own there: a
    # browser will not load a page in a frame of itself.
    @rt("/chi27/week")
    def get(now: str = ""):
        return week_page(now, "", framed=True)

    # ... and the right one starts with this: a hint, and the bottom bar every
    # page has (Starred, Now, Map, Settings), so those are within reach at once.
    @rt("/chi27/empty")
    def get(now: str = ""):
        return _doc(Html(
            _head("CHI 2027 Program"),
            Body(
                Div(P("Pick a day or a session on the left."), cls="pane-empty"),
                _bottom_bar(page_filter=False),
                *_scripts(_sim_now(now), "empty"),
            ),
        ))

    @rt("/chi27/day/{date}")
    def get(date: str, now: str = ""):
        day = next((d for d in DAYS if d["date"].isoformat() == date), None)
        if not day:
            return _placeholder("Day", "No such day in the program.")
        d = day["date"]
        return _doc(Html(
            _head(f"{d:%A} · CHI 2027"),
            Body(
                _top_bar(f"{d:%A}", f"{d:%B} {d.day}", "/chi27", "Week"),
                Div(
                    _DAY_LISTS[date],
                    Div(id="empty-state", cls="empty-state"),
                    cls="container with-top-bar",
                ),
                _bottom_bar(),
                *_scripts(_sim_now(now), "day", date),
            ),
        ))

    @rt("/chi27/assets/{name}")
    def get(name: str):
        if name not in _ASSETS:
            return Response("Not found", status_code=404)
        return Response(_ASSETS[name][0], media_type="image/svg+xml",
                        headers={"Content-Encoding": "gzip", "Cache-Control": "public, max-age=31536000, immutable"})

    @rt("/chi27/floors/{key}")
    def get(key: str):
        if key not in _FLOOR_PLANS:
            return Response("Not found", status_code=404)
        return FileResponse(
            str(_FLOOR_PLANS[key][0]),
            media_type="image/webp",
            headers={"Cache-Control": "public, max-age=31536000, immutable"},
        )

    @rt("/chi27/thumbs/{filename}")
    def get(filename: str):
        if filename not in _THUMB_FILES:
            return Response("Not found", status_code=404)
        return FileResponse(
            str(THUMBS_DIR / filename),
            media_type="image/avif",
            headers={"Cache-Control": "public, max-age=31536000, immutable"},
        )

    @rt("/chi27/session/{sid}")
    def get(sid: str, now: str = ""):
        sess = _SESSIONS.get(sid)
        if not sess:
            return _placeholder("Session", "No such session.")
        start, end = sess["start"], sess["end"]
        date = start.date()
        when = f"{start:%a} {start:%H:%M}" if end <= start else f"{start:%a} {start:%H:%M}–{end:%H:%M}"
        sub = " · ".join(x for x in (when, sess["room"]) if x)
        items = sess["items"]
        return _doc(Html(
            _head(f"{sess['name']} · CHI 2027"),
            Body(
                _top_bar("", "", f"/chi27/day/{date.isoformat()}", f"{date:%A}"),
                Div(
                    # The session's name gets its own row (long names wrap), with a
                    # star for the session as a whole next to it. The row is fixed
                    # under the top bar, like the bar itself, so it never moves:
                    # not when the papers scroll, nor when the page is pulled past
                    # its top or bottom. The script tells the page how tall it is.
                    Div(
                        Div(
                            Div(H1(sess["name"], cls="sess-head-title"), Div(sub, cls="sess-head-sub"),
                                cls="sess-head-main"),
                            Button(_ICON_STAR, Span("Session"), id="star-item", cls="sess-star", type="button",
                                   data_id=sid, aria_label="Star this session", aria_pressed="false"),
                            cls="sess-head-inner",
                        ),
                        id="sess-head", cls="sess-head",
                    ),
                    Div(*[_paper_row(i) for i in items], id="row-list", cls="paper-list",
                        data_start=start.strftime(_FMT), data_end=end.strftime(_FMT)),
                    "" if items else P("Nothing is listed for this session.", cls="app-subtitle"),
                    Div(id="empty-state", cls="empty-state"),
                    cls="container with-top-bar with-sess-head",
                ),
                _bottom_bar(room=sess["room_id"]),
                *_scripts(_sim_now(now), "session", date.isoformat()),
            ),
        ))

    @rt("/chi27/content/{cid}")
    def get(cid: int, now: str = ""):
        found = _CONTENT.get(cid)
        if not found:
            return _placeholder("Paper", "No such item.")
        return _content_page(*found, _sim_now(now))

    @rt("/chi27/ical/{cid}")
    def get(cid: int):
        found = _CONTENT.get(cid)
        if not found:
            return Response("Not found", status_code=404)
        return Response(
            _ics(*found),
            media_type="text/calendar; charset=utf-8",
            # (inline: an iPhone then offers "Add to Calendar" at once instead of a download prompt)
            headers={"Content-Disposition": f'inline; filename="chi27-{cid}.ics"'},
        )

    @rt("/chi27/author/{pid}")
    def get(pid: int, now: str = ""):
        author = _AUTHORS.get(pid)
        if not author:
            return _placeholder("Author", "No such author.")
        papers = [_CONTENT[c] for c in author["cids"]]
        n = len(papers)
        return _doc(Html(
            _head(f"{author['name']} · CHI 2027"),
            Body(
                _top_bar("", "", "/chi27", "Back"),
                Div(
                    Div(
                        Div(
                            H1(author["name"], cls="person-name"),
                            Div(*[A(inst, href="/chi27/affiliation?" + urlencode({"name": inst}),
                                    cls="person-aff") for inst in author["insts"]],
                                cls="person-affs") if author["insts"] else "",
                            Div(f"{n} paper{'' if n == 1 else 's'} at CHI 2027", cls="person-count"),
                            cls="person-main",
                        ),
                        # one star for everything this person has in the programme
                        Button(_ICON_STAR, Span("All papers"), id="star-item", cls="sess-star", type="button",
                               data_id=f"a{pid}", aria_label="Star all of this author's papers",
                               aria_pressed="false"),
                        cls="person-head",
                    ),
                    Div(*[_paper_row(item, sess) for item, sess in papers], id="row-list", cls="paper-list"),
                    Div(id="empty-state", cls="empty-state"),
                    cls="container with-top-bar",
                ),
                _bottom_bar(page_filter=False),
                *_scripts(_sim_now(now), "author"),
                Script(NotStr(_JS_BACK)),
            ),
        ))

    @rt("/chi27/affiliation")
    def get(name: str = "", now: str = ""):
        aff = _AFFS.get(name.strip().lower())
        if not aff:
            return _placeholder("Affiliation", "No such affiliation.")
        papers = [_CONTENT[c] for c in aff["cids"]]
        # Most papers first, then by name.
        people = sorted(aff["people"].items(), key=lambda kv: (-kv[1], _AUTHORS[kv[0]]["name"].lower()))
        n, m = len(papers), len(people)
        return _doc(Html(
            _head(f"{aff['name']} · CHI 2027"),
            Body(
                _top_bar("", "", "/chi27", "Back"),
                Div(
                    Div(
                        Div(
                            H1(aff["name"], cls="person-name"),
                            Div(f"{n} paper{'' if n == 1 else 's'} and {m} "
                                f"{'person' if m == 1 else 'people'} at CHI 2027", cls="person-count"),
                            cls="person-main",
                        ),
                        Button(_ICON_STAR, Span("All papers"), id="star-item", cls="sess-star", type="button",
                               data_id="f:" + name.strip().lower(), aria_label="Star all of this affiliation's papers",
                               aria_pressed="false"),
                        cls="person-head",
                    ),
                    Div(
                        Button(f"Papers {n}", type="button", cls="seg on", data_show="row-list"),
                        Button(f"People {m}", type="button", cls="seg", data_show="people-list"),
                        cls="segs",
                    ),
                    Div(*[_paper_row(item, sess) for item, sess in papers], id="row-list", cls="paper-list"),
                    Div(
                        *[A(Span(_AUTHORS[pid]["name"], cls="pr-name"),
                            Span(f"{k} paper{'' if k == 1 else 's'}", cls="pr-n"),
                            Span("›", cls="chev"),
                            href=f"/chi27/author/{pid}", cls="person-row")
                          for pid, k in people],
                        id="people-list", cls="people-list", hidden=True,
                    ),
                    Div(id="empty-state", cls="empty-state"),
                    cls="container with-top-bar",
                ),
                _bottom_bar(page_filter=False),
                *_scripts(_sim_now(now), "affiliation"),
                Script(NotStr(_JS_BACK + _JS_SEGS)),
            ),
        ))

    @rt("/chi27/search.json")
    def get():
        return Response(_SEARCH_GZ, media_type="application/json",
                        headers={"Content-Encoding": "gzip", "Cache-Control": "public, max-age=31536000, immutable"})

    @rt("/chi27/search")
    def get():
        return _doc(Html(
            _head("Search · CHI 2027"),
            Body(
                _top_bar("Search", "", "/chi27", "CHI 2027", search=False),
                Div(
                    Label(
                        _ICON_SEARCH,
                        Input(type="search", id="gs-q", placeholder="Papers, people, affiliations, sessions",
                              autocomplete="off", autocapitalize="off", autofocus=True,
                              aria_label="Search the whole program"),
                        cls="search-box gs-box",
                    ),
                    Div(id="gs-status", cls="set-status"),
                    Div(id="gs-results", cls="gs-results"),
                    cls="container with-top-bar",
                ),
                Script(NotStr(_JS_NAV + _JS_SEARCH.replace('__SEARCH_V__', _SEARCH_V))),
            ),
        ))

    @rt("/chi27/map")
    def get(room: str = "", now: str = ""):
        if not _FLOORS:
            return _placeholder("Map", "This programme has no floor plans.")
        rid = int(room) if room.isdigit() else None
        here = _ROOM_FLOOR.get(rid)
        return _doc(Html(
            _head("Map · CHI 2027"),
            Body(
                # (reached from the bottom bar of any page, so Back is the browser's)
                _top_bar("Map", "", "/chi27", "Back"),
                Div(*[_floor_card(f, rid if f["id"] == here else None) for f in _FLOORS],
                    cls="container with-top-bar"),
                _bottom_bar(page_filter=False, current="map"),
                *_scripts(_sim_now(now), "map"),
                Script(NotStr(_JS_BACK + _JS_MAP)),
            ),
        ))

    @rt("/chi27/starred")
    def get(now: str = ""):
        return _doc(Html(
            _head("Starred · CHI 2027"),
            Body(
                _top_bar("Starred", "", "/chi27", "CHI 2027"),
                Div(
                    Div(id="st-status", cls="set-status"),
                    Div(id="st-list", cls="gs-results"),
                    cls="container with-top-bar",
                ),
                _bottom_bar(page_filter=False, current="starred"),
                *_scripts(_sim_now(now), "starred"),
                Script(NotStr(_JS_STARRED.replace('__SEARCH_V__', _SEARCH_V))),
            ),
        ))

    @rt("/chi27/index.json")
    def get():
        return Response(_INDEX_GZ, media_type="application/json",
                        headers={"Content-Encoding": "gzip", "Cache-Control": "public, max-age=31536000, immutable"})

    @rt("/chi27/settings")
    def get():
        # This page is also the walk-through a first-time visitor gets: the same
        # parts, shown one step at a time (body.ob, data-step; see the settings
        # script). A part's data-step says which step shows it; parts without
        # one belong to Settings proper only.
        topic_picker = Div(*[
            Details(
                Summary(Span(area, cls="topic-area-name"), Span("", cls="topic-n"),
                        Span("›", cls="fold-chev", aria_hidden="true")),
                Div(*[Button(t["name"], type="button", cls="topic-chip", data_topic=t["id"], aria_pressed="false")
                      for t in topics], cls="topic-chips"),
                cls="topic-area",
            ) for area, topics in _TOPIC_AREAS], id="topic-list", cls="topic-list")
        return _doc(Html(
            _head("Settings · CHI 2027"),
            Body(
                # (decided before anything is drawn, so Settings does not flash by first)
                Script(NotStr(_JS_OB_EARLY)),
                _top_bar("Settings", "", "/chi27", "CHI 2027"),
                # the walk-through's own header, in place of the top bar: back a step, where we are, skip
                Div(
                    Div(
                        Button(NotStr('<svg viewBox="0 0 12 20" aria-hidden="true"><path d="M10 2L2 10l8 8"/></svg>'),
                               Span("Back"), type="button", id="ob-back", cls="ob-back", hidden=True),
                        Div(Span(), Span(), Span(), id="ob-dots", cls="ob-dots", aria_hidden="true"),
                        A("Skip", href="/chi27", id="ob-skip", cls="ob-skip"),
                        cls="top-bar-inner",
                    ),
                    cls="top-bar ob-bar",
                ),
                Div(
                    # Step 1: what the app is for, with the week view on a little phone
                    # (the real page with example scores, see ?demo=1) and three things
                    # pointed out on it. The script places the notes and draws the arrows.
                    Div(
                        H2("Helping you navigate CHI"),
                        P("The CHI program has grown to thousands of papers, posters, workshops, meetups, "
                          "and more. This app helps you find content relevant to you."),
                        NotStr(
                            '<div class="ob-demo" id="ob-demo">'
                            '<div class="ob-phone"><div class="ob-screen">'
                            '<div class="ob-status"><span class="ob-island"></span></div>'
                            '<iframe id="ob-frame" data-src="/chi27?demo=1" tabindex="-1" aria-hidden="true" '
                            'scrolling="no" title="Example: the program, colored by relevance"></iframe>'
                            '</div></div>'
                            '<ol class="ob-notes">'
                            '<li data-target="session">Highly relevant paper session</li>'
                            '<li data-target="workshop">Highly relevant workshops to attend</li>'
                            '<li data-target="now">What\u2019s coming up now?</li>'
                            '</ol>'
                            '<svg class="ob-arrows" id="ob-arrows" aria-hidden="true"></svg>'
                            '</div>'),
                        cls="ob-head ob-intro", data_step="intro",
                    ),
                    # Steps 2 and 3: a heading each, above the cards that belong to them
                    Div(H2("Find yourself"),
                        P("Search for your name and we\u2019ll make keywords from your papers."),
                        cls="ob-head", data_step="you"),
                    Div(H2("Pick your topics"),
                        P("Tap the areas of CHI you care about. You can change them any time in Settings."),
                        cls="ob-head", data_step="topics") if _TOPIC_AREAS else "",
                    Div(H2("Your keywords"),
                        P("We\u2019ll color code the entire program by personal relevance. "
                          "Remove any keyword that is off, or add your own."),
                        cls="ob-head", data_step="keywords"),
                    # What the app is for (the organisers' wording); always first on the page.
                    Div(
                        H3("Helping you navigate CHI"),
                        P("The CHI program has grown to thousands of papers, posters, workshops, meetups, "
                          "and more. This app helps you find content relevant to you. Search for your name "
                          "below and manually add keywords if needed. We'll color code the entire program "
                          "by personal relevance. This is all done locally. We do not save any data about "
                          "you.", cls="set-intro"),
                        cls="set-card",
                    ),
                    # The colours every page uses for a paper's score (thresholds: tierOf in _JS).
                    Div(
                        H3("Relevance scale"),
                        # four sections, with the score at each edge underneath
                        Div(Div(*[Span(cls=f"scale-bar scale-{k}") for k in ("none", "mild", "warm", "hot")],
                                cls="scale-bars"),
                            Div(*[Span(n) for n in ("0", "1", "4", "7", "10")], cls="scale-ticks"),
                            cls="scale", role="img",
                            aria_label="Relevance scale from 0 to 10: grey below 1, yellow from 1 to 4, "
                                       "orange from 4 to 7, red from 7 to 10"),
                        id="scale-card", cls="set-card", data_step="keywords",
                    ),
                    Div(
                        # (no heading or note of its own: the intro card above says what this is for)
                        Div(id="who-picked", cls="who-picked"),
                        Label("Search your name", fr="who-q", cls="set-sublabel first"),
                        Form(
                            Input(type="search", id="who-q", placeholder="Search your full academic name",
                                  autocomplete="off", autocapitalize="words", spellcheck="false",
                                  aria_label="Search for yourself by name"),
                            id="who-form", cls="set-form",
                        ),
                        Div(id="who-status", cls="set-status"),
                        Div(id="who-results", cls="who-results"),
                        # (in the walk-through this part is behind "Use my ORCID iD instead")
                        Div(
                            Label("Or enter your ORCID iD", fr="orcid-q", cls="set-sublabel"),
                            Form(
                                Input(type="text", id="orcid-q", placeholder="0000-0000-0000-0000",
                                      autocomplete="off", autocapitalize="off", spellcheck="false",
                                      aria_label="Your ORCID iD"),
                                id="orcid-form", cls="set-form",
                            ),
                            Div(id="orcid-status", cls="set-status"),
                            cls="orcid-part",
                        ),
                        cls="set-card", data_step="you",
                    ),
                    # the walk-through's other ways on from "Find yourself"
                    Div(
                        Button("Use my ORCID iD instead", type="button", id="ob-orcid", cls="ob-link"),
                        # no papers to find: straight on to the keywords (or, when the
                        # topic list is switched on, to the topics)
                        Button("No papers yet? Pick topics instead", type="button", id="ob-topics", cls="ob-link")
                        if _TOPIC_AREAS else
                        Button("No papers yet? Add keywords yourself", type="button", id="ob-nopapers", cls="ob-link"),
                        cls="ob-links", data_step="you",
                    ),
                    Div(
                        Div(
                            H3("Keywords"),
                            Button("Clear all", type="button", id="kw-clear", cls="who-clear", hidden=True),
                            cls="set-head",
                        ),
                        Div(id="kw-list", cls="kw-list"),
                        Form(
                            Input(type="text", id="kw-q", placeholder="Add keyword, author, affiliation…",
                                  autocomplete="off", autocapitalize="off",
                                  aria_label="Add a keyword, an author's name, an affiliation or other paper details"),
                            Button("Add", type="submit", cls="set-btn"),
                            id="kw-form", cls="set-form",
                        ),
                        Div(id="kw-count", cls="set-status"),
                        cls="set-card", data_step="keywords",
                    ),
                    Div(
                        Button("Pick from CHI topics", type="button", id="ob-more-topics", cls="ob-link"),
                        cls="ob-links", data_step="keywords",
                    ) if _TOPIC_AREAS else "",
                    P("This is all done locally. We do not save any data about you.",
                      cls="set-note ob-local", data_step="keywords"),
                    # The CHI keyword list: folded in Settings, a step of its own in the walk-through.
                    Details(
                        Summary(H3("Topics"), Span(id="topic-current", cls="fold-value"),
                                Span("›", cls="fold-chev", aria_hidden="true")),
                        P("Areas of CHI, from the conference\u2019s keyword list. Each one you pick is added "
                          "to your keywords.", cls="topic-hint"),
                        topic_picker,
                        id="topics-card", cls="set-card set-fold", data_step="topics",
                    ) if _TOPIC_AREAS else "",
                    # Folded by default: which calendar the Calendar button on a paper adds to.
                    Details(
                        Summary(H3("Calendar app"), Span(id="cal-current", cls="fold-value"),
                                Span("›", cls="fold-chev", aria_hidden="true")),
                        Div(*[Button(label, type="button", cls="cal-opt", data_cal=key, aria_pressed="false")
                              for key, label in (("", "Ask me each time"), ("apple", "Apple Calendar"),
                                                 ("google", "Google Calendar"), ("ms365", "Microsoft 365"),
                                                 ("outlookcom", "Outlook.com"), ("yahoo", "Yahoo Calendar"),
                                                 ("ical", "Calendar file (iCal)"))],
                            cls="cal-opts"),
                        id="cal-card", cls="set-card set-fold",
                    ),
                    Div(
                        H3("Starred"),
                        Div(id="exp-status", cls="set-status exp-status"),
                        Button("Export as CSV", type="button", id="exp-csv", cls="set-btn exp-btn", disabled=True),
                        cls="set-card",
                    ),
                    # Folded by default, at the bottom: things only needed to try the prototype out.
                    Details(
                        Summary(H3("Advanced options"), Span("›", cls="fold-chev", aria_hidden="true")),
                        Div(
                            Div(
                                Div("Simulate conference time", cls="fold-title"),
                                Button("Reset", type="button", id="sim-reset", cls="who-clear", hidden=True),
                                cls="set-head",
                            ),
                            Div(*[Button(f"{d['date']:%a} {d['date'].day}", type="button", cls="sim-day",
                                         data_date=d["date"].isoformat(), aria_pressed="false") for d in DAYS],
                                cls="sim-days", role="group", aria_label="Simulated day"),
                            Label(Span("Time"), Input(type="time", id="sim-time", aria_label="Simulated time of day"),
                                  cls="sim-time"),
                            id="sim-card", cls="fold-body", data_default=DEFAULT_NOW,
                        ),
                        # where each colour starts on the relevance scale
                        Div(
                            Div(
                                Div("Color thresholds", cls="fold-title"),
                                Button("Reset", type="button", id="tier-reset", cls="who-clear", hidden=True),
                                cls="set-head",
                            ),
                            # The scale again, with a handle on each boundary to drag: three
                            # range inputs laid over the bar, only their thumbs showing.
                            Div(
                                Div(*[Span(cls=f"scale-bar scale-{k}") for k in ("none", "mild", "warm", "hot")],
                                    cls="scale-bars"),
                                *[Input(type="range", id=f"tier-{key}", cls="tier-range", min="0", max="10",
                                        step="1", aria_label=f"{name} starts at this score")
                                  for key, name in (("mild", "Yellow"), ("warm", "Orange"), ("hot", "Red"))],
                                Div(*[Span(n) for n in ("0", "1", "4", "7", "10")], cls="scale-ticks"),
                                cls="scale tier-slider",
                            ),
                            id="tier-card", cls="fold-body fold-more",
                        ),
                        # start over: forget everything the app keeps on this device (asks first)
                        Div(
                            Div(Div("Reset the app", cls="fold-title"), cls="set-head"),
                            P("Removes your name, keywords, stars and settings from this device and starts "
                              "again from the introduction.", cls="reset-hint"),
                            Button("Reset the app…", type="button", id="reset-ask", cls="reset-btn"),
                            Div(
                                Span("Are you sure? This cannot be undone.", cls="reset-q"),
                                Button("Yes, reset everything", type="button", id="reset-yes", cls="reset-btn reset-yes"),
                                Button("Cancel", type="button", id="reset-no", cls="who-clear"),
                                id="reset-confirm", cls="reset-confirm", hidden=True,
                            ),
                            id="reset-card", cls="fold-body fold-more",
                        ),
                        id="adv-card", cls="set-card set-fold",
                    ),
                    A("Done", href="/chi27", id="done", cls="set-done"),
                    P("Your keywords and scores stay on this device. Looking yourself up sends your name or "
                      "ORCID iD from your browser to OpenAlex, a public index of research papers.",
                      cls="set-note", data_step="you"),
                    A("Show the introduction again", href="/chi27/settings?intro=1", id="replay", cls="set-replay"),
                    cls="container with-top-bar settings",
                ),
                # the walk-through's one button, where the bottom bar is elsewhere
                Div(Div(Button("Get started", type="button", id="ob-next", cls="set-done ob-next"),
                        cls="bottom-bar-inner"), cls="bottom-bar ob-foot"),
                Script(NotStr("const TOPICS=" + _TOPICS_JSON + ";")),
                Script(NotStr(_JS_NAV + _JS_SETTINGS.replace('__INDEX_V__', _INDEX_V).replace('__SEARCH_V__', _SEARCH_V))),
            ),
        ))


# ---------------------------------------------------------------------------
# Styles — same visual language as apps/chi.py
# ---------------------------------------------------------------------------
_CSS = """
* { box-sizing: border-box; margin: 0; padding: 0; }
html { -webkit-text-size-adjust: 100%; }
/* Every page is one column, as on a phone, and as wide as the window on any
   device (--page-w: the most the column and its bars may take; none = all of it). */
:root { --page-w: none; }
/* (the walk-through of a first visit is a page of its own on a wide screen
   too: a column in the middle, not stretched across the whole window) */
@media (min-width: 1000px) { body.ob { --page-w: 760px; } }
/* Wide screens (1000px and up: a desktop, a tablet on its side) show two pages
   side by side, each in a frame: the week on the left, 40% of the window, and
   beside it whatever is opened from it, used just as on a phone. The week
   page's script builds this (buildSplit); until it has, the page is kept out of
   sight (split-boot, set by a script in the head). */
html.split-boot body > * { visibility: hidden; }
/* (--split: the week's share of the width; the script moves it with the divider) */
body.split { overflow: hidden; --split: 40%; }
.split-week, .split-pane { position: fixed; top: 0; height: 100%; border: 0; background: #f5f5f7; }
.split-week { left: 0; width: calc(var(--split) - 4px); }
.split-pane { left: calc(var(--split) + 4px); width: calc(100% - var(--split) - 4px); }
/* The divider between the two: a strip with a grip, dragged sideways to give
   one side more room. */
.split-bar {
    position: fixed; top: 0; bottom: 0; left: calc(var(--split) - 4px); width: 8px; z-index: 2;
    background: #e5e5ea; cursor: col-resize; touch-action: none; outline: none;
}
/* (easier to catch than it looks: it also answers a little to its right, over
   the edge of the page there; not to its left, where the week's scrollbar is) */
.split-bar::before { content: ""; position: absolute; top: 0; bottom: 0; left: 0; right: -8px; }
.split-bar::after {
    content: ""; position: absolute; left: 2px; top: 50%; width: 4px; height: 40px; margin-top: -20px;
    border-radius: 2px; background: #aeaeb2;
}
.split-bar:hover, .split-bar:focus-visible, .split-drag .split-bar { background: #cfe2fb; }
.split-bar:hover::after, .split-bar:focus-visible::after, .split-drag .split-bar::after { background: #0071e3; }
/* (while it is dragged the frames must not swallow the pointer) */
.split-drag { cursor: col-resize; -webkit-user-select: none; user-select: none; }
.split-drag iframe { pointer-events: none; }
/* The right-hand frame before anything is opened in it: a hint in the middle. */
.pane-empty {
    position: fixed; left: 0; right: 0; top: 0; bottom: calc(60px + env(safe-area-inset-bottom));
    display: flex; align-items: center; justify-content: center; padding: 0 24px;
    color: #86868b; font-size: 15px; text-align: center;
}
/* (the week in the left-hand frame has no bottom bar to clear) */
.in-week .container { padding-bottom: 16px; }
body {
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    background: #f5f5f7;
    color: #1d1d1f;
    -webkit-font-smoothing: antialiased;
    -webkit-tap-highlight-color: transparent;
}
.container {
    max-width: var(--page-w);
    margin: 0 auto;
    padding: calc(20px + env(safe-area-inset-top)) 16px calc(80px + env(safe-area-inset-bottom));
}
.header { margin-bottom: 16px; }
.app-title { font-size: 28px; font-weight: 700; margin-bottom: 2px; }
.app-subtitle { font-size: 14px; color: #86868b; }
/* Home page header: the conference's logo in place of a title, and Search.
   Fixed, and the same height as the top bar on the other pages (57px). */
.top-bar.home-bar { padding-left: 0; padding-right: 0; }
.top-bar-inner.home-bar-inner {   /* (same width and side padding as the page below, so the edges line up) */
    display: flex; align-items: center; justify-content: space-between; min-height: 44px; padding: 0 10px;
}
.home-bar .app-title { margin: 0; line-height: 1; }
.app-logo { display: block; height: 44px; width: auto; max-width: 100%; }
.home-bar .top-home { margin-right: -10px; }   /* the icon, not its tap area, lines up with the cards' edge */
.container.with-home-bar {   /* (10px at the sides, like the other pages) */
    padding-top: calc(57px + 12px + env(safe-area-inset-top)); padding-left: 10px; padding-right: 10px;
}
/* 57px = height of the fixed top bar */
.container.with-top-bar { padding-top: calc(57px + 12px + env(safe-area-inset-top)); padding-left: 10px; padding-right: 10px; }

/* Persistent top bar (all views except Conference): pinned to the top of the
   screen at all times */
.top-bar {
    position: fixed;
    top: 0;
    left: 0;
    right: 0;
    z-index: 50;
    background: rgba(245,245,247,0.92);
    -webkit-backdrop-filter: blur(20px);
    backdrop-filter: blur(20px);
    border-bottom: 1px solid #e5e5e5;
    padding: calc(6px + env(safe-area-inset-top)) 8px 6px;
    /* stay in view when the keyboard makes the browser pan the page (see the visual-viewport script) */
    transform: translateY(var(--vv-top, 0px));
}
.top-bar-inner {
    max-width: var(--page-w);
    margin: 0 auto;
    display: grid;
    grid-template-columns: 1fr auto 1fr;
    align-items: center;
    min-height: 44px;
}
.top-back {
    justify-self: start;
    display: inline-flex;
    align-items: center;
    gap: 4px;
    min-height: 44px;
    padding: 0 8px;
    font-size: 16px;
    font-weight: 500;
    color: #0071e3;
    text-decoration: none;
}
.top-back svg { flex-shrink: 0; }
/* Back-only bar (paper page): the back label is the session title */
.top-bar-back .top-bar-inner { grid-template-columns: minmax(0, 1fr) auto; }
.top-bar-back .top-back { max-width: 100%; min-width: 0; }
.top-bar-back .top-back span { min-width: 0; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.top-back svg { width: 11px; height: 19px; fill: none; stroke: currentColor; stroke-width: 2.4; stroke-linecap: round; stroke-linejoin: round; }
.top-center { text-align: center; min-width: 0; }
.top-title { font-size: 17px; font-weight: 700; line-height: 1.2; }
.top-sub { font-size: 12px; color: #86868b; }
.top-home {
    justify-self: end;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    width: 44px;
    height: 44px;
    color: #0071e3;
}
.top-actions { justify-self: end; display: flex; align-items: center; }
.top-actions .top-home { width: 40px; }
.header-row { display: flex; align-items: flex-start; justify-content: space-between; }
.bar-spacer { flex: 1; }
.top-home svg { width: 23px; height: 23px; fill: none; stroke: currentColor; stroke-width: 1.9; stroke-linecap: round; stroke-linejoin: round; }

/* Day view: session rows */
/* Wide top bar: session titles get all the space in the middle, on one line */
.top-bar-wide .top-bar-inner { grid-template-columns: auto minmax(0, 1fr) auto; gap: 4px; }
.top-bar-wide .top-title {
    font-size: 14px;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
}
.top-bar-wide .top-sub { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.top-bar-wide .top-back { padding: 0 4px; }

/* Session view: one card per paper */
.paper-list { display: flex; flex-direction: column; gap: 8px; }
.paper {
    /* the left bar: exactly the timetable's colours (no match, some, good, strong),
       starred or not; its text black on the light ones, white on red */
    --tier: #1d1d1f;
    --tier-bg: #ebedf0;
    position: relative;
    isolation: isolate;
    display: flex;
    align-items: stretch;
    min-height: 96px;
    background: #fff;
    border-radius: 12px;
    box-shadow: 0 1px 2px rgba(0,0,0,0.05);
    overflow: hidden;
    color: inherit;
    text-decoration: none;
    scroll-margin-top: calc(80px + env(safe-area-inset-top));
}
.paper.hidden { display: none; }
.paper:active { background: #fafafa; }
.paper.tier-mild, .detail.tier-mild { --tier: #1d1d1f; --tier-bg: #ffe08a; }
.paper.tier-warm, .detail.tier-warm { --tier: #1d1d1f; --tier-bg: #ff9f0a; }
.paper.tier-hot, .detail.tier-hot   { --tier: #fff; --tier-bg: #ff375f; }
/* The left bar: the score, and under it the star. The whole bar is the star's
   touch target (44px wide, as tall as the card). */
.paper-score {
    flex: 0 0 44px;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: flex-start;
    padding: 10px 0 0;
    background: var(--tier-bg);
    color: var(--tier);
    cursor: pointer;
    -webkit-tap-highlight-color: transparent;
}
.score-num { font-size: 12px; font-weight: 700; font-variant-numeric: tabular-nums; }
body.no-scores .score-num { display: none; }   /* no keywords yet: the bar holds just the star */
/* the star in the left bar: tap anywhere on the bar to star or unstar the
   paper without opening it */
.paper-star {
    flex: 1; align-self: stretch; display: flex; align-items: flex-start; justify-content: center;
    padding-top: 7px; color: inherit; opacity: 0.45;   /* an outline in the bar's text colour */
}
.paper-star svg { width: 26px; height: 26px; fill: none; stroke: currentColor; stroke-width: 1.7; stroke-linecap: round; stroke-linejoin: round; }
.paper-star:focus-visible { outline: 2px solid rgba(0,113,227,0.5); outline-offset: -3px; border-radius: 8px; }
/* starred: a solid purple star with a white edge, so it shows on every score colour */
.paper.starred .paper-star, .detail.starred .paper-star { opacity: 1; color: #fff; }
.paper.starred .paper-star svg, .detail.starred .paper-star svg { fill: #af52de; }
.paper-body { flex: 1; min-width: 0; padding: 9px 10px; }
.paper-meta { display: flex; flex-wrap: wrap; align-items: center; gap: 2px 8px; font-size: 11px; font-weight: 600; }
.paper-time { color: #0071e3; font-variant-numeric: tabular-nums; }
.paper-award { color: #9a6c00; }
.award-hm .paper-award, .paper-award.award-hm { color: #6e6e73; }   /* silver for honorable mention */
.paper-title { margin-top: 3px; font-size: 14px; font-weight: 600; line-height: 1.3; }
.paper-authors {
    margin-top: 4px;
    font-size: 12px;
    line-height: 1.35;
    color: #6e6e73;
}
.paper-thumb { position: relative; flex: 0 0 84px; align-self: flex-start; margin: 9px 10px 9px 0; }
/* An award winner's symbol (gold trophy / silver rosette) on a small white
   disc at the top right corner of its first-page picture: on the corner of a
   card's thumbnail, just inside the corner of the large picture on its page. */
.thumb-award {
    position: absolute; top: -7px; right: -7px; width: 26px; height: 26px; border-radius: 50%;
    display: flex; align-items: center; justify-content: center;
    background: #fff; box-shadow: 0 1px 3px rgba(0,0,0,0.28);
}
.thumb-award .aw { height: 16px; margin: 0; }
.hero .thumb-award { top: 10px; right: 10px; width: 46px; height: 46px; box-shadow: 0 1px 5px rgba(0,0,0,0.3); }
.hero .thumb-award .aw { height: 28px; }
.paper-thumb img {
    display: block;
    width: 100%;
    aspect-ratio: 17 / 22;
    object-fit: cover;
    object-position: top;
    border-radius: 0;
    background: #f0f0f2;
    box-shadow: 0 0 0 1px rgba(0,0,0,0.08);
}

/* Award winners' cards: a polished-metal border — gold for best paper, silver
   for honourable mention. The rim is a conic gradient with deep shadows and
   two white-hot highlights that drift round the card (--ang), one turn in 15
   seconds so the movement stays subtle, plus a soft metallic glow.
   (The large first-page picture on a paper's own page has no border, only
   the award badge.) */
@property --ang { syntax: "<angle>"; inherits: false; initial-value: 0deg; }
.award-best { --m0: #7a4e00; --m1: #c8930a; --m2: #ffd23a; --m3: #fff3b0; --glow: rgba(255, 196, 20, 0.55); }
.award-hm   { --m0: #4f5564; --m1: #8f96a6; --m2: #cfd4de; --m3: #f4f6fa; --glow: rgba(160, 170, 192, 0.6); }
/* (compound selectors so this wins over each card's own background) */
.paper.award {
    border: 3px solid transparent;
    background:
        linear-gradient(#fff, #fff) padding-box,
        conic-gradient(from var(--ang),
            var(--m0), var(--m1) 8%, var(--m2) 16%, var(--m3) 21%, #fff 24%, var(--m3) 27%,
            var(--m2) 33%, var(--m1) 42%, var(--m0) 50%,
            var(--m1) 58%, var(--m2) 66%, var(--m3) 71%, #fff 74%, var(--m3) 77%,
            var(--m2) 83%, var(--m1) 92%, var(--m0)) border-box;
    box-shadow: 0 0 0 0.5px var(--m1), 0 0 12px var(--glow);
    animation: rim-shine 15s linear infinite;
    /* (--rim: where on the way round this card starts, so that several winners
       on one page do not all glint together; set per card, see _rim) */
    animation-delay: var(--rim, 0s);
}
@keyframes rim-shine { to { --ang: 360deg; } }
@media (prefers-reduced-motion: reduce) {
    .award { animation: none; }
}

/* Content view: details card, then the first page */
.detail {
    /* (the left bar's colours: as on a paper card) */
    --tier: #1d1d1f;
    --tier-bg: #ebedf0;
    display: flex;
    align-items: stretch;
    background: #fff;
    border-radius: 12px;
    box-shadow: 0 1px 2px rgba(0,0,0,0.05);
    overflow: hidden;
}
.detail-main { flex: 1; min-width: 0; }
/* (the paper page's own score bar works like a card's: the score, and the star
   to tap, anywhere on the bar) */
.detail-head { display: flex; align-items: stretch; }
.detail-headline { flex: 1; min-width: 0; padding: 12px 12px 0 12px; }
.detail-body { padding: 10px 12px 6px 12px; }
.detail-headline .paper-award { display: block; margin-bottom: 3px; font-size: 11px; font-weight: 600; }
.detail-title { font-size: 17px; font-weight: 700; line-height: 1.25; letter-spacing: -0.1px; }
/* Authors: names only, run together, until affiliations are switched on —
   then one author per line with their institution, or institutions: one
   under the other, the first level with the name. */
.authors { display: flex; flex-wrap: wrap; gap: 1px 0; }
.author { display: flex; align-items: baseline; gap: 6px; font-size: 13px; line-height: 1.4; }
.author:not(:last-child)::after { content: ","; margin: 0 5px 0 -6px; color: #6e6e73; }
.author-name { flex-shrink: 0; color: #3a3a3c; text-decoration: none; }
a.author-name, .authors.show-aff a.author-name { color: #0071e3; }   /* links to the author's page */
.author-affs { display: none; flex-direction: column; min-width: 0; }
.author-aff { min-width: 0; font-size: 12px; color: #86868b; text-decoration: none; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.authors.show-aff { flex-direction: column; flex-wrap: nowrap; gap: 2px; }
.authors.show-aff .author::after { content: none; }
.authors.show-aff .author-name { font-weight: 600; color: #1d1d1f; }
.authors.show-aff .author-affs { display: flex; }
.aff-toggle {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    margin-top: 2px;
    padding: 4px 0;
    border: none;
    background: none;
    color: #86868b;
    font-size: 12px;
    font-weight: 500;
    font-family: inherit;
    cursor: pointer;
}
.aff-toggle::after { content: "›"; font-size: 14px; line-height: 1; transition: transform 0.15s; }
.aff-toggle[aria-expanded="true"]::after { transform: rotate(90deg); }
/* Where and when, set off by hairlines */
.detail-where { margin-top: 8px; padding: 10px 0; border-top: 1px solid #f0f0f2; font-size: 13px; line-height: 1.35; }
.detail-link { color: #0071e3; font-weight: 600; text-decoration: none; }
.detail-session { display: block; }
.detail-when { margin-top: 3px; display: flex; flex-wrap: wrap; align-items: baseline; gap: 0 8px; }
.detail-when .detail-link { font-weight: 500; }
.detail-room { color: #6e6e73; }
.detail-room::before { content: "·"; margin-right: 8px; color: #aeaeb2; }
.abstract { border-top: 1px solid #f0f0f2; font-size: 13px; }
.abstract summary {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 10px 0;
    font-weight: 600;
    cursor: pointer;
    list-style: none;
}
.abstract summary::-webkit-details-marker { display: none; }
.abstract summary::after { content: "›"; font-size: 17px; line-height: 1; color: #aeaeb2; transition: transform 0.15s; }
.abstract[open] summary::after { transform: rotate(90deg); }
.abstract p { padding-bottom: 8px; line-height: 1.5; color: #3a3a3c; white-space: pre-line; }
/* Paper actions, spread evenly across the bottom bar */
/* The paper page's bar (Star, Calendar, Map, PDF, Settings). Its buttons are
   exactly the size of the other pages' (Starred, Now, Settings): 56 x 40,
   icon 22px, label 9px, so nothing changes size from page to page or when a
   button is missing. They are spread across the bar, Settings at the right end
   where it is everywhere else. Every icon is the same grey; only a starred
   star takes colour. */
.action-bar { justify-content: space-between; gap: 0; }
.act-btn {
    flex: 0 0 56px;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 1px;
    height: 40px;
    border: none;
    border-radius: 12px;
    background: transparent;
    color: #6e6e73;
    font-size: 9px;
    line-height: 10px;
    letter-spacing: 0.02em;
    font-weight: 600;
    font-family: inherit;
    text-decoration: none;
    cursor: pointer;
}
.act-btn:active { background: #e5e5e7; }
.act-btn svg { width: 22px; height: 22px; fill: none; stroke: currentColor; stroke-width: 1.8; stroke-linecap: round; stroke-linejoin: round; }
.act-pdf svg { stroke-width: 1.5; }
.act-pdf .pdf-band { fill: currentColor; stroke: none; }
.act-pdf .pdf-text { fill: #fff; stroke: none; font-size: 5.4px; font-weight: 800; font-family: inherit; letter-spacing: 0.2px; }
.hero {
    position: relative;
    display: block;
    /* (a small picture: never wider than on the phone layout, where it is still sharp) */
    max-width: 528px;
    margin: 10px auto 0;
    background: #fff;
    border-radius: 0;
    box-shadow: 0 1px 2px rgba(0,0,0,0.05);
    overflow: hidden;
}
.hero img { display: block; width: 100%; height: auto; }

/* "Now" marker between papers while the session is running */
.now-line {
    display: flex;
    align-items: center;
    gap: 8px;
    margin: -2px 0;
    font-size: 11px;
    font-weight: 700;
    color: #ff375f;
    text-transform: uppercase;
    letter-spacing: 0.5px;
    /* when scrolled to, it stops just under the top bar (and the session's title row) */
    scroll-margin-top: calc(57px + 14px + env(safe-area-inset-top) + var(--sess-head, 0px));
}
.now-line::before, .now-line::after { content: ""; flex: 1; height: 2px; border-radius: 1px; background: #ff375f; }

.sess-list { display: flex; flex-direction: column; gap: 12px; }
.time-group { display: flex; flex-direction: column; gap: 4px; }
.time-group.hidden, .sess.hidden { display: none; }
/* Day view: a small time heading, with a hairline, where a new time slot begins */
.time-break {
    display: flex; align-items: center; gap: 8px; margin: 2px 4px 1px;
    font-size: 12px; font-weight: 700; color: #1d1d1f; font-variant-numeric: tabular-nums;
}
.time-break::after { content: ""; flex: 1; height: 1px; background: #d9d9de; }
.sess {
    display: block;
    padding: 7px 10px 7px;
    background: #fff;
    border-radius: 10px;
    box-shadow: 0 1px 2px rgba(0,0,0,0.05);
    color: inherit;
    text-decoration: none;
    /* keep a Now-jump target, and the time heading above it, clear of the top bar */
    scroll-margin-top: calc(90px + env(safe-area-inset-top));
}
.sess:active { background: #fafafa; }
.sess-meta { display: flex; align-items: center; gap: 8px; font-size: 11px; font-weight: 600; }
.sess-time { color: #0071e3; white-space: nowrap; font-variant-numeric: tabular-nums; }
.sess-type {
    color: #6e6e73;
    background: #f0f0f2;
    border-radius: 4px;
    padding: 1px 6px;
    white-space: nowrap;
}
.sess-room {
    margin-left: auto;
    min-width: 0;
    color: #86868b;
    font-weight: 500;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
}
.sess-title {
    margin-top: 2px;
    font-size: 13px;
    font-weight: 600;
    line-height: 1.25;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
}
.slots { display: flex; flex-wrap: wrap; align-items: center; gap: 5px 3px; margin-top: 5px; padding-bottom: 3px; }
/* A talk's dash is one seventh of the row at most (--talk-cols: the most
   talks any session has, set in _head), so that the fullest sessions span the
   card at any width, a pane on a desktop included, and the nth talk of every
   session still sits in the same column. (It was 48px, which is that on a
   phone and left most of a wide card empty.) */
.slot {
    position: relative;
    flex: 1 1 0;
    min-width: 14px;
    max-width: max(48px, calc((100% - (var(--talk-cols, 7) - 1) * 3px) / var(--talk-cols, 7)));
    height: 5px;
    border-radius: 2.5px;
    background: #e5e5e7;
}
/* Non-talk sessions (workshops, panels, meet-ups, keynotes...): slots share the full width */
.slots-fill .slot { max-width: none; }
.slot-mild { background: #ffe08a; }
.slot-warm { background: #ff9f0a; }
.slot-hot { background: #ff375f; }
.slots-many { display: flex; align-items: flex-end; gap: 8px; margin-top: 2px; }
.slot-grid {
    flex: 1; min-width: 0; display: grid; grid-template-columns: repeat(auto-fill, minmax(14px, 1fr));
    column-gap: 3px;
    /* two rows of dashes with room for an award symbol above and below each
       (3 + 5 + 7 + 5 + 3); a third row, symbols included, stays hidden */
    grid-auto-rows: 5px; row-gap: 7px; padding: 3px 0; max-height: 23px; overflow: hidden;
}
.slot-grid .slot { min-width: 0; max-width: none; }
.slot-more { font-size: 11px; font-weight: 600; color: #86868b; white-space: nowrap; padding-bottom: 2px; }
/* Award symbols (gold trophy = best paper, silver rosette = honorable mention;
   the images are added by _award_css). Next to text they sit on the line's
   middle; on a paper's dash in the Day view they are centred on the dash. */
.aw {
    /* the height is set here; the width follows from each symbol's own proportions (see _award_css) */
    display: inline-block; flex: none; height: 1.1em; width: auto; margin-right: 3px; vertical-align: -0.2em;
    background: center / contain no-repeat;
}
.slot .aw {
    position: absolute; left: 50%; top: 50%; transform: translate(-50%, -50%);
    height: 13px; margin: 0;
}
.slot-grid .slot .aw { height: 11px; }

/* Session view: the session's name on its own row, with its star */
/* (a second fixed row under the top bar, so it stays put however the page is
   scrolled or pulled; --sess-head is its height, measured by the script, and
   pushes the papers down by that much) */
.sess-head {
    position: fixed; left: 0; right: 0; top: calc(57px + env(safe-area-inset-top)); z-index: 40;
    background: rgba(245,245,247,0.92); -webkit-backdrop-filter: blur(20px); backdrop-filter: blur(20px);
    border-bottom: 1px solid #e5e5e5;
    transform: translateY(var(--vv-top, 0px));   /* moves with the top bar */
}
.sess-head-inner {
    max-width: var(--page-w); margin: 0 auto; padding: 12px 14px 10px;
    display: flex; align-items: flex-start; gap: 12px;
}
.container.with-sess-head { padding-top: calc(57px + env(safe-area-inset-top) + var(--sess-head, 94px) + 10px); }
.sess-head-main { flex: 1; min-width: 0; }
.sess-head-title { font-size: 20px; font-weight: 700; line-height: 1.25; }
.sess-head-sub { margin-top: 4px; font-size: 13px; color: #6e6e73; }
.sess-star {
    flex: 0 0 auto; display: flex; flex-direction: column; align-items: center; gap: 2px;
    min-width: 58px; padding: 7px 8px 6px; border: none; border-radius: 12px;
    background: #fff; box-shadow: 0 1px 2px rgba(0,0,0,0.05); color: #86868b;
    font-family: inherit; font-size: 10px; font-weight: 600; cursor: pointer;
}
.sess-star:active { background: #f0f0f2; }
.sess-star svg { width: 24px; height: 24px; fill: none; stroke: currentColor; stroke-width: 1.8; stroke-linecap: round; stroke-linejoin: round; }
.sess-star[aria-pressed="true"] { color: #af52de; }
.sess-star[aria-pressed="true"] svg { fill: #af52de; }

/* Starred things are purple (#af52de) everywhere, and purple wins over the
   score colours: a purple tile on the Conference page's timetable, a purple
   dash with a star on it in the Day view. On a paper card the left bar keeps
   its score colour and the star in it turns purple; starred search results
   get a little purple star. */
.slot.slot-star { background: #af52de; }
/* Day view: the star on a starred paper's dash (the script adds the element).
   An award winner's symbol and the star sit side by side; where the dash is
   too narrow for both, the award is the one that stays (the script measures
   the dash and marks it slot-tight). This was a container query once, with
   container-type on every dash: iOS Safari then shrank each dash that had a
   symbol on it to a stub. */
.slot .slot-st {
    position: absolute; left: 50%; top: 50%; transform: translate(-50%, -50%);
    height: 13px; aspect-ratio: 224 / 216;
    background: url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='224' height='216' viewBox='0.8 0.8 22.4 21.6'%3E%3Cpath fill='%23af52de' stroke='%23fff' stroke-width='4.4' stroke-linejoin='round' paint-order='stroke' d='M12 3.2l2.7 5.6 6.1.8-4.5 4.3 1.1 6.1L12 17.1 6.6 20l1.1-6.1L3.2 9.6l6.1-.8z'/%3E%3C/svg%3E") center / contain no-repeat;
}
.slot-grid .slot .slot-st { height: 11px; }
.slot-aw.slot-star .aw { left: calc(50% - 8px); }
.slot-aw.slot-star .slot-st { left: calc(50% + 8px); }
.slot-aw.slot-star.slot-tight .slot-st { display: none; }
.slot-aw.slot-star.slot-tight .aw { left: 50%; }
.gs-row.starred .gs-title::before { content: "★"; color: #af52de; margin-right: 5px; font-size: 13px; }

/* Day rows */
.day-list { display: flex; flex-direction: column; gap: 8px; }
.day-row {
    display: block;
    padding: 12px;
    background: #fff;
    border-radius: 12px;
    box-shadow: 0 1px 2px rgba(0,0,0,0.05);
    color: inherit;
    text-decoration: none;
}
.day-head { display: flex; align-items: center; gap: 12px; }
/* Timetable heatmap: time down, sessions across, one cell per paper */
/* Two columns for the whole day: the times, exactly as wide as the widest of
   them (so, right-aligned, the longest starts at the card's edge, under the
   day's name), and the timetable in all the rest. Each block is one row; its
   two parts are placed straight into the grid (the block itself has no box),
   and stripes take their height from the time column. */
/* (--cell: the height of one talk's cell, and of a line of the time column;
   --blockgap: the space between two time blocks) */
.heat {
    --cell: 8px; --blockgap: 8px;
    display: grid; grid-template-columns: max-content minmax(0, 1fr); gap: var(--blockgap) 6px; margin-top: 10px;
}
.heat-block { display: contents; }
.heat-time {
    display: flex; flex-direction: column; gap: 2px;
    font-size: 10px; font-weight: 700; color: #1d1d1f; text-align: right; white-space: nowrap;
    font-variant-numeric: tabular-nums;
}
.heat-time span { display: block; height: var(--cell); line-height: var(--cell); }
/* The week in the left-hand frame of a wide screen: a little taller than on a
   phone, and its times larger. More so where the frame itself is very wide. */
.in-week .heat { --cell: 10px; --blockgap: 10px; }
.in-week .heat-time { font-size: 12px; }
@media (min-width: 1000px) {
    .heat, .in-week .heat { --cell: 12px; --blockgap: 12px; column-gap: 10px; }
    .heat-time, .in-week .heat-time { font-size: 13px; }
}
/* A faint name over each block (Papers, Workshops, the keynote's title) on a
   translucent pill; it never blocks hover or taps. Long names wrap onto a second line. */
.heat-label {
    position: absolute; left: 50%; top: 50%; transform: translate(-50%, -50%);
    width: max-content; max-width: 96%; max-height: 100%; padding: 4px 14px; border-radius: 14px; text-align: center;
    background: rgba(255, 255, 255, 0.78); color: rgba(60, 60, 67, 0.72);
    font-size: 19px; font-weight: 700; letter-spacing: 0.04em; text-transform: uppercase; line-height: 22px;
    overflow: hidden; pointer-events: none;
    z-index: 3;   /* above the now bar and a hovered column, which is lifted over its neighbours */
}
/* The current (simulated) time on today's card: a light red bar across the
   timetable, placed by the script. Between two blocks it sits in the gap. */
.heat-now {
    position: absolute; left: 0; right: 0; height: 3px; margin-top: -1.5px; border-radius: 2px;
    background: #ff8a9c; box-shadow: 0 0 0 1px rgba(255, 255, 255, 0.9);
    z-index: 2; pointer-events: none;
}
.heat-now b {
    position: absolute; left: 0; top: 50%; transform: translateY(-50%);
    padding: 0 5px; border: 1px solid #ff8a9c; border-radius: 999px; background: #fff; color: #e8234e;
    font-size: 9px; font-weight: 700; line-height: 12px; letter-spacing: 0.05em; text-transform: uppercase;
}
/* Every block spans the full width, so a lone keynote is one massive bar. */
.heat-cols { position: relative; flex: 1; min-width: 0; display: flex; gap: 2px; align-items: stretch; }
.heat-col { flex: 1 1 0; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
.heat i { display: block; height: var(--cell); border-radius: 1.5px; background: #ebedf0; }
/* posters and demos: one small square each, filled top to bottom then across */
.heat-tiles { display: grid; grid-auto-flow: column; grid-auto-columns: 1fr; grid-template-rows: repeat(var(--r), 1fr); gap: var(--g); }
.heat-tiles i { height: auto; min-width: 0; border-radius: 1px; }
.heat-col + .heat-tiles { margin-left: 4px; }   /* each patch stands apart from the session before it */
.heat i.s { flex: 1; height: auto; }   /* a whole session as one stripe, as tall as its block */
.heat i.m { background: #ffe08a; }
.heat i.w { background: #ff9f0a; }
.heat i.h { background: #ff375f; }
/* Starred: the tile is purple, whatever its score (keep after the score colours). */
.heat i.st { background: #af52de; }
/* With a mouse the target is the session: its whole column, stripe or patch of squares. */
@media (hover: hover) and (pointer: fine) {
    .heat-col { cursor: pointer; border-radius: 2px; }
    /* dark frame with white on both sides of it, so it never sits tight against the neighbours */
    .heat-col:hover {
        outline: 2px solid #1d1d1f; outline-offset: 1px; box-shadow: 0 0 0 5px #fff;
        position: relative; z-index: 1;
    }
}
.heat-tip {
    position: fixed;
    z-index: 50;
    max-width: 260px;
    padding: 7px 10px;
    background: #1d1d1f;
    color: #fff;
    border-radius: 8px;
    font-size: 12px;
    line-height: 1.3;
    pointer-events: none;
    box-shadow: 0 4px 14px rgba(0,0,0,0.2);
    display: none;
}
.heat-tip b { display: block; font-size: 11px; font-weight: 600; opacity: 0.7; margin-bottom: 2px; }
.day-row:active { background: #fafafa; }
.day-row.hidden { display: none; }
.day-main { flex: 1; min-width: 0; }
.day-name-row { display: flex; align-items: center; gap: 8px; }
.day-name { font-size: 20px; font-weight: 700; }
.day-date { font-size: 13px; color: #86868b; margin-top: 2px; }
.today-pill {
    display: none;
    font-size: 11px;
    font-weight: 600;
    color: #0071e3;
    background: rgba(0,113,227,0.1);
    border-radius: 999px;
    padding: 2px 8px;
}
.day-row.today .today-pill { display: inline-block; }
.chev { font-size: 22px; color: #c7c7cc; flex-shrink: 0; }

.empty-state {
    display: none;
    text-align: center;
    padding: 40px 20px;
    font-size: 14px;
    color: #86868b;
}
.empty-state.show { display: block; }
.sim-note { margin-top: 16px; text-align: center; font-size: 11px; color: #aeaeb2; }

/* Bottom bar */
.bottom-bar {
    position: fixed;
    left: 0; right: 0; bottom: 0;
    background: rgba(255,255,255,0.92);
    -webkit-backdrop-filter: blur(20px);
    backdrop-filter: blur(20px);
    border-top: 1px solid #e5e5e5;
    /* just enough room for what is in it: 5px above and below a 40px row */
    padding: 5px 12px calc(5px + env(safe-area-inset-bottom));
    z-index: 50;
    /* stay above the keyboard (see the visual-viewport script) */
    transform: translateY(calc(-1 * var(--vv-gap, 0px)));
}
/* The bar's white carries on below it, so that when the keyboard pushes it up
   (or the page is pulled past its end) no page shows through underneath. */
.bottom-bar::after { content: ""; position: absolute; left: 0; right: 0; top: 100%; height: 400px; background: #fff; }
.bottom-bar .search-box { height: 38px; padding: 0 10px; }
/* (with four buttons beside it the box is narrow: its hint is set a touch
   smaller so "Page filter" fits on most phones - the script shortens it to
   "Filter" on narrower ones; what is typed stays 16px, or iOS would zoom) */
.bottom-bar .search-box input::placeholder { font-size: 15px; }
.bottom-bar-inner {
    max-width: var(--page-w);
    margin: 0 auto;
    display: flex;
    align-items: center;
    gap: 4px;
}
.bottom-bar-inner .search-box { margin-right: 4px; }
.search-box {
    flex: 1;
    min-width: 0;
    display: flex;
    align-items: center;
    gap: 6px;
    height: 44px;
    padding: 0 12px;
    background: #e5e5e7;
    border-radius: 12px;
}
.search-box svg { width: 18px; height: 18px; flex-shrink: 0; fill: none; stroke: #86868b; stroke-width: 2; stroke-linecap: round; }
.search-box input {
    flex: 1;
    min-width: 0;
    border: none;
    background: transparent;
    font-size: 16px; /* 16px stops iOS zooming on focus */
    font-family: inherit;
    color: #1d1d1f;
    outline: none;
    -webkit-appearance: none;
}
.bar-btn {
    flex-shrink: 0;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    gap: 4px;
    min-width: 44px;
    height: 40px;
    padding: 0 10px;
    border: none;
    border-radius: 12px;
    background: transparent;
    color: #6e6e73;
    font-size: 13px;
    font-weight: 600;
    font-family: inherit;
    text-decoration: none;
    cursor: pointer;
}
.bar-btn[hidden] { display: none; }
.bar-btn svg { width: 22px; height: 22px; fill: none; stroke: currentColor; stroke-width: 1.8; stroke-linecap: round; stroke-linejoin: round; }
.bar-btn.current { color: #af52de; }   /* on the Starred page */
.bar-btn-map.current { color: #0071e3; }   /* on the Map view */
/* Starred, Now, Map, Settings: the word sits under the icon, the pair centred in
   the bar. A fixed 52px each, whatever the word, so they never change size; the
   filter box takes what is left. */
.bar-btn-named { flex: 0 0 52px; min-width: 0; flex-direction: column; gap: 1px; padding: 0; }
.bar-btn-named span { font-size: 9px; line-height: 10px; letter-spacing: 0.02em; }
.bottom-bar .search-box input { text-overflow: ellipsis; }

/* Map view: a card per floor - its name, its plan, the rooms on it */
.floor {
    background: #fff; border-radius: 12px; box-shadow: 0 1px 2px rgba(0,0,0,0.05);
    padding: 14px; margin-bottom: 12px;
    scroll-margin-top: calc(57px + 10px + env(safe-area-inset-top));
}
.floor-name { font-size: 17px; font-weight: 700; letter-spacing: -0.01em; }
.floor-note { margin-top: 3px; font-size: 13px; color: #0071e3; }
/* (the plan's box has a fixed shape, so the page does not jump as plans load:
   here the shape of the export's own pictures, all 1000 x 583 - any other
   shape is fitted inside it) */
.floor-plan {
    position: relative;
    display: block; margin-top: 10px; aspect-ratio: 1000 / 583;
    background: #f5f5f7; border-radius: 8px; overflow: hidden;
}
.floor-plan img { display: block; width: 100%; height: 100%; object-fit: contain; }
/* Our own plans are whole pages of the venue's PDF (2000 x 1414), with a title
   strip across the top 184px that repeats the floor's name. The card shows the
   page without that strip (the box has the shape of the rest, the picture is
   fitted to its width and anchored at the bottom); a tap opens the whole page. */
.floor-plan-page { aspect-ratio: 2000 / 1230; background: #fff; border-radius: 0; }
.floor-plan-page img { object-fit: cover; object-position: 50% 100%; }
/* The room the view was opened for: a blue dot on the plan, white-edged so it
   shows on any colour, with a ring spreading out from it to catch the eye. */
.floor-pin {
    position: absolute; width: 16px; height: 16px; margin: -8px 0 0 -8px; border-radius: 50%;
    background: #0071e3; border: 3px solid #fff; box-shadow: 0 1px 5px rgba(0,0,0,0.55);
    pointer-events: none;
}
.floor-pin::after {
    content: ""; position: absolute; inset: -3px; border-radius: 50%;
    border: 2px solid #0071e3; animation: pin-pulse 1.8s ease-out infinite;
}
@keyframes pin-pulse { from { transform: scale(1); opacity: 0.9; } to { transform: scale(3.4); opacity: 0; } }
@media (prefers-reduced-motion: reduce) { .floor-pin::after { animation: none; } }
.floor-rooms { display: flex; flex-wrap: wrap; gap: 6px; margin-top: 10px; }
.floor-room { padding: 4px 9px; border-radius: 999px; background: #f0f0f2; font-size: 12px; color: #3a3a3c; }
.floor-room.here { background: #0071e3; color: #fff; font-weight: 600; }

/* Settings / onboarding */
.settings { display: flex; flex-direction: column; gap: 10px; }
.set-intro { font-size: 14px; line-height: 1.45; color: #3a3a3c; }
.set-card { background: #fff; border-radius: 12px; box-shadow: 0 1px 2px rgba(0,0,0,0.05); padding: 14px; }
.set-card h3 { font-size: 13px; font-weight: 600; color: #1d1d1f; text-transform: uppercase; letter-spacing: 0.04em; margin-bottom: 10px; }
.set-form { display: flex; gap: 8px; }
.set-form input {
    flex: 1; min-width: 0; height: 40px; padding: 0 12px;
    border: none; border-radius: 10px; background: #f0f0f2;
    font: inherit; font-size: 16px; color: inherit; outline: none;
    -webkit-appearance: none; appearance: none;
}
.set-form input:focus { box-shadow: 0 0 0 2px rgba(0,113,227,0.35); }
.set-btn {
    height: 40px; padding: 0 14px; border: none; border-radius: 10px;
    background: #0071e3; color: #fff; font: inherit; font-size: 15px; font-weight: 600; cursor: pointer;
}
.set-btn:disabled { opacity: 0.5; }
/* Reset the app (Advanced options): red, and it asks first, in the page itself */
.reset-hint { font-size: 13px; color: #86868b; line-height: 1.35; margin: 6px 0 10px; }
.reset-btn {
    height: 40px; padding: 0 14px; border: 1px solid #d70015; border-radius: 10px;
    background: #fff; color: #d70015; font: inherit; font-size: 15px; font-weight: 600; cursor: pointer;
}
.reset-btn.reset-yes { background: #d70015; color: #fff; }
.reset-confirm { display: flex; flex-wrap: wrap; align-items: center; gap: 10px 14px; }
.reset-confirm[hidden], .reset-btn[hidden] { display: none; }
.reset-q { flex: 1 0 100%; font-size: 14px; font-weight: 600; color: #1d1d1f; }
.set-status { font-size: 13px; color: #86868b; margin-top: 8px; line-height: 1.35; }
.set-status:empty { display: none; }
.set-status.error { color: #d70015; }
.who-results { display: flex; flex-direction: column; margin-top: 4px; }
.who-results:empty { display: none; }
.who-result {
    display: block; width: 100%; text-align: left; padding: 10px 2px;
    border: none; border-top: 1px solid #f0f0f2; background: none;
    font: inherit; color: inherit; cursor: pointer;
}
.who-result:first-child { border-top: none; }
.who-more {
    display: block; width: 100%; text-align: left; padding: 11px 2px 5px;
    border: none; border-top: 1px solid #f0f0f2; background: none;
    font: inherit; font-size: 14px; color: #0071e3; cursor: pointer;
}
.who-name { font-size: 15px; font-weight: 600; }
.set-sublabel { display: block; font-size: 13px; font-weight: 600; color: #3a3a3c; margin: 16px 0 6px; }
.set-sublabel.first { margin-top: 0; }
.who-aff { font-weight: 400; color: #6e6e73; }
.who-sub { font-size: 12px; color: #86868b; margin-top: 1px; }
.who-picked { display: none; align-items: center; gap: 10px; margin-bottom: 10px; }
.who-picked.show { display: flex; }
.who-picked > div { flex: 1; min-width: 0; }
.who-clear { border: none; background: none; color: #0071e3; font: inherit; font-size: 14px; cursor: pointer; padding: 6px 2px; }
.set-head { display: flex; align-items: center; justify-content: space-between; margin-bottom: 10px; }
.set-head h3 { margin-bottom: 0; }
.set-head .who-clear { padding: 0 2px; }
.kw-list { display: flex; flex-wrap: wrap; gap: 6px; margin-bottom: 10px; }
.kw-list:empty { display: none; }
.kw {
    display: inline-flex; align-items: center; gap: 2px; height: 32px; padding: 0 4px 0 12px;
    border-radius: 999px; background: rgba(0,113,227,0.1); color: #0058b0; font-size: 14px; font-weight: 500;
}
.kw.none { background: #f0f0f2; color: #86868b; }
.kw-n { font-size: 11px; font-weight: 600; opacity: 0.6; margin-left: 5px; }
.kw button {
    width: 26px; height: 26px; border: none; background: none; color: inherit;
    font-size: 17px; line-height: 1; cursor: pointer; opacity: 0.6; padding: 0;
}
/* relevance legend: the four colours a paper's score can take, with the
   score at each edge written under it */
.scale-bars { display: flex; gap: 2px; }
/* (widths follow the scores: grey is 0-1, then 1-4, 4-7 and 7-10) */
.scale-bar { flex: 3; height: 14px; }
.scale-bar.scale-none { flex: 1; }
.scale-bar:first-child { border-radius: 7px 0 0 7px; }
.scale-bar:last-child { border-radius: 0 7px 7px 0; }
.scale-none { background: #ebedf0; }
.scale-mild { background: #ffe08a; }
.scale-warm { background: #ff9f0a; }
.scale-hot { background: #ff375f; }
.scale-ticks {
    position: relative; height: 15px; margin-top: 5px;
    font-size: 12px; font-weight: 700; line-height: 15px; color: #1d1d1f; font-variant-numeric: tabular-nums;
}
.scale-ticks span { position: absolute; top: 0; transform: translateX(-50%); }
.scale-ticks span:nth-child(1) { left: 0; transform: none; }
.scale-ticks span:nth-child(2) { left: 10%; }
.scale-ticks span:nth-child(3) { left: 40%; }
.scale-ticks span:nth-child(4) { left: 70%; }
.scale-ticks span:nth-child(5) { right: 0; transform: none; }
.sim-days { display: flex; gap: 6px; }
.sim-day {
    flex: 1; min-width: 0; height: 40px; padding: 0; border: none; border-radius: 10px; background: #f0f0f2;
    color: #1d1d1f; font: inherit; font-size: 14px; font-weight: 500; white-space: nowrap; cursor: pointer;
}
.sim-day[aria-pressed="true"] { background: #0071e3; color: #fff; font-weight: 600; }
.sim-time { display: flex; align-items: center; justify-content: space-between; gap: 12px; margin-top: 10px; font-size: 15px; font-weight: 600; }
.sim-time input {
    height: 40px; min-width: 110px; padding: 0 12px; border: none; border-radius: 10px; background: #f0f0f2;
    font: inherit; font-size: 16px; font-weight: 400; color: #1d1d1f; outline: none;
}
.sim-time input:focus { box-shadow: 0 0 0 2px rgba(0,113,227,0.35); }
/* a folded settings card: heading, current value and a chevron; opens to the choices */
.set-fold > summary { display: flex; align-items: center; gap: 8px; cursor: pointer; list-style: none; }
.set-fold > summary::-webkit-details-marker { display: none; }
.set-fold > summary h3 { flex: 1; margin: 0; }
.fold-value { font-size: 14px; color: #6e6e73; }
.fold-chev { font-size: 22px; line-height: 1; color: #c7c7cc; transition: transform 0.15s; }
.set-fold[open] > summary .fold-chev { transform: rotate(90deg); }
.fold-body { margin-top: 12px; }
.fold-more { margin-top: 18px; padding-top: 14px; border-top: 1px solid #f0f0f2; }
/* The thresholds: the colour bar with a round handle on each boundary. Each
   handle is the thumb of a range input stretched over the bar; the inputs
   themselves are see-through and let touches pass, only the thumbs take them.
   A thumb's centre travels from 13px to (width - 13px), so the bar and its
   numbers are inset by 13px to sit exactly under the handles. */
.tier-slider { position: relative; padding-top: 6px; }
.tier-slider .scale-bars, .tier-slider .scale-ticks { margin-left: 13px; margin-right: 13px; }
.tier-slider .scale-bars { gap: 0; }
.tier-slider .scale-bar { height: 16px; }
.tier-range {
    position: absolute; left: 0; top: 0; width: 100%; height: 28px; margin: 0; padding: 0;
    background: none; -webkit-appearance: none; appearance: none; pointer-events: none;
}
.tier-range::-webkit-slider-runnable-track { height: 28px; background: transparent; }
.tier-range::-moz-range-track { height: 28px; background: transparent; }
.tier-range::-webkit-slider-thumb {
    -webkit-appearance: none; appearance: none; pointer-events: auto; cursor: grab;
    box-sizing: border-box; width: 26px; height: 26px; margin-top: 1px; border-radius: 50%;
    background: #fff; border: 2px solid #1d1d1f; box-shadow: 0 1px 3px rgba(0,0,0,0.3);
}
.tier-range::-moz-range-thumb {
    pointer-events: auto; cursor: grab; box-sizing: border-box; width: 26px; height: 26px; border-radius: 50%;
    background: #fff; border: 2px solid #1d1d1f; box-shadow: 0 1px 3px rgba(0,0,0,0.3);
}
.tier-range:focus-visible::-webkit-slider-thumb { outline: 2px solid rgba(0,113,227,0.6); outline-offset: 2px; }
.tier-slider .scale-ticks { margin-top: 12px; }
.fold-title { font-size: 13px; font-weight: 600; color: #3a3a3c; }
.cal-opts { display: flex; flex-direction: column; margin-top: 10px; }
.cal-opt {
    display: flex; align-items: center; justify-content: space-between; height: 42px; padding: 0 2px;
    border: none; border-top: 1px solid #f0f0f2; background: none;
    font: inherit; font-size: 15px; color: #1d1d1f; text-align: left; cursor: pointer;
}
.cal-opt[aria-pressed="true"] { color: #0071e3; font-weight: 600; }
.cal-opt[aria-pressed="true"]::after { content: "✓"; }
.exp-status { margin: 0 0 10px; }
.exp-btn { width: 100%; }
.set-done {
    display: block; text-align: center; height: 46px; line-height: 46px; border-radius: 12px;
    background: #1d1d1f; color: #fff; font-size: 16px; font-weight: 600; text-decoration: none; margin-top: 4px;
}
.set-done.skip { background: none; color: #0071e3; }
.set-note { font-size: 12px; color: #86868b; line-height: 1.4; padding: 2px 6px 8px; }
.set-replay { display: block; text-align: center; font-size: 14px; color: #0071e3; text-decoration: none; padding: 6px 0 24px; }

/* Topics: the CHI keyword list, an area at a time, each topic a chip to tap */
.topic-hint { font-size: 13px; color: #86868b; line-height: 1.35; margin: 10px 0 2px; }
.topic-list { margin-top: 8px; }
.topic-area { border-top: 1px solid #f0f0f2; }
.topic-area:first-child { border-top: none; }
.topic-area > summary {
    display: flex; align-items: center; gap: 8px; padding: 12px 2px; cursor: pointer; list-style: none;
    font-size: 15px; font-weight: 600;
}
.topic-area > summary::-webkit-details-marker { display: none; }
.topic-area-name { flex: 1; }
/* (how many of the area's topics are picked) */
.topic-n { font-size: 12px; font-weight: 700; color: #fff; background: #0071e3; border-radius: 99px; padding: 1px 7px; }
.topic-n:empty { display: none; }
.topic-area[open] > summary .fold-chev { transform: rotate(90deg); }
.topic-chips { display: flex; flex-wrap: wrap; gap: 7px; padding: 0 0 14px; }
.topic-chip {
    border: 1px solid #d2d2d7; background: #fff; border-radius: 99px; padding: 7px 12px;
    font: inherit; font-size: 14px; color: #1d1d1f; text-align: left; cursor: pointer;
}
.topic-chip[aria-pressed="true"] { background: #0071e3; border-color: #0071e3; color: #fff; }

/* --- The walk-through (body.ob): this page one step at a time ----------------
   Its own header (back a step, three dots, Skip) and one button at the bottom
   replace the top bar and Done; of the page's parts only those whose data-step
   is the current step are shown. */
.ob-bar, .ob-foot, .ob-head, .ob-links, .ob-local { display: none; }
.ob .top-bar:not(.ob-bar) { display: none; }
.ob .ob-bar, .ob .ob-foot { display: block; }
.ob .settings > * { display: none; }
.ob[data-step="intro"] .settings > [data-step="intro"],
.ob[data-step="you"] .settings > [data-step="you"],
.ob[data-step="topics"] .settings > [data-step="topics"],
.ob[data-step="keywords"] .settings > [data-step="keywords"] { display: block; }
.ob[data-step="you"] .settings > .ob-links[data-step="you"],
.ob[data-step="keywords"] .settings > .ob-links[data-step="keywords"] { display: flex; }
/* (on the keywords step the colour scale comes after the keywords, not before) */
.ob .settings > #scale-card { order: 8; }
.ob .settings > .ob-local { order: 9; }
.ob .orcid-part { display: none; }
.ob.ob-orcid-open .orcid-part { display: block; }
.ob.ob-orcid-open #ob-orcid { display: none; }
.ob-back {
    justify-self: start; display: inline-flex; align-items: center; gap: 4px; min-height: 44px; padding: 0 8px;
    border: none; background: none; font: inherit; font-size: 16px; font-weight: 500; color: #0071e3; cursor: pointer;
}
.ob-back[hidden] { display: inline-flex; visibility: hidden; }   /* (still takes its place, so the dots stay centred) */
.ob-back svg { width: 11px; height: 19px; fill: none; stroke: currentColor; stroke-width: 2.4; stroke-linecap: round; stroke-linejoin: round; }
.ob-dots { display: flex; gap: 7px; }
.ob-dots span { width: 7px; height: 7px; border-radius: 50%; background: #c7c7cc; }
.ob-dots span.on { background: #1d1d1f; }
.ob-skip {
    justify-self: end; display: inline-flex; align-items: center; min-height: 44px; padding: 0 8px;
    font-size: 16px; color: #0071e3; text-decoration: none;
}
.ob-head { padding: 8px 6px 4px; }
.ob-head h2 { font-size: 26px; font-weight: 700; letter-spacing: -0.02em; line-height: 1.15; }
.ob-head p { margin-top: 6px; font-size: 15px; line-height: 1.4; color: #3a3a3c; }
.ob-links { flex-direction: column; align-items: flex-start; padding: 0 6px; }
.ob-link { border: none; background: none; font: inherit; font-size: 15px; color: #0071e3; padding: 9px 0; text-align: left; cursor: pointer; }
.ob-foot { padding-top: 8px; padding-bottom: calc(8px + env(safe-area-inset-bottom)); }
.ob-foot .bottom-bar-inner { display: block; }
.ob-next { width: 100%; margin-top: 0; border: none; font-family: inherit; cursor: pointer; }
.ob-next.skip { background: #e5e5e7; color: #1d1d1f; }
.ob .settings { padding-bottom: calc(96px + env(safe-area-inset-bottom)); }
/* the topic list is the whole step there: no fold, no note */
.ob #topics-card { padding: 2px 14px; }
.ob #topics-card > summary, .ob #topics-card > .topic-hint { display: none; }
.ob #topics-card .topic-list { margin-top: 0; }
/* Step 1's picture: the week view on a little phone (the real page, scaled
   down: --s is set by the script), with notes beside it and arrows from each
   note to what it is about. The notes and arrows come in one after another. */
.ob-demo { position: relative; display: grid; grid-template-columns: min(54%, 236px) 1fr; column-gap: 14px; margin-top: 16px; }
.ob-phone { border: 5px solid #1d1d1f; border-radius: 24px; background: #1d1d1f; box-shadow: 0 6px 20px rgba(0,0,0,0.16); }
.ob-screen { position: relative; aspect-ratio: 375 / 718; border-radius: 19px; overflow: hidden; background: #f5f5f7; --s: 0.5; }
.ob-status {
    position: absolute; left: 0; right: 0; top: 0; height: calc(28px * var(--s)); z-index: 1;
    display: flex; align-items: center; justify-content: center; background: #f5f5f7;
}
.ob-island { width: 28%; height: 58%; border-radius: 99px; background: #1d1d1f; }
.ob-screen iframe {
    position: absolute; left: 0; top: calc(28px * var(--s)); width: 375px; height: 690px; border: 0;
    transform: scale(var(--s)); transform-origin: 0 0; pointer-events: none; background: #f5f5f7;
}
.ob-notes { position: relative; list-style: none; }
.ob-notes li { position: absolute; left: 0; right: 0; font-size: 14px; font-weight: 600; line-height: 1.25; color: #1d1d1f; }
.ob-arrows { position: absolute; left: 0; top: 0; width: 100%; height: 100%; overflow: visible; pointer-events: none; }
.ob-notes li, .ob-arrows g { opacity: 0; transition: opacity 0.5s; }
.ob-demo.shown .ob-notes li, .ob-demo.shown .ob-arrows g { opacity: 1; transition-delay: calc(var(--i, 0) * 0.9s + 0.2s); }
@media (prefers-reduced-motion: reduce) { .ob-notes li, .ob-arrows g { transition: none; } }
/* In a window wider than a phone (a tablet, a desktop) the picture is as large
   as fits between the heading and the button without scrolling - up to 400px
   wide, never smaller than on a phone - and the notes are larger to match.
   (0.522 = the little phone's width over its height; the script redraws the
   page inside it and the arrows whenever the window changes.) */
@media (min-width: 700px) {
    .ob-demo { grid-template-columns: min(54%, clamp(236px, calc((100vh - 270px) * 0.522), 400px)) 1fr; column-gap: 24px; }
    .ob-notes li { font-size: 18px; }
    .ob-head p { font-size: 17px; }
}

/* Author view */
.person-head { display: flex; align-items: flex-start; gap: 12px; padding: 6px 6px 14px; }
.person-main { flex: 1; min-width: 0; }
.person-name { font-size: 26px; font-weight: 700; letter-spacing: -0.02em; line-height: 1.15; }
.person-affs { display: flex; flex-direction: column; align-items: flex-start; gap: 3px; margin-top: 4px; }
.person-aff { font-size: 15px; line-height: 1.25; color: #0071e3; text-decoration: none; }
.person-count { margin-top: 6px; font-size: 13px; color: #86868b; }

/* Affiliation view */
.segs { display: flex; gap: 2px; padding: 2px; margin: 0 0 10px; background: #e5e5e7; border-radius: 10px; }
.seg {
    flex: 1; height: 34px; border: none; border-radius: 8px; background: none;
    font: inherit; font-size: 14px; font-weight: 600; color: #6e6e73; cursor: pointer;
}
.seg.on { background: #fff; color: #1d1d1f; box-shadow: 0 1px 2px rgba(0,0,0,0.12); }
.people-list { display: flex; flex-direction: column; gap: 6px; }
.people-list[hidden], .paper-list[hidden] { display: none; }
.person-row {
    display: flex; align-items: center; gap: 10px; min-height: 48px; padding: 8px 10px 8px 14px;
    background: #fff; border-radius: 10px; box-shadow: 0 1px 2px rgba(0,0,0,0.05);
    color: inherit; text-decoration: none;
}
.pr-name { flex: 1; min-width: 0; font-size: 15px; font-weight: 600; }
.pr-n { font-size: 12px; color: #86868b; white-space: nowrap; }

/* Global search */
.gs-box { background: #fff; box-shadow: 0 1px 2px rgba(0,0,0,0.05); flex: none; }
.gs-award { color: #9a6c00; }
.gs-award.hm { color: #6e6e73; }
.gs-results { display: flex; flex-direction: column; gap: 6px; margin-top: 10px; padding-bottom: 24px; }
.gs-head { font-size: 12px; font-weight: 600; color: #86868b; text-transform: uppercase; letter-spacing: 0.04em; margin: 10px 4px 2px; }
.gs-row {
    display: flex; gap: 10px; align-items: flex-start; padding: 10px 12px;
    background: #fff; border-radius: 10px; box-shadow: 0 1px 2px rgba(0,0,0,0.05);
    color: inherit; text-decoration: none;
}
.gs-dot { flex: 0 0 8px; height: 8px; border-radius: 2px; margin-top: 5px; background: #e5e5e7; }
.gs-dot.mild { background: #ffe08a; }
.gs-dot.warm { background: #ff9f0a; }
.gs-dot.hot { background: #ff375f; }
.gs-main { flex: 1; min-width: 0; }
.gs-title { font-size: 14px; font-weight: 600; line-height: 1.3; }
.gs-sub { font-size: 12px; color: #6e6e73; line-height: 1.35; margin-top: 2px; }
.gs-where { font-size: 11px; font-weight: 600; color: #0071e3; margin-top: 3px; }
.gs-row mark { background: #fff3b0; color: inherit; border-radius: 2px; }
"""

# ---------------------------------------------------------------------------
# Client behaviour: toggles + star counts, persisted in localStorage
# ---------------------------------------------------------------------------
_JS_NAV = """
// The colour a score gets. The cut-offs (yellow from, orange from, red from, on
// the 0-100 scale) default to 1, 4 and 7 out of 10 and can be moved in Settings
// > Advanced options (chi27.tiers). A paper nothing matched (score 0) is always grey.
window.chi27Tiers = function () {
  let t = null;
  try { t = JSON.parse(localStorage.getItem('chi27.tiers')); } catch (e) {}
  const ok = Array.isArray(t) && t.length === 3 && t[0] <= t[1] && t[1] <= t[2] &&
    t.every(function (x) { return typeof x === 'number' && x >= 0 && x <= 100; });
  // (the handles move in whole points; a half point stored by an earlier version is rounded)
  return ok ? t.map(function (x) { return Math.round(x / 10) * 10; }) : [10, 40, 70];
};
window.chi27Tier = (function () {
  const t = window.chi27Tiers();
  return function (v) { return !(v > 0) ? 'low' : v >= t[2] ? 'hot' : v >= t[1] ? 'warm' : v >= t[0] ? 'mild' : 'low'; };
})();
// The simulated clock. It starts at the time chosen in Settings (chi27.now), or
// at the default, and then runs at normal speed: chi27.nowAt is the real moment
// it was started. When it would run past midnight it starts over from the
// chosen time, so coming back days later does not land after the conference.
window.chi27Now = function (def) {
  const ok = function (v) { return typeof v === 'string' && /^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}$/.test(v); };
  let base = def, at = NaN;
  try {
    const v = JSON.parse(localStorage.getItem('chi27.now'));
    if (ok(v)) base = v;
    at = Number(JSON.parse(localStorage.getItem('chi27.nowAt')));
  } catch (e) {}
  const real = Date.now();
  // (UTC arithmetic on a wall-clock time: only the difference matters)
  let t = at <= real ? new Date(Date.parse(base + ':00Z') + (real - at)).toISOString().slice(0, 16) : '';
  if (t.slice(0, 10) !== base.slice(0, 10)) {
    t = base;
    try { localStorage.setItem('chi27.nowAt', JSON.stringify(real)); } catch (e) {}
  }
  return t;
};
// On a phone the keyboard covers the bottom of the page without resizing it:
// the browser pans the page to show the box being typed in, so the fixed top
// bar slides off the top and the fixed bottom bar is left floating. Keep both
// on the part of the page that is actually visible. --vv-top is how far the
// visible part has been pushed down, --vv-gap how much is hidden below it.
(function () {
  const vv = window.visualViewport;
  if (!vv) return;
  const root = document.documentElement;
  let raf = 0;
  const place = function () {
    raf = 0;
    // Only while something is being typed into. The visible part also shifts
    // for a moment when the page is scrolled or pulled past its top and the
    // browser's toolbar slides in or out; following that tore the top bar away
    // from the top of the screen.
    const el = document.activeElement;
    const typing = !!el && (el.tagName === 'TEXTAREA' || el.isContentEditable ||
      (el.tagName === 'INPUT' && !/^(range|checkbox|radio|button|submit|file|color)$/.test(el.type || '')));
    const zoomed = Math.abs(vv.scale - 1) > 0.01;        // pinch-zoom: leave everything alone
    // (only a keyboard hides that much; a browser toolbar coming and going is ignored)
    const keyboard = typing && !zoomed && window.innerHeight - vv.height > 100;
    const top = keyboard ? Math.max(0, Math.round(vv.offsetTop)) : 0;
    const gap = keyboard ? Math.max(0, Math.round(window.innerHeight - vv.height - vv.offsetTop)) : 0;
    root.style.setProperty('--vv-top', top + 'px');
    root.style.setProperty('--vv-gap', gap + 'px');
  };
  const queue = function () { if (!raf) raf = requestAnimationFrame(place); };
  vv.addEventListener('resize', queue);
  vv.addEventListener('scroll', queue);
  // (and the moment typing starts or stops: the bars go straight back when it stops)
  document.addEventListener('focusin', queue);
  document.addEventListener('focusout', queue);
})();
// Wide screens (1000px and up: a desktop, a tablet on its side) show two frames
// side by side: the week on the left and, beside it, the page opened from it,
// which is used just as on a phone. The week page's script builds the two
// frames (buildSplit, in the main script) and leaves window.chi27Split in the
// page that holds them; the frames are named chi27-week and chi27-pane.
(function () {
  const wide = window.matchMedia('(min-width: 1000px)');
  const path = location.pathname;
  const isWeek = function (p) { return p === '/chi27' || p === '/chi27/' || p === '/chi27/week'; };
  let top = false, split = null;
  try { top = window.top === window; } catch (e) {}
  try { if (!top) split = window.parent.chi27Split || null; } catch (e) {}
  // (what the right-hand frame starts with is not a page to look at on its own)
  if (top && path === '/chi27/empty') { location.replace('/chi27' + location.search); return; }
  // (the walk-through of a first visit is a page of its own: left alone)
  const walk = path.indexOf('/chi27/settings') === 0 && document.body.classList.contains('ob');
  if (top && !walk) {
    // Turning a tablet, or resizing a window across the line: the other layout.
    if (wide.addEventListener) wide.addEventListener('change', function () { location.reload(); });
    // A page opened on its own on a wide screen (a link, a reload) goes beside
    // the week: the week page is told which in its #fragment.
    let seen = false;
    try { seen = !!localStorage.getItem('chi27.profile'); } catch (e) {}
    if (!isWeek(path) && wide.matches && seen) {
      const now = new URLSearchParams(location.search).get('now');
      location.replace('/chi27' + (now ? '?now=' + encodeURIComponent(now) : '') +
        '#' + path + location.search + location.hash);
    }
  }
  // In the right-hand frame, going up to the week (Back on a day, the Home
  // button) empties the frame instead: the week is already on show beside it.
  if (split && window.name === 'chi27-pane') {
    document.addEventListener('click', function (e) {
      const a = e.target.closest ? e.target.closest('a[href]') : null;
      if (!a || e.defaultPrevented || a.target === '_blank') return;
      let u = null;
      try { u = new URL(a.href); } catch (err) { return; }
      if (u.origin !== location.origin || !isWeek(u.pathname)) return;
      e.preventDefault();
      split.close();
    });
  }
})();
// The back button always goes up to the parent page (paper -> session -> day
// -> week). So that the parent comes back where it was left rather than at its
// top: every page notes how far down it is scrolled (and what its filter box
// says) when it is left, and the back button (or Done in Settings) asks the
// page it goes to to put itself back there. See the end of the main script.
// A page also notes which page it was left for. Going back up to it from that
// same page restores the exact spot; going up to it from somewhere else (a
// paper opened from Starred or Search) shows it scrolled to that paper's row.
(function () {
  const here = location.pathname + location.search;
  let leftFor = '';
  const save = function () {
    try {
      const f = document.getElementById('page-filter');
      sessionStorage.setItem('chi27.pos:' + here, JSON.stringify({
        y: Math.round(window.scrollY), q: f ? f.value : '', to: leftFor }));
    } catch (e) {}
  };
  window.addEventListener('pagehide', save);
  document.addEventListener('click', function (e) {
    const a = e.target.closest ? e.target.closest('a[href]') : null;
    if (!a || e.defaultPrevented) return;      // (prevented: the click did something other than follow the link)
    let u = null;
    try { u = new URL(a.href); } catch (err) { return; }
    leftFor = u.pathname;
    save();                                    // (some browsers are late with pagehide)
    if (!a.classList.contains('top-back') && a.id !== 'done') return;
    try {
      sessionStorage.setItem('chi27.restore', JSON.stringify({
        to: u.pathname + u.search, from: location.pathname, t: Date.now() }));
    } catch (err) {}
  });
})();
(function () {
  // Settings should return to the page it was opened from, not to the home page.
  if (location.pathname.indexOf('/chi27/settings') === 0) return;
  document.querySelectorAll('a[href="/chi27/settings"]').forEach(function (a) {
    a.href = '/chi27/settings?next=' + encodeURIComponent(location.pathname + location.search);
  });
})();
(function () {
  // Carry a ?now= override (simulated clock) across in-app links.
  const now = new URLSearchParams(location.search).get('now');
  if (!now) return;
  document.querySelectorAll('a[href^="/chi27"]').forEach(function (a) {
    const u = new URL(a.href);
    u.searchParams.set('now', now);
    a.href = u.pathname + u.search;
  });
})();
"""

_JS = _JS_NAV + """
(function () {
  const store = {
    get(k, fallback) {
      try { const v = localStorage.getItem(k); return v === null ? fallback : JSON.parse(v); }
      catch (e) { return fallback; }
    },
    set(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); } catch (e) {} },
  };
  const rows = Array.from(document.querySelectorAll('.frow'));
  const groups = Array.from(document.querySelectorAll('.time-group'));
  const nowBtn = document.getElementById('now-toggle');
  const empty = document.getElementById('empty-state');

  // Demo (?demo=1 on the week view, shown on the walk-through's little phone):
  // example scores and a fixed time, and nothing of the visitor's own is read.
  const DEMO = window.CHI27_DEMO || null;
  // Starred things, in one list: content ids, plus a key for each group that
  // was starred as a whole (a session's id, "a<person id>", "f:<affiliation>").
  const starred = new Set(DEMO ? [] : (store.get('chi27.starred', []) || []).map(String));
  // The clock is simulated and keeps running (see chi27Now); everything that
  // shows the time is drawn by showClock() further down. A ?now= in the address
  // is a fixed override, for testing and links.
  const fixedNow = !!DEMO || !!new URLSearchParams(location.search).get('now');
  const readNow = function () { return fixedNow ? SIM_NOW : chi27Now(SIM_NOW); };
  let NOW = readNow();
  let today = NOW.slice(0, 10);

  // --- Scores: computed on this device in Settings, kept in localStorage ---
  // First visit: send people to onboarding (only if storage actually works,
  // otherwise they would be bounced there on every page).
  if (!DEMO && !store.get('chi27.profile', null)) {
    let ok = false;
    try { localStorage.setItem('chi27.t', '1'); localStorage.removeItem('chi27.t'); ok = true; } catch (e) {}
    if (ok) {
      location.replace('/chi27/settings?next=' + encodeURIComponent(location.pathname + location.search + location.hash));
      return;
    }
  }
  // --- Wide screens: two frames side by side ("split", see the top) -----------
  // `split`: this page is in one of the two frames; `inWeek`: the left one.
  let atTop = false, split = null;
  try { atTop = window.top === window; } catch (e) {}
  try { if (!atTop && !DEMO) split = window.parent.chi27Split || null; } catch (e) {}
  const inWeek = !!split && window.name === 'chi27-week';
  if (VIEW === 'conference' && !DEMO) {
    // (the week asked for in the right-hand frame - by Done in Settings, say:
    // it is already on show on the left, so that frame is emptied instead)
    if (split && !inWeek) { location.replace('/chi27/empty' + location.search); return; }
    if (atTop) {
      // (/chi27/week is the left-hand frame's address, not a page of its own)
      if (location.pathname === '/chi27/week') { location.replace('/chi27' + location.search + location.hash); return; }
      // "#/chi27/..." names the page to show in the right-hand frame.
      const open = location.hash.indexOf('#/chi27/') === 0 ? location.hash.slice(1) : '';
      if (window.matchMedia('(min-width: 1000px)').matches) { buildSplit(open); return; }
      if (open) { location.replace(open); return; }       // (such a link opened on a phone: just that page)
    }
    document.documentElement.classList.remove('split-boot');
  }
  // The page holding the two frames: everything on it is replaced by them.
  function buildSplit(open) {
    const isWeek = function (p) { return p === '/chi27' || p === '/chi27/' || p === '/chi27/week'; };
    const frame = function (name, cls, url, title) {
      const f = document.createElement('iframe');
      f.name = name;
      f.className = cls;
      f.title = title;
      f.src = url;
      return f;
    };
    const week = frame('chi27-week', 'split-week', '/chi27/week' + location.search, 'The week');
    const nothing = '/chi27/empty' + location.search;
    const pane = frame('chi27-pane', 'split-pane', open || nothing, 'The page opened from the week');
    // What the frames ask of this page: open a page in the right-hand frame,
    // empty it, or take the week to its Now bar.
    window.chi27Split = {
      open: function (url) {
        let u = null;
        try { u = new URL(url, location.origin); } catch (e) { return; }
        if (u.origin !== location.origin) return;
        pane.contentWindow.location.href = isWeek(u.pathname) ? nothing : u.pathname + u.search + u.hash;
      },
      close: function () { pane.contentWindow.location.href = nothing; },
      weekNow: function () { try { week.contentWindow.chi27WeekNow(); } catch (e) {} },
    };
    // The divider between the two can be dragged (or, with the focus on it,
    // moved with the arrow keys; a double click puts it back). Where it was
    // left is remembered on this device: chi27.split, the week's share of the
    // width. The week gets no more than half the window, and no less than a
    // small phone's width.
    const bar = document.createElement('div');
    bar.className = 'split-bar';
    bar.tabIndex = 0;
    bar.setAttribute('role', 'separator');
    bar.setAttribute('aria-orientation', 'vertical');
    bar.setAttribute('aria-label', 'Divider between the week and the page beside it: drag to resize');
    let share = 0.4;
    const place = function (v) {
      const w = window.innerWidth || 1;
      const lo = Math.min(0.5, 320 / w), hi = 0.5;
      share = Math.max(lo, Math.min(hi, v));
      document.body.style.setProperty('--split', (share * 100).toFixed(2) + '%');
      bar.setAttribute('aria-valuenow', Math.round(share * 100));
    };
    const keep = function () { store.set('chi27.split', Math.round(share * 1000) / 1000); };
    const dragging = function () { return document.body.classList.contains('split-drag'); };
    let raf = 0, pointerX = 0;
    bar.addEventListener('pointerdown', function (e) {
      if (e.button) return;
      e.preventDefault();
      try { bar.setPointerCapture(e.pointerId); } catch (err) {}
      document.body.classList.add('split-drag');
    });
    bar.addEventListener('pointermove', function (e) {
      if (!dragging()) return;
      pointerX = e.clientX;
      if (!raf) raf = requestAnimationFrame(function () { raf = 0; place(pointerX / (window.innerWidth || 1)); });
    });
    const drop = function () {
      if (!dragging()) return;
      document.body.classList.remove('split-drag');
      keep();
    };
    bar.addEventListener('pointerup', drop);
    bar.addEventListener('pointercancel', drop);
    bar.addEventListener('dblclick', function () { place(0.4); keep(); });
    bar.addEventListener('keydown', function (e) {
      if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight') return;
      e.preventDefault();
      place(share + (e.key === 'ArrowLeft' ? -0.02 : 0.02));
      keep();
    });
    window.addEventListener('resize', function () { place(share); });
    // The address follows the right-hand frame, so that a reload, or the link
    // passed on to someone, shows the same page there.
    pane.addEventListener('load', function () {
      let at = '';
      try {
        const l = pane.contentWindow.location;
        if (l.pathname.indexOf('/chi27/') === 0 && l.pathname !== '/chi27/empty') at = l.pathname + l.search + l.hash;
        document.title = at ? pane.contentDocument.title : 'CHI 2027 Program';
      } catch (e) {}
      history.replaceState(null, '', location.pathname + location.search + (at ? '#' + at : ''));
    });
    document.body.textContent = '';
    document.body.className = 'split';
    document.body.appendChild(week);
    document.body.appendChild(bar);
    document.body.appendChild(pane);
    const saved = store.get('chi27.split', null);
    place(typeof saved === 'number' && saved > 0 && saved < 1 ? saved : 0.4);
    document.documentElement.classList.remove('split-boot');
  }
  // Go to a page: from the week's frame, that is the frame beside it.
  const go = function (url) { if (inWeek) split.open(url); else location.href = url; };

  const scores = DEMO ? DEMO.scores : (store.get('chi27.scores', null) || {});
  const hasScores = Object.keys(scores).length > 0;
  const scoreOf = function (id) { return scores[id] || 0; };
  // A stripe stands for a whole session: it takes its best item's score.
  const heatScore = function (c) {
    if (c.dataset.id) return scoreOf(c.dataset.id);
    return (c.dataset.ids || '').split(',').reduce(function (m, id) { return Math.max(m, scoreOf(id)); }, 0);
  };
  // Score (0-100) to colour: by default under 1 grey (in practice: no match),
  // 1-4 yellow, 4-7 orange, 7-10 red (chi27Tier, at the top; Settings can move
  // the cut-offs).
  const tierOf = window.chi27Tier;
  document.body.classList.toggle('no-scores', !hasScores);
  if (hasScores) {
    const heat = { hot: 'h', warm: 'w', mild: 'm' };
    document.querySelectorAll('.heat i').forEach(function (c) {
      const t = heat[tierOf(heatScore(c))];
      if (t) c.classList.add(t);
    });
    document.querySelectorAll('.slot[data-id]').forEach(function (c) {
      const t = tierOf(scoreOf(c.dataset.id));
      if (t !== 'low') c.classList.add('slot-' + t);
    });
    // the paper's own page: its score in the same bar
    const detail = document.querySelector('.detail[data-id]');
    if (detail) {
      const v = scoreOf(detail.dataset.id);
      detail.classList.add('tier-' + tierOf(v));
      detail.querySelector('.score-num').textContent = (v / 10).toFixed(1);
    }
    document.querySelectorAll('.paper').forEach(function (p) {
      const v = scoreOf(p.dataset.ids);
      p.classList.add('tier-' + tierOf(v));
      const num = p.querySelector('.score-num');
      if (num) num.textContent = (v / 10).toFixed(1);
    });
  }

  // --- Stars: starred things are purple everywhere (see the CSS) --------------
  // A starred award winner's dash in the Day view carries two symbols; a dash
  // under 32px wide has room for one, and keeps the award.
  function fitStars() {
    document.querySelectorAll('.slot-aw.slot-star').forEach(function (c) {
      c.classList.toggle('slot-tight', c.offsetWidth < 32);
    });
  }
  window.addEventListener('resize', fitStars);
  function paintStars() {
    const has = function (id) { return !!id && starred.has(id); };
    // Conference page timetable: a cell per paper, a stripe per session
    document.querySelectorAll('.heat i').forEach(function (c) {
      const own = (c.dataset.id || c.dataset.ids || '').split(',').some(has);
      c.classList.toggle('st', own || (c.classList.contains('s') && has(c.parentNode.dataset.sid)));
    });
    // Day view: a starred paper's dash turns purple and carries a star
    document.querySelectorAll('.slot[data-id]').forEach(function (c) {
      const on = has(c.dataset.id), mark = c.querySelector('.slot-st');
      c.classList.toggle('slot-star', on);
      if (on && !mark) c.appendChild(document.createElement('i')).className = 'slot-st';
      else if (!on && mark) mark.remove();
    });
    fitStars();
    // paper cards, and the paper's own page
    document.querySelectorAll('.paper[data-ids], .detail[data-id]').forEach(function (p) {
      const on = has(p.dataset.ids || p.dataset.id), btn = p.querySelector('.paper-star');
      p.classList.toggle('starred', on);
      if (btn) btn.setAttribute('aria-pressed', on);
    });
  }
  paintStars();

  // --- Page filter: narrows what is on this page as you type ----------------
  const filterBox = document.getElementById('page-filter');
  let query = [];   // lower-cased words, all of which must appear
  const fold = function (t) { return (t || '').toLowerCase(); };
  const textOf = function (row) {
    if (row._text === undefined) {
      const extra = Array.from(row.querySelectorAll('[title], [data-t]')).map(function (el) {
        return el.getAttribute('data-t') || el.getAttribute('title');
      });
      row._text = fold(row.textContent + ' ' + extra.join(' '));
    }
    return row._text;
  };
  const matches = function (text) { return query.every(function (w) { return text.indexOf(w) >= 0; }); };
  // With four buttons beside it the box is narrow: where "Page filter" would be
  // cut short (phones under about 390px wide), the hint is just "Filter".
  if (filterBox) {
    const hint = function () { filterBox.placeholder = filterBox.clientWidth < 90 ? 'Filter' : 'Page filter'; };
    hint();
    window.addEventListener('resize', hint);
  }
  if (filterBox) filterBox.addEventListener('input', function () {
    query = fold(filterBox.value).split(' ').filter(Boolean);
    apply();
  });

  function apply() {
    let shown = 0;
    rows.forEach(function (row) {
      const hide = query.length > 0 && !matches(textOf(row));
      row.classList.toggle('hidden', hide);
      if (!hide) shown++;
    });
    groups.forEach(function (g) {
      g.classList.toggle('hidden', !g.querySelector('.frow:not(.hidden)'));
    });
    if (empty) {
      empty.textContent = query.length
        ? 'Nothing on this page matches “' + filterBox.value.trim() + '”. Use the search button at the top to search the whole program.'
        : '';
      empty.classList.toggle('show', query.length > 0 && rows.length > 0 && shown === 0);
    }
  }
  apply();

  // --- Now: jump to whatever is happening right now ------------------------
  // The day to jump to: today if it is a conference day, otherwise the next
  // conference day (or the last one once the conference is over).
  const nowDay = function () {
    return DAY_DATES.indexOf(today) >= 0 ? today
      : (DAY_DATES.find(function (d) { return d > today; }) || DAY_DATES[DAY_DATES.length - 1]);
  };

  // Scroll this page to "now": the Now line (Day and Session views) or the Now
  // bar on the week's timetable; with neither (the day is over, or has not
  // begun), the first thing that has not finished yet.
  function scrollToNow(smooth) {
    const how = smooth ? 'smooth' : 'auto';
    const line = document.querySelector('.now-line'), bar = document.querySelector('.heat-now');
    if (line) { line.scrollIntoView({ behavior: how, block: 'start' }); return; }
    if (bar) { bar.scrollIntoView({ behavior: how, block: 'center' }); return; }
    const visible = rows.filter(function (r) { return !r.classList.contains('hidden'); });
    const target = visible.find(function (r) { return r.dataset.end >= NOW; }) || visible[visible.length - 1];
    if (target) target.scrollIntoView({ behavior: how, block: 'start' });
  }

  // What the Now button does:
  //  - week view: scrolls to the Now bar on today's timetable
  //  - day view: scrolls to the Now line; from another day, opens today at it
  //  - session view: scrolls to the talk that is on; the button is hidden unless
  //    this session is on now (showClock keeps that up to date)
  //  - anywhere else: opens today's page at the Now line
  // (the week in the left-hand frame of a wide screen has no bar of its own:
  // Now pressed in the frame beside it takes the week to its Now bar as well)
  if (inWeek) window.chi27WeekNow = function () { scrollToNow(true); };
  if (nowBtn) nowBtn.addEventListener('click', function () {
    const day = nowDay();
    if (split && !inWeek) split.weekNow();
    if (VIEW === 'conference' || VIEW === 'session' || (VIEW === 'day' && DAY === day)) { scrollToNow(true); return; }
    location.href = '/chi27/day/' + day + location.search + '#now';
  });
  // (not when the page is being returned to with Back: it should stay where it was left)
  const cameBack = ((performance.getEntriesByType && performance.getEntriesByType('navigation')[0]) || {}).type === 'back_forward';

  // --- Paper page: Calendar opens a choice of calendars ------------------------
  // (the Add to Calendar Button library, if it has loaded; otherwise the link
  // downloads our own .ics file as before)
  // The calendar picked from that choice is remembered on this device
  // (chi27.cal; Settings can forget it). From then on the button is a plain
  // link straight to that calendar, one tap, with no library in between: its
  // own "single calendar" mode shows another screen first on an iPhone. For
  // Apple and plain iCal the link is our own .ics file, which an iPhone opens
  // as "Add to Calendar". The library's rows are named cal-btn-google, ...
  const CAL = { apple: 'Apple', google: 'Google', ms365: 'Microsoft365', outlookcom: 'Outlook.com', yahoo: 'Yahoo', ical: 'iCal' };
  const calBtn = document.getElementById('cal-btn');
  if (calBtn) {
    const ownFile = calBtn.getAttribute('href');
    let links = {};
    try { links = JSON.parse(calBtn.dataset.links); } catch (err) {}
    const remembered = function () {
      const k = store.get('chi27.cal', '');
      return CAL[k] ? k : '';
    };
    const point = function () {           // aim the button at the remembered calendar, if there is one
      const k = remembered(), direct = links[k];
      calBtn.setAttribute('href', direct || ownFile);
      if (direct) { calBtn.target = '_blank'; calBtn.rel = 'noopener'; }
      else { calBtn.removeAttribute('target'); calBtn.removeAttribute('rel'); }
    };
    point();
    calBtn.addEventListener('click', function (e) {
      if (remembered()) return;           // a plain link now: let it go
      if (typeof window.atcb_action !== 'function') return;     // (library not loaded: our file)
      let event = null;
      try { event = JSON.parse(calBtn.dataset.event); } catch (err) { return; }
      e.preventDefault();
      event.options = Object.keys(CAL).map(function (k) { return CAL[k]; });
      event.listStyle = 'modal';
      event.lightMode = 'light';
      try { window.atcb_action(event, calBtn); }
      catch (err) { location.href = ownFile; }       // (anything wrong with it: fall back to the file)
    });
    document.addEventListener('click', function (e) {
      const row = (e.composedPath ? e.composedPath() : []).find(function (el) {
        return el.id && el.id.indexOf('cal-btn-') === 0 && el.getAttribute && el.getAttribute('role') === 'menuitem';
      });
      if (!row || !CAL[row.id.slice(8)]) return;
      store.set('chi27.cal', row.id.slice(8));
      point();
    }, true);
  }

  // --- Paper cards and the paper page: the star in the left bar ---------------
  // (the card is a link; this keeps the tap from opening the paper)
  const starCard = function (e) {
    // (anywhere on the left bar counts: the star alone is too small a target for a thumb)
    const bar = e.target.closest ? e.target.closest('.paper-score') : null;
    const btn = bar && bar.querySelector('.paper-star');
    if (!btn || (e.type === 'keydown' && e.key !== 'Enter' && e.key !== ' ')) return;
    e.preventDefault();
    const card = btn.closest('.paper, .detail');
    const id = card.dataset.ids || card.dataset.id;
    if (starred.has(id)) starred.delete(id); else starred.add(id);
    store.set('chi27.starred', Array.from(starred));
    paintStars();
  };
  document.addEventListener('click', starCard);
  document.addEventListener('keydown', starCard);

  // --- Arrived with the back button (or Done in Settings): back to where the
  // page was last left, filter box included. The request is only good for the
  // page it names and for a few seconds.
  (function () {
    let want = null, pos = null;
    try {
      want = JSON.parse(sessionStorage.getItem('chi27.restore'));
      sessionStorage.removeItem('chi27.restore');
      pos = JSON.parse(sessionStorage.getItem('chi27.pos:' + location.pathname + location.search));
    } catch (e) {}
    if (!want || want.to !== location.pathname + location.search || Date.now() - want.t > 15000) return;
    let go = null;
    if (pos && pos.to === want.from) {
      // This page was last left for the very page now come back from: the exact spot.
      if (pos.q && filterBox) {
        filterBox.value = pos.q;
        query = fold(pos.q).split(' ').filter(Boolean);
        apply();
      }
      go = function () { window.scrollTo(0, pos.y); };
    } else {
      // Come up from a page reached some other way: show where that page sits in this one.
      const row = rows.find(function (r) {
        try { return r.href && new URL(r.href).pathname === want.from; } catch (e) { return false; }
      });
      if (row) go = function () { row.scrollIntoView({ block: 'center' }); };
    }
    if (!go) return;
    go();
    // (again once everything has loaded, in case the page grew; not if the visitor has scrolled since)
    const put = Math.round(window.scrollY);
    window.addEventListener('load', function () { if (Math.abs(window.scrollY - put) < 3) go(); }, { once: true });
  })();

  // --- Returned to with the browser's own Back: it shows the page as it was left
  // Stars may have changed on the page just left; keywords or the clock may
  // have been changed in Settings, which needs the page built again (a reload
  // keeps the scroll position).
  const settingsState = function () {
    try { return ['chi27.scores', 'chi27.now', 'chi27.nowAt', 'chi27.tiers'].map(function (k) { return localStorage.getItem(k); }).join('|'); }
    catch (e) { return ''; }
  };
  const loadedWith = settingsState();
  const refreshStars = function () {
    starred.clear();
    (store.get('chi27.starred', []) || []).forEach(function (x) { starred.add(String(x)); });
    const top = document.getElementById('star-item');
    if (top) top.setAttribute('aria-pressed', starred.has(top.dataset.id));
    paintStars();
  };
  window.addEventListener('pageshow', function (e) {
    if (!e.persisted) return;
    if (settingsState() !== loadedWith) { location.reload(); return; }
    refreshStars();
  });
  // The same when the other frame of a wide screen changes them: a star shows
  // at once, and the week is built again once keywords, colours or the clock
  // have changed in Settings (after a pause: the colour handles write as they move).
  let rebuild = 0;
  window.addEventListener('storage', function (e) {
    if (DEMO) return;
    if (e.key === 'chi27.starred') { refreshStars(); return; }
    if (!inWeek || settingsState() === loadedWith) return;
    clearTimeout(rebuild);
    rebuild = setTimeout(function () { location.reload(); }, 400);
  });

  // --- Session view: the fixed title row tells the page how tall it is --------
  const sessHead = document.getElementById('sess-head');
  if (sessHead) {
    const fit = function () { document.documentElement.style.setProperty('--sess-head', sessHead.offsetHeight + 'px'); };
    fit();
    if (window.ResizeObserver) new ResizeObserver(fit).observe(sessHead); else window.addEventListener('resize', fit);
  }

  // --- Content and Session views: star / unstar this paper or session --------
  const starItem = document.getElementById('star-item');
  if (starItem) {
    const id = starItem.dataset.id;
    // The star at the top of a session, an author or an affiliation covers
    // every paper listed there: starring or unstarring it does the same to
    // each of them. (On a paper's own page there is no list, just the paper.)
    const members = Array.from(document.querySelectorAll('#row-list .paper[data-ids]'))
      .map(function (p) { return p.dataset.ids; });
    starItem.setAttribute('aria-pressed', starred.has(id));
    starItem.addEventListener('click', function () {
      const on = !starred.has(id);
      [id].concat(members).forEach(function (x) { if (on) starred.add(x); else starred.delete(x); });
      store.set('chi27.starred', Array.from(starred));
      starItem.setAttribute('aria-pressed', on);
      paintStars();
    });
  }

  // --- Content view: affiliations are hidden until asked for ----------------
  const affToggle = document.getElementById('aff-toggle');
  if (affToggle) {
    affToggle.addEventListener('click', function () {
      const on = document.getElementById('authors').classList.toggle('show-aff');
      affToggle.setAttribute('aria-expanded', on);
    });
  }

  // --- Everything that shows the current time; redrawn as the clock moves ----
  function showClock() {
    const note = document.querySelector('.sim-note');
    if (note) {
      const wd = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'][new Date(today + 'T12:00').getDay()];
      const h = +NOW.slice(11, 13);
      note.textContent = 'Simulated time: ' + wd + ' ' + (h % 12 || 12) + NOW.slice(13) + (h < 12 ? ' AM' : ' PM');
    }
    rows.forEach(function (row) { row.classList.toggle('today', row.dataset.date === today); });
    document.querySelectorAll('.now-line, .heat-now').forEach(function (el) { el.remove(); });

    const nowLine = function (before) {
      const line = document.createElement('div');
      line.className = 'now-line';
      line.textContent = 'Now';
      before.parentNode.insertBefore(line, before);
    };
    // Session view: a "Now" line above the talk that is on (or next up) while
    // the session runs. The Now button is only there while it does.
    const list = document.getElementById('row-list');
    if (VIEW === 'session') {
      const on = !!list && list.dataset.start <= NOW && NOW < list.dataset.end;
      const current = on && rows.find(function (r) { return r.dataset.end && r.dataset.end > NOW; });
      if (current) nowLine(current);
      // (no button either for a running session whose items have no times of
      // their own, such as posters: there is no current one to go to)
      if (nowBtn) nowBtn.hidden = !current;
    }
    // Day view, on today's page: the line sits above the first time slot that
    // still has a session running or to come; everything over is above it.
    if (VIEW === 'day' && DAY === today) {
      const slot = groups.find(function (g) {
        return Array.from(g.querySelectorAll('.sess')).some(function (r) { return r.dataset.end > NOW; });
      });
      if (slot) nowLine(slot);
    }

    // Conference page: a light red bar across today's timetable at the current time.
    const day = document.querySelector('.day-row[data-date="' + today + '"]');
    const blocks = day ? Array.from(day.querySelectorAll('.heat-block')) : [];
    if (!blocks.length) return;
    const mins = function (t) { return +t.slice(0, 2) * 60 + +t.slice(-2); };   // "HHMM" or "HH:MM"
    const now = mins(NOW.slice(11));
    // The block that is on or comes next; once the day is over, the last one.
    const block = blocks.find(function (b) { return mins(b.dataset.e) > now; }) || blocks[blocks.length - 1];
    const start = mins(block.dataset.t), end = mins(block.dataset.e);
    const bar = document.createElement('span');
    bar.className = 'heat-now';
    bar.appendChild(document.createElement('b')).textContent = 'Now';
    bar.style.top = now < start ? 'calc(var(--blockgap) / -2)'      // in the gap above the next block
      : now >= end ? 'calc(100% + var(--blockgap) / 2)'             // after the last block
      : ((now - start) / (end - start) * 100).toFixed(1) + '%';
    block.querySelector('.heat-cols').appendChild(bar);
  }
  showClock();
  // Arrived by the Now button from another page: straight to the line just drawn.
  if (VIEW === 'day' && location.hash === '#now' && !cameBack) scrollToNow(false);
  if (!fixedNow) {
    const tick = function () {
      const t = readNow();
      if (t === NOW) return;
      NOW = t;
      today = NOW.slice(0, 10);
      showClock();
    };
    setInterval(tick, 5000);
    document.addEventListener('visibilitychange', function () { if (!document.hidden) tick(); });
  }

  // --- Heatmap: hover a session, click to open it ---------------------------
  // With a mouse the target is the whole session (its column, stripe or patch
  // of squares), never a single paper. On a phone or tablet even that is too
  // small to aim at, so a tap opens the day scrolled to that time instead.
  const canAim = window.matchMedia('(hover: hover) and (pointer: fine)').matches;
  if (canAim && document.querySelector('.heat')) {
    const tip = document.createElement('div');
    tip.className = 'heat-tip';
    document.body.appendChild(tip);
    let over = null;
    const hide = function () { over = null; tip.style.display = 'none'; };
    document.addEventListener('mouseover', function (e) {
      const col = e.target.closest ? e.target.closest('.heat-col') : null;
      if (col === over) return;          // still inside the same session
      if (!col) { hide(); return; }
      over = col;
      const ids = [];
      col.querySelectorAll('i').forEach(function (c) {
        (c.dataset.id || c.dataset.ids || '').split(',').forEach(function (id) { if (id) ids.push(id); });
      });
      const hits = ids.filter(function (id) { return scoreOf(id) > 0; }).length;
      const kind = col.dataset.k, n = ids.length, parts = [];
      const noun = { Paper: 'paper', Journals: 'paper', Posters: 'poster', Demos: 'demo' }[kind];
      if (!noun || kind === 'Journals') parts.push(kind);
      if (noun || n > 1) parts.push(n + ' ' + (noun || 'item') + (n === 1 ? '' : 's'));
      if (hasScores && hits) parts.push(hits + (hits === 1 ? ' match' : ' matches'));
      const stars = ids.filter(function (id) { return starred.has(id); }).length;
      if (stars || starred.has(col.dataset.sid)) parts.push(stars > 1 ? stars + ' starred' : 'starred');
      tip.textContent = '';
      const b = document.createElement('b');
      b.textContent = parts.join(' · ');
      tip.appendChild(b);
      tip.appendChild(document.createTextNode(col.dataset.t));
      tip.style.display = 'block';
      const r = col.getBoundingClientRect(), w = tip.offsetWidth, h = tip.offsetHeight;
      const x = Math.max(8, Math.min(r.left + r.width / 2 - w / 2, window.innerWidth - w - 8));
      const y = r.top - h - 8 >= 8 ? r.top - h - 8 : r.bottom + 8;
      tip.style.left = x + 'px';
      tip.style.top = y + 'px';
    });
    document.documentElement.addEventListener('mouseleave', hide);
    window.addEventListener('scroll', hide, { passive: true });
  }

  document.addEventListener('click', function (e) {
    const block = e.target.closest ? e.target.closest('.heat-block[data-t]') : null;
    const day = block && block.closest('.day-row');
    if (!day) return;
    e.preventDefault();
    const col = canAim ? e.target.closest('.heat-col[data-sid]') : null;
    if (col) {
      go('/chi27/session/' + col.dataset.sid + location.search);
    } else {
      go('/chi27/day/' + day.dataset.date + location.search + '#t-' + block.dataset.t);
    }
  });
  // In the week's frame every link opens in the frame beside it: a day, and
  // Search, Starred, Map and Settings from the bars. (Last of the click
  // handlers, so that a click already dealt with is left alone.)
  if (inWeek) document.addEventListener('click', function (e) {
    const a = e.target.closest ? e.target.closest('a[href]') : null;
    if (!a || e.defaultPrevented || a.target === '_blank') return;
    let u = null;
    try { u = new URL(a.href); } catch (err) { return; }
    if (u.origin !== location.origin) return;
    e.preventDefault();
    split.open(u.pathname + u.search + u.hash);
  });
  if (VIEW === 'day' && location.hash.indexOf('#t-') === 0 && !cameBack) {
    const t = location.hash.slice(3);
    const first = rows.find(function (r) { return r.dataset.t === t && !r.classList.contains('hidden'); }) ||
                  rows.find(function (r) { return r.dataset.t >= t && !r.classList.contains('hidden'); });
    if (first) first.scrollIntoView({ block: 'start' });
  }
})();
"""

# Runs in the head of the week page. On a wide screen the page is about to be
# replaced by two frames (buildSplit in the main script): keep it out of sight
# until then, so that it does not show for a moment at full width first.
_JS_SPLIT_EARLY = """
(function () {
  try {
    if (window.top === window && window.matchMedia('(min-width: 1000px)').matches &&
        !/[?&]demo=/.test(location.search) && localStorage.getItem('chi27.profile')) {
      document.documentElement.classList.add('split-boot');
    }
  } catch (e) {}
})();
"""

# Runs at the top of the Settings page's body: is this the walk-through? Yes on
# a first visit (no profile yet), when asked for (?intro=1), and until it is
# finished or skipped (a flag for this tab, so a reload does not drop out of it).
_JS_OB_EARLY = """
(function () {
  try {
    const on = !localStorage.getItem('chi27.profile') || /[?&]intro=1/.test(location.search) ||
      sessionStorage.getItem('chi27.ob') === '1';
    if (!on) return;
    sessionStorage.setItem('chi27.ob', '1');
    document.body.classList.add('ob');
    const h = location.hash.slice(1);
    document.body.dataset.step = ['you', 'topics', 'keywords'].indexOf(h) >= 0 ? h : 'intro';
  } catch (e) {}
})();
"""

_JS_SETTINGS = r"""
(function () {
  const store = {
    get(k, fallback) {
      try { const v = localStorage.getItem(k); return v === null ? fallback : JSON.parse(v); }
      catch (e) { return fallback; }
    },
    set(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); } catch (e) {} },
  };
  const $ = function (id) { return document.getElementById(id); };
  const params = new URLSearchParams(location.search);

  // profile = { author: {key, name, sub} | null, keywords: [{k, auto}] }
  // (a keyword picked from the topic list also has topic: its id, and terms:
  // everything it looks for)
  const firstRun = !store.get('chi27.profile', null);
  const profile = store.get('chi27.profile', null) || { author: null, keywords: [] };
  const next = params.get('next') || '';
  if (next.indexOf('/chi27') === 0 && next.indexOf('/chi27/settings') !== 0) {
    $('done').href = next;
    const back = document.querySelector('.top-back');
    if (back && next.split('?')[0] !== '/chi27') {   // the back arrow returns there too
      back.href = next;
      const label = back.querySelector('span');
      if (label) label.textContent = 'Back';
    }
  }
  // ("Show the introduction again" ends where Done would have gone)
  if ($('replay') && next.indexOf('/chi27') === 0 && next.indexOf('/chi27/settings') !== 0) {
    $('replay').href = '/chi27/settings?intro=1&next=' + encodeURIComponent(next);
  }
  // --- Simulated time --------------------------------------------------------
  // The programme is last year's, so the app pretends the conference is on.
  // chi27.now holds the chosen start, "YYYY-MM-DDTHH:MM" (absent = the default),
  // and chi27.nowAt the real moment the clock was started; chi27Now() works out
  // the time from those. A ?now= in the address (a fixed test override) wins,
  // so it is shown here as the current value and dropped once the user chooses.
  (function () {
    const card = $('sim-card'), def = card.dataset.default, time = $('sim-time');
    const days = Array.from(card.querySelectorAll('.sim-day'));
    const valid = function (v) {
      return typeof v === 'string' && /^\d{4}-\d\d-\d\dT\d\d:\d\d$/.test(v) &&
        days.some(function (b) { return b.dataset.date === v.slice(0, 10); });
    };
    let over = params.get('now') || new URLSearchParams(next.split('?')[1] || '').get('now');
    const read = function () { return valid(over) ? over : chi27Now(def); };
    let now = read();
    function show() {
      days.forEach(function (b) { b.setAttribute('aria-pressed', b.dataset.date === now.slice(0, 10)); });
      if (document.activeElement !== time) time.value = now.slice(11);   // not while it is being edited
      $('sim-reset').hidden = now === def;
    }
    function save(v) {
      if (!valid(v)) { show(); return; }
      try {
        if (v === def) localStorage.removeItem('chi27.now'); else store.set('chi27.now', v);
        store.set('chi27.nowAt', Date.now());   // the clock starts from here
      } catch (e) {}
      over = null;
      document.querySelectorAll('a[href]').forEach(function (a) {
        const u = new URL(a.href);
        if (u.origin !== location.origin || !u.searchParams.has('now')) return;
        u.searchParams.delete('now');
        a.href = u.pathname + u.search + u.hash;
      });
      now = v;
      show();
    }
    days.forEach(function (b) {
      b.addEventListener('click', function () { save(b.dataset.date + now.slice(10)); });
    });
    time.addEventListener('change', function () { save(now.slice(0, 11) + time.value.slice(0, 5)); });
    time.addEventListener('blur', show);
    $('sim-reset').addEventListener('click', function () { save(def); });
    show();
    setInterval(function () {
      const t = read();
      if (t !== now) { now = t; show(); }
    }, 5000);
  })();

  // --- Advanced: where each colour starts on the relevance scale ----------------
  // The colour bar under Advanced options has a handle on each boundary
  // (yellow, orange, red from), kept in order. Dragging one redraws that bar
  // and the scale at the top of this page, numbers included, as it moves; every
  // other page reads the stored cut-offs (chi27.tiers) when it loads.
  (function () {
    const DEF = [10, 40, 70], keys = ['mild', 'warm', 'hot'];
    const inputs = keys.map(function (k) { return $('tier-' + k); });
    const scales = Array.from(document.querySelectorAll('.scale'));
    const label = function (v) { return String(v / 10); };          // 40 -> "4"
    let tiers = window.chi27Tiers().slice();
    function show() {
      inputs.forEach(function (inp, i) { inp.value = tiers[i] / 10; });
      $('tier-reset').hidden = tiers.join() === DEF.join();
      const edges = [0].concat(tiers, [100]);
      scales.forEach(function (scale) {
        Array.from(scale.querySelectorAll('.scale-bar')).forEach(function (b, i) {
          const w = edges[i + 1] - edges[i];
          b.style.flex = w + ' 1 0';
          b.style.display = w > 0 ? '' : 'none';
        });
        const ticks = scale.querySelectorAll('.scale-ticks span');
        tiers.forEach(function (v, i) {
          const t = ticks[i + 1];
          t.textContent = label(v);
          t.style.left = v + '%';
          // two cut-offs on the same spot, or one right on an end: one number is enough
          t.style.visibility = (v === edges[i] || v === 0 || v === 100) ? 'hidden' : '';
        });
        // the fixed 0 and 10 step aside when a cut-off's own number comes too close to them
        const shown = tiers.filter(function (v, i) { return ticks[i + 1].style.visibility !== 'hidden'; });
        ticks[0].style.visibility = shown.some(function (v) { return v < 8; }) ? 'hidden' : '';
        ticks[4].style.visibility = shown.some(function (v) { return v > 92; }) ? 'hidden' : '';
      });
    }
    function save() {
      try {
        if (tiers.join() === DEF.join()) localStorage.removeItem('chi27.tiers'); else store.set('chi27.tiers', tiers);
      } catch (e) {}
    }
    inputs.forEach(function (inp, i) {
      inp.addEventListener('input', function () {
        tiers[i] = Math.round(parseFloat(inp.value) * 10);
        // keep yellow <= orange <= red: a handle pushes its neighbours along
        for (let j = i + 1; j < 3; j++) tiers[j] = Math.max(tiers[j], tiers[j - 1]);
        for (let j = i - 1; j >= 0; j--) tiers[j] = Math.min(tiers[j], tiers[j + 1]);
        // (the handle last moved goes on top, so it can be picked up again where two meet)
        inputs.forEach(function (other) { other.style.zIndex = other === inp ? 2 : 1; });
        save();
        show();
      });
    });
    $('tier-reset').addEventListener('click', function () { tiers = DEF.slice(); save(); show(); });
    show();
  })();

  // --- Reset the app: forget everything it keeps on this device, after asking ---
  // (asked in the page itself, not in a browser dialog). Everything the app
  // stores starts with "chi27."; nothing else on this address is touched. Then
  // back to the start, which for a device with nothing stored is the introduction.
  (function () {
    const ask = $('reset-ask'), box = $('reset-confirm');
    if (!ask) return;
    ask.addEventListener('click', function () { ask.hidden = true; box.hidden = false; });
    $('reset-no').addEventListener('click', function () { box.hidden = true; ask.hidden = false; });
    $('reset-yes').addEventListener('click', function () {
      [localStorage, sessionStorage].forEach(function (area) {
        try {
          Object.keys(area).filter(function (k) { return k.indexOf('chi27.') === 0; })
            .forEach(function (k) { area.removeItem(k); });
        } catch (e) {}
      });
      // (in the right-hand frame of a wide screen: the whole window starts over, not just the frame)
      let whole = window;
      try { if (window.top.location.origin === location.origin) whole = window.top; } catch (e) {}
      whole.location.href = '/chi27';
    });
  })();

  // --- Calendar: which one the Calendar button on a paper adds to ---------------
  // A folded card: its heading shows the current choice; open, it lists them all.
  (function () {
    const names = { apple: 'Apple Calendar', google: 'Google Calendar', ms365: 'Microsoft 365',
                    outlookcom: 'Outlook.com', yahoo: 'Yahoo Calendar', ical: 'Calendar file' };
    const opts = Array.from(document.querySelectorAll('.cal-opt'));
    const show = function () {
      const k = store.get('chi27.cal', ''), cur = names[k] ? k : '';
      $('cal-current').textContent = cur ? names[cur] : 'Ask each time';
      opts.forEach(function (b) { b.setAttribute('aria-pressed', b.dataset.cal === cur); });
    };
    opts.forEach(function (b) {
      b.addEventListener('click', function () {
        try {
          if (b.dataset.cal) store.set('chi27.cal', b.dataset.cal); else localStorage.removeItem('chi27.cal');
        } catch (e) {}
        show();
        $('cal-card').open = false;      // fold again; the heading now shows the choice
      });
    });
    show();
  })();

  // --- Starred: export as a CSV file -------------------------------------------
  // Built here in the browser from the same file Global Search uses; the list
  // of starred things never leaves the device.
  (function () {
    const btn = $('exp-csv'), note = $('exp-status');
    const ids = (store.get('chi27.starred', []) || []).map(String);
    const n = ids.filter(function (id) { return /^\d+$/.test(id); }).length;
    note.textContent = n ? n + (n === 1 ? ' paper starred.' : ' papers starred.')
      : ids.length ? 'No papers starred yet.' : 'Nothing starred yet.';
    btn.disabled = !ids.length;
    const AWARDS = { 1: 'Best Paper', 2: 'Honorable Mention' };
    // Quote what needs quoting; a leading = + - @ is defused so a spreadsheet does not run it as a formula.
    const cell = function (v) {
      v = v === null || v === undefined ? '' : String(v);
      if (/^[=+\-@]/.test(v)) v = "'" + v;
      return /[",\r\n]/.test(v) ? '"' + v.replace(/"/g, '""') + '"' : v;
    };
    btn.addEventListener('click', function () {
      btn.disabled = true;
      note.textContent = 'Preparing the file…';
      fetch('/chi27/search.json?v=__SEARCH_V__').then(function (r) {
        if (!r.ok) throw new Error('search');
        return r.json();
      }).then(function (d) {
        const want = new Set(ids), scores = store.get('chi27.scores', null) || {};
        const mine = {}, filled = new Set();
        d.papers.forEach(function (p) {
          filled.add(p[3]);
          if (want.has(String(p[0]))) (mine[p[3]] = mine[p[3]] || []).push(p);
        });
        const rows = [['Title', 'Authors', 'Day', 'Date', 'Start', 'End', 'Session', 'Room', 'Type', 'Award',
                       'Score', 'DOI', 'PDF', 'Page']];
        // Sessions come in time order: [sid, name, "Wed 11:15", room, type]
        d.sessions.forEach(function (x) {
          const day = x[2].slice(0, 3), date = (d.days || {})[day] || '', start = x[2].slice(4);
          if (want.has(x[0]) && !filled.has(x[0])) {    // a starred session that lists nothing
            rows.push([x[1], '', day, date, start, '', x[1], x[3], x[4], '', '', '', '',
                       location.origin + '/chi27/session/' + x[0]]);
          }
          (mine[x[0]] || []).sort(function (a, b) {
            return (a[5] || '').localeCompare(b[5] || '') || a[1].localeCompare(b[1]);
          }).forEach(function (p) {
            const s = scores[p[0]];
            rows.push([p[1], p[2], day, date, p[5] || start, p[6] || '', x[1], x[3], x[4], AWARDS[p[4]] || '',
                       s ? (s / 10).toFixed(1) : '', p[7] || '', p[7] ? 'https://dl.acm.org/doi/pdf/' + p[7] : '',
                       location.origin + '/chi27/content/' + p[0]]);
          });
        });
        const csv = rows.map(function (r) { return r.map(cell).join(','); }).join('\r\n') + '\r\n';
        // (the leading mark tells Excel the file is UTF-8)
        const url = URL.createObjectURL(new Blob(['﻿' + csv], { type: 'text/csv;charset=utf-8' }));
        const a = document.createElement('a');
        a.href = url;
        a.download = 'chi2027-starred.csv';
        document.body.appendChild(a);
        a.click();
        a.remove();
        setTimeout(function () { URL.revokeObjectURL(url); }, 10000);
        const k = rows.length - 1;
        note.textContent = 'Exported ' + k + (k === 1 ? ' row' : ' rows') + ' to chi2027-starred.csv.';
        btn.disabled = false;
      }).catch(function () {
        note.textContent = 'Could not prepare the file. Check your connection and try again.';
        note.classList.add('error');
        btn.disabled = false;
      });
    });
  })();

  // On the welcome screen the button says "Skip for now" until there is
  // something to continue with.
  function labelDone() {
    $('done').textContent = !firstRun ? 'Done' : profile.keywords.length ? 'Continue' : 'Skip for now';
    $('done').classList.toggle('skip', firstRun && !profile.keywords.length);
  }

  // Same normalisation as the server-side index (see _norm_text).
  // Fold plurals: devices→device, watches→watch, technologies→technology.
  // Must stay identical to _stem in the Python file.
  function stem(w) {
    if (w.length <= 3 || /(ss|is|us)$/.test(w)) return w;
    if (w.length > 4 && /ies$/.test(w)) return w.slice(0, -3) + 'y';
    if (/(ch|sh|x|z|ss)es$/.test(w)) return w.slice(0, -2);
    return w.slice(-1) === 's' ? w.slice(0, -1) : w;
  }
  function norm(text) {
    return (text || '').toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '')
      .replace(/[^a-z0-9]+/g, ' ').trim().split(' ').map(stem).join(' ');
  }
  // A keyword can be a topic, a person, an institution, a session, a kind of
  // content or an award. How a (normalised) keyword matches paper i:
  //   2 = in the title, or in the name of one of its authors or affiliations
  //   1 = the exact phrase in the abstract, or in its session's name, its type
  //       ("workshop", "poster") or its award ("best paper")
  //   0 = no
  // Within a title or one name the words may come in any order: "hand pose
  // tracking" matches "Tracking Hand Pose…", "scott hudson" matches "Scott E.
  // Hudson". Words are never combined across two names.
  function inField(field, term, words) {
    return field.indexOf(' ' + term + ' ') >= 0 ||
      (words.length > 1 && words.every(function (w) { return field.indexOf(' ' + w + ' ') >= 0; }));
  }
  function hit(ix, i, term) {
    const words = term.split(' ');
    const any = function (fields) { return fields.some(function (f) { return inField(f, term, words); }); };
    if (inField(ix.t[i], term, words) || any(ix.m[i])) return 2;
    return (ix.a[i].indexOf(' ' + term + ' ') >= 0 || any(ix.x[i])) ? 1 : 0;
  }
  // A topic from the CHI keyword list is one keyword that stands for a list of
  // terms. Topics are about what a paper is on, so their terms are not looked
  // for among authors and affiliations ("care" must not match a "Health Care
  // Institute"): 2 = in the title, 1 = in the session's name, or the exact
  // phrase in the abstract. An everyday word (written "^word" in the list:
  // "play", "drawing") does not count in abstracts.
  function hitTopic(ix, i, term, narrow) {
    const words = term.split(' ');
    if (inField(ix.t[i], term, words)) return 2;
    if (ix.x[i].some(function (f) { return inField(f, term, words); })) return 1;
    return (!narrow && ix.a[i].indexOf(' ' + term + ' ') >= 0) ? 1 : 0;
  }
  // The papers a keyword could be in: those that have each of its words
  // somewhere (title, abstract, a name, the session...). A list of papers per
  // word is made once; a keyword is then only looked for in the papers that
  // have its rarest word, instead of in all of them.
  function papersWith(ix, term) {
    if (!ix.at) {
      ix.at = new Map();
      for (let i = 0; i < ix.ids.length; i++) {
        new Set((ix.t[i] + ix.a[i] + ix.m[i].join(' ') + ix.x[i].join(' ')).split(' ')).forEach(function (w) {
          if (!w) return;
          let list = ix.at.get(w);
          if (!list) { list = []; ix.at.set(w, list); }
          list.push(i);
        });
      }
    }
    const words = term.split(' ');
    let best = null;
    for (let j = 0; j < words.length; j++) {
      const list = ix.at.get(words[j]);
      if (!list) return [];
      if (!best || list.length < best.length) best = list;
    }
    return best || [];
  }
  function dfOf(ix, term) {
    let df = 0;
    papersWith(ix, term).forEach(function (i) { if (hit(ix, i, term)) df++; });
    return df;
  }

  // --- The paper index: fetched once per visit to this page, browser-cached ---
  let indexPromise = null;
  function loadIndex() {
    if (!indexPromise) {
      indexPromise = fetch('/chi27/index.json?v=__INDEX_V__').then(function (r) {
        if (!r.ok) throw new Error('index');
        return r.json();
      }).then(function (ix) {
        const fields = function (x) { return x ? x.split('|').map(function (f) { return ' ' + f + ' '; }) : []; };
        ix.t = ix.t.map(function (x) { return ' ' + x + ' '; });
        ix.a = ix.a.map(function (x) { return ' ' + x + ' '; });
        ix.m = ix.ids.map(function (_, i) { return fields((ix.m || [])[i]); });
        ix.x = ix.ids.map(function (_, i) { return fields((ix.x || [])[i]); });
        return ix;
      });
      indexPromise.catch(function () { indexPromise = null; });
    }
    return indexPromise;
  }

  // --- Matching on the text of the person's own papers -------------------------
  // The main thing a score comes from. A paper in the programme is close to
  // someone's work if its title and abstract share words, and pairs of words in
  // a row, with the titles and abstracts of the papers that person has written:
  // the rarer a word or pair is in the programme, the more it counts. Hundreds
  // of small signals instead of a dozen keywords, so nothing hangs on one word.
  // (Everything here runs on text already normalised by `norm`.)
  const GENERIC = new Set(('a an the of and or in on for to with from by at as is are be been this that we our their its it ' +
    'into via can how what which these those than more also such not but they have has were was while when who may both ' +
    'will would could should there here then them you your his her').split(' '));
  // the words of a text that can count
  const wordsOf = function (text) {
    return (text || '').split(' ').filter(function (t) { return t.length > 1 && !GENERIC.has(t) && !/^[0-9]+$/.test(t); });
  };
  // how often each word and pair occurs in one paper; its title counts three times
  const termsOf = function (title, abstract) {
    const count = new Map();
    [[wordsOf(title), 3], [wordsOf(abstract), 1]].forEach(function (part) {
      const words = part[0], weight = part[1];
      for (let j = 0; j < words.length; j++) {
        count.set(words[j], (count.get(words[j]) || 0) + weight);
        if (j + 1 < words.length) {
          const pair = words[j] + ' ' + words[j + 1];
          count.set(pair, (count.get(pair) || 0) + weight);
        }
      }
    });
    return count;
  };
  // Where the wanted words and pairs occur in the programme, and how often
  // (post: term -> [paper, count, paper, count, ...]), and how long each paper
  // is. One pass over the programme; its words are split once and kept.
  function lookUp(ix, wanted) {
    if (!ix.words) ix.words = ix.ids.map(function (_, i) { return [wordsOf(ix.t[i]), wordsOf(ix.a[i])]; });
    const n = ix.ids.length, post = new Map(), len = new Float64Array(n);
    for (let i = 0; i < n; i++) {
      const found = new Map();
      for (let part = 0; part < 2; part++) {
        const words = ix.words[i][part], weight = part ? 1 : 3;
        if (words.length) len[i] += weight * (2 * words.length - 1);
        for (let j = 0; j < words.length; j++) {
          const w = words[j];
          if (wanted.has(w)) found.set(w, (found.get(w) || 0) + weight);
          if (j + 1 < words.length) {
            const pair = w + ' ' + words[j + 1];
            if (wanted.has(pair)) found.set(pair, (found.get(pair) || 0) + weight);
          }
        }
      }
      found.forEach(function (c, term) {
        let list = post.get(term);
        if (!list) { list = []; post.set(term, list); }
        list.push(i, c);
      });
    }
    return { post: post, len: len };
  }
  // How much a term tells: nothing if it is in a single paper of the programme
  // (or none), or in more than a fifth of them.
  const rarity = function (list, n) {
    const df = list ? list.length / 2 : 0;
    return df < 2 || df > n * 0.2 ? 0 : Math.log(n / df);
  };
  // Someone's papers as one list of weighted terms, heaviest first: each paper
  // weighs the same however long it is, and the papers are added up. This is
  // what is kept on the device (chi27.papers), not the papers themselves.
  const PROFILE_TERMS = 1500;
  function paperProfile(ix, works) {
    const per = works.map(function (w) { return termsOf(norm(w.title), norm(w.abstract)); });
    const wanted = new Set();
    per.forEach(function (count) { count.forEach(function (_, term) { wanted.add(term); }); });
    const found = lookUp(ix, wanted), n = ix.ids.length, sum = new Map();
    per.forEach(function (count) {
      const v = [];
      let sq = 0;
      count.forEach(function (c, term) {
        const r = rarity(found.post.get(term), n);
        if (!r) return;
        const x = (1 + Math.log(c)) * r;
        v.push([term, x]);
        sq += x * x;
      });
      const size = Math.sqrt(sq) || 1;
      v.forEach(function (e) { sum.set(e[0], (sum.get(e[0]) || 0) + e[1] / size); });
    });
    return Array.from(sum).sort(function (a, b) { return b[1] - a[1]; }).slice(0, PROFILE_TERMS)
      .map(function (e) { return [e[0], Math.round(e[1] * 1000) / 1000]; })
      .filter(function (e) { return e[1] > 0; });
  }
  // How close each paper of the programme is to such a profile (BM25: a term
  // counts for more the rarer it is and the more often the paper uses it, with
  // long papers not favoured for being long).
  function profileCloseness(ix, vec) {
    const n = ix.ids.length, raw = new Float64Array(n);
    if (!vec || !vec.length) return raw;
    const weight = new Map(vec), found = lookUp(ix, weight);
    let avg = 0;
    for (let i = 0; i < n; i++) avg += found.len[i];
    avg = avg / n || 1;
    found.post.forEach(function (list, term) {
      const x = weight.get(term) * rarity(list, n);
      if (!x) return;
      for (let j = 0; j < list.length; j += 2) {
        const i = list[j], c = list[j + 1];
        raw[i] += x * c * 2.2 / (c + 1.2 * (0.25 + 0.75 * found.len[i] / avg));
      }
    });
    return raw;
  }
  // ... on the scale the colours use, 0-100 (shown as 0-10): the person's tenth
  // closest paper and anything closer is 100, the paper three tenths of the way
  // down their list (and everything after it) is 0, in a straight line between.
  // Measured on 38 CHI 2026 authors, this leaves about 1% of the programme red,
  // 2.5% orange and 12% yellow with the default cut-offs.
  function toScale(raw) {
    const n = raw.length, out = new Float64Array(n);
    const sorted = Array.from(raw).sort(function (a, b) { return b - a; });
    const top = sorted[Math.min(n - 1, 9)], floor = sorted[Math.min(n - 1, Math.floor(n * 0.3))];
    if (!(top > floor)) return out;
    for (let i = 0; i < n; i++) out[i] = 100 * Math.max(0, Math.min(1, (raw[i] - floor) / (top - floor)));
    return out;
  }

  // --- Scores: the papers first, keywords on top -------------------------------
  // `vec`: the profile made from the person's papers (may be missing: someone
  // with no papers, or who only typed keywords). It gives each paper its base
  // score, 0-100. Keywords then move single papers:
  //  - a keyword the person added (or a topic they picked) lifts every paper it
  //    is found in: by KEYWORD_POINTS for a mention in the abstract, session,
  //    type or award, twice that for the title, an author or an affiliation;
  //  - a keyword made from their papers changes nothing while there is a
  //    profile: it only names what the profile is about. Without one (a profile
  //    saved by an earlier version) it counts like an added keyword;
  //  - `muted`: keywords made from their papers that they removed ("that is not
  //    me"). Papers they are found in are lowered by the same amounts.
  // So with keywords alone a paper's colour still depends on how many of them
  // it matches, and where, rather than being all or nothing.
  const KEYWORD_POINTS = 20;
  function computeScores(ix, keywords, vec, muted) {
    const n = ix.ids.length, counts = [];
    const fromPapers = !!(vec && vec.length);
    const total = toScale(profileCloseness(ix, vec));
    const found = function (kw) {              // [paper, 2 (strong) or 1 (weak), paper, ...]
      const term = norm(kw.k), at = [];
      if (!kw.terms) {
        if (term) papersWith(ix, term).forEach(function (i) { const h = hit(ix, i, term); if (h) at.push(i, h); });
        return at;
      }
      // (a topic: a paper matches it as well as it matches the best of its terms)
      const best = new Map();
      kw.terms.forEach(function (t) {
        const one = norm(t), narrow = t.charAt(0) === '^';
        if (one) papersWith(ix, one).forEach(function (i) {
          const h = hitTopic(ix, i, one, narrow);
          if (h > (best.get(i) || 0)) best.set(i, h);
        });
      });
      best.forEach(function (h, i) { at.push(i, h); });
      return at;
    };
    keywords.forEach(function (kw) {
      const at = found(kw);
      counts.push(at.length / 2);
      if (kw.auto && fromPapers) return;
      for (let j = 0; j < at.length; j += 2) total[at[j]] += KEYWORD_POINTS * at[j + 1];
    });
    (muted || []).forEach(function (term) {
      const at = found({ k: term });
      for (let j = 0; j < at.length; j += 2) total[at[j]] -= KEYWORD_POINTS * at[j + 1];
    });
    const scores = {}, coloured = window.chi27Tiers()[0];
    let matched = 0;
    for (let i = 0; i < n; i++) {
      const v = Math.round(Math.max(0, Math.min(100, total[i])));
      if (v >= 5) scores[ix.ids[i]] = v;       // (under half a point: as good as nothing, not kept)
      if (v > 0 && v >= coloured) matched++;
    }
    return { scores: scores, counts: counts, matched: matched, total: n };
  }

  // The profile made from the person's papers lives beside the keywords, in its own key.
  const papers = {
    get: function () { const p = store.get('chi27.papers', null); return p && Array.isArray(p.v) && p.v.length ? p.v : null; },
    set: function (vec, n) { store.set('chi27.papers', { v: vec, n: n }); },
    clear: function () { try { localStorage.removeItem('chi27.papers'); } catch (e) {} },
  };

  // (Not while the introduction is being shown to someone new who has entered
  // nothing yet: a stored profile is how every page knows the introduction has
  // been seen, so storing an empty one the moment it opens meant that leaving
  // half-way - closing the tab, opening the link again elsewhere - skipped it
  // for good. It is stored when the introduction is finished or skipped.)
  let introDone = false;
  function save() {
    const blank = !profile.author && !profile.keywords.length;
    if (firstRun && blank && !introDone && document.body.classList.contains('ob')) return;
    store.set('chi27.profile', profile);
  }
  // What the keywords card says while it is empty, if there is something to
  // explain (the walk-through: a profile that gave no keywords).
  let kwNote = '';

  function refresh() {
    save();
    labelDone();
    obLabel();
    paintTopics();
    renderKeywords(null);
    const vec = papers.get();
    if (!profile.keywords.length && !vec) {
      store.set('chi27.scores', {});
      $('kw-count').textContent = kwNote || 'Add keywords to highlight matching papers.';
      return;
    }
    $('kw-count').textContent = 'Matching…';
    loadIndex().then(function (ix) {
      const res = computeScores(ix, profile.keywords, vec, profile.muted);
      store.set('chi27.scores', res.scores);
      renderKeywords(res.counts);
      $('kw-count').textContent = res.matched + ' of ' + res.total + ' papers are highlighted for you.';
    }).catch(function () {
      $('kw-count').textContent = 'Could not load the programme to match against. Check your connection and try again.';
    });
  }

  function renderKeywords(counts) {
    const list = $('kw-list');
    list.textContent = '';
    $('kw-clear').hidden = !profile.keywords.length;
    profile.keywords.forEach(function (kw, i) {
      const chip = document.createElement('span');
      chip.className = 'kw' + (counts && !counts[i] ? ' none' : '');
      chip.appendChild(document.createTextNode(kw.k));
      if (counts) {
        const n = document.createElement('span');
        n.className = 'kw-n';
        n.textContent = counts[i];
        chip.appendChild(n);
      }
      const x = document.createElement('button');
      x.type = 'button';
      x.textContent = '×';
      x.setAttribute('aria-label', 'Remove ' + kw.k);
      x.addEventListener('click', function () {
        profile.keywords.splice(i, 1);
        // (one made from their papers: papers about it are lowered from now on, see computeScores)
        if (kw.auto && papers.get()) profile.muted = (profile.muted || []).concat(norm(kw.k));
        refresh();
      });
      chip.appendChild(x);
      list.appendChild(chip);
    });
  }

  $('kw-clear').addEventListener('click', function () {
    profile.keywords = [];
    profile.muted = [];
    refresh();
  });

  $('kw-form').addEventListener('submit', function (e) {
    e.preventDefault();
    const input = $('kw-q');
    input.value.split(',').forEach(function (part) {
      const k = part.trim().replace(/ +/g, ' ');
      if (!k) return;
      const key = norm(k);
      if (!key || profile.keywords.some(function (x) { return norm(x.k) === key; })) return;
      profile.keywords.push({ k: k, auto: false });
      // (asked for after all: no longer "not me")
      if (profile.muted) profile.muted = profile.muted.filter(function (t) { return t !== key; });
    });
    input.value = '';
    refresh();
  });

  // --- Find the person (OpenAlex, called straight from the browser) ----------
  const ORCID_RE = /([0-9]{4}-[0-9]{4}-[0-9]{4}-[0-9]{3}[0-9Xx])/;
  const status = function (text, error) {
    $('who-status').textContent = text || '';
    $('who-status').classList.toggle('error', !!error);
  };
  const getJSON = function (url) {
    return fetch(url, { headers: { Accept: 'application/json' } }).then(function (r) {
      if (!r.ok) throw new Error('HTTP ' + r.status);
      return r.json();
    });
  };

  function renderPicked() {
    const box = $('who-picked');
    box.textContent = '';
    box.classList.toggle('show', !!profile.author);
    if (!profile.author) return;
    const info = document.createElement('div');
    const name = document.createElement('div');
    name.className = 'who-name';
    name.textContent = profile.author.name;
    const sub = document.createElement('div');
    sub.className = 'who-sub';
    sub.textContent = profile.author.sub || '';
    info.appendChild(name); info.appendChild(sub);
    const clear = document.createElement('button');
    clear.type = 'button';
    clear.className = 'who-clear';
    clear.textContent = 'Remove';
    clear.addEventListener('click', function () {
      profile.author = null;
      profile.keywords = profile.keywords.filter(function (k) { return !k.auto; });
      profile.muted = [];
      papers.clear();
      renderPicked(); refresh();
    });
    box.appendChild(info); box.appendChild(clear);
  }

  // Results appear as you type, from OpenAlex's author autocomplete (free, no
  // key, matches half-typed names, and knows most people's institution).
  const whoInput = $('who-q');
  let whoTimer = null, whoSeq = 0;
  const SHOWN = 10;                      // names listed at first; the rest are behind "Show more"
  let whoOpen = false;                   // "Show more" was pressed for the name now typed

  // `wider`, if given, is what the last row does: search beyond HCI.
  function showResults(found, wider) {
    const box = $('who-results');
    box.textContent = '';
    found.slice(0, whoOpen ? found.length : SHOWN).forEach(function (a) {
      const b = document.createElement('button');
      b.type = 'button';
      b.className = 'who-result';
      const name = document.createElement('div');
      name.className = 'who-name';
      name.textContent = a.name;
      if (a.aff) {
        const aff = document.createElement('span');
        aff.className = 'who-aff';
        aff.textContent = ' (' + a.aff + ')';
        name.appendChild(aff);
      }
      const sub = document.createElement('div');
      sub.className = 'who-sub';
      sub.textContent = a.sub;
      b.appendChild(name); b.appendChild(sub);
      b.addEventListener('click', function () { pick({ key: a.key, name: a.name, sub: [a.aff, a.sub].filter(Boolean).join(' · ') }); });
      box.appendChild(b);
    });
    if (!whoOpen && found.length > SHOWN) {
      const more = document.createElement('button');
      more.type = 'button';
      more.className = 'who-more';
      more.textContent = 'Show ' + (found.length - SHOWN) + ' more';
      more.addEventListener('click', function () { whoOpen = true; showResults(found, wider); });
      box.appendChild(more);
    }
    if (wider) {
      const all = document.createElement('button');
      all.type = 'button';
      all.className = 'who-more';
      all.textContent = 'Not listed? Search every field for this name';
      all.addEventListener('click', function () { all.disabled = true; all.textContent = 'Searching…'; wider(); });
      box.appendChild(all);
    }
  }

  const papersLabel = function (n) { return n + (n === 1 ? ' paper' : ' papers'); };
  // Everywhere a person is last known to work, not only the first place
  // listed, and where they are now first. `papers`, when we have it, says how
  // much of their newest work comes from each place (recentPlaces): most
  // first. That is what tells a real move (the newest papers carry the new
  // address) from a namesake merged into the profile (a stray paper from
  // somewhere else). Without it, or on a tie, `history` decides, the years
  // they published from each place: the latest year first, and of two that
  // are both current, the one joined later.
  const instNames = function (list, history, papers) {
    const years = {};
    (history || []).forEach(function (h) {
      const y = h.years || [];
      if (h.institution && y.length) years[h.institution.id] = [Math.max.apply(null, y), Math.min.apply(null, y)];
    });
    const found = [];
    (list || []).forEach(function (i) {
      if (!i || !i.display_name || found.some(function (f) { return f.name === i.display_name; })) return;
      found.push({ name: i.display_name, n: (papers || {})[i.id] || 0, y: years[i.id] || [0, 0], at: found.length });
    });
    const names = found.sort(function (a, b) { return b.n - a.n || b.y[0] - a.y[0] || b.y[1] - a.y[1] || a.at - b.at; })
      .map(function (f) { return f.name; });
    // (a profile that is many namesakes rolled into one can list dozens)
    return names.slice(0, MAX_PLACES).join('; ') + (names.length > MAX_PLACES ? '; +' + (names.length - MAX_PLACES) + ' more' : '');
  };
  const MAX_PLACES = 4;
  // How much of a person's newest work comes from each institution
  // ({institution id: weight}; null if the call fails): their 25 newest
  // papers, each counting four fifths of the one before it, so the last
  // handful decide. Counting all 25 alike kept someone who has just moved at
  // the old place; going by the single newest paper, or by the year a place
  // first appears, fell for one paper by a namesake. One small call per
  // person ($0.0001 of the keyless allowance, about 15 KB).
  function recentPlaces(id) {
    return getJSON('https://api.openalex.org/works?per-page=25&sort=publication_date:desc&select=authorships&filter=author.id:' + id)
      .then(function (d) {
        const n = {};
        (d.results || []).forEach(function (w, at) {
          (w.authorships || []).forEach(function (a) {
            if (String((a.author || {}).id || '').split('/').pop() !== id) return;
            (a.institutions || []).forEach(function (i) { n[i.id] = (n[i.id] || 0) + Math.pow(0.8, at); });
          });
        });
        return n;
      }).catch(function () { return null; });
  }
  const PLACE_LOOKS = 3;                 // people per search whose newest papers are looked at for this
  const plain = function (t) {
    return (t || '').toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[^a-z0-9]+/g, ' ').trim();
  };
  // Keep only people whose name really contains what was typed: every typed
  // word must start one of the name's words, so "andrew kuznetsov" drops
  // "A. V. Kuznetsov" (if that leaves nobody, keep them all). Then order them:
  // a name with a typed word in full comes before one that only starts with
  // it ("ogan": Amy Ogan before Oganessian), a record that is one bare word
  // ("Ogan", hardly ever a person's whole name) goes last, and within each the
  // people OpenAlex files under HCI come first (a common name has hundreds of
  // namesakes, and here it is most likely the HCI one who is typing), then the
  // most cited.
  const fits = function (words, parts) {
    return words.every(function (w) { return parts.some(function (p) { return p.indexOf(w) === 0; }); });
  };
  function closest(q, found) {
    const words = plain(q).split(' ').filter(Boolean);
    const rated = found.map(function (a) {
      const parts = plain(a.name).split(' ').filter(Boolean);
      return {
        a: a,
        ok: fits(words, parts),
        whole: words.filter(function (w) { return parts.indexOf(w) >= 0; }).length,
        bare: parts.length < 2 ? 1 : 0,
      };
    });
    const strict = rated.filter(function (r) { return r.ok; });
    return (strict.length ? strict : rated)
      .sort(function (x, y) { return x.bare - y.bare || y.whole - x.whole || (y.a.hci || 0) - (x.a.hci || 0) || y.a.cites - x.a.cites; })
      .map(function (r) { return r.a; });
  }

  // Namesakes come back in no useful order, so put the most cited first.
  function searchPeople(q) {
    return getJSON('https://api.openalex.org/autocomplete/authors?q=' + encodeURIComponent(q)).then(function (d) {
      return (d.results || []).filter(function (r) { return r.works_count > 0; })
        .sort(function (x, y) { return (y.cited_by_count || 0) - (x.cited_by_count || 0); })
        .map(function (r) {
          return {
            key: 'id:' + String(r.id || '').split('/').pop(),
            name: r.display_name,
            aff: r.hint || '',
            cites: r.cited_by_count || 0,
            sub: papersLabel(r.works_count) + ' · ' + (r.cited_by_count || 0) + ' citations',
          };
        });
    });
  }

  // The autocomplete matches a typed phrase from its first letter on, so "scott
  // hudson" misses "Scott E. Hudson"; and for one word it returns only ten
  // names, which for a common last name ("hudson") are ten records called just
  // "Hudson". The full author search finds whole-word matches, best first, but
  // it is not free (keyless: about 100 a day per network address), so it runs
  // once per name, only after the typing has paused, and adds to the list.
  // It comes in two kinds. First only among people OpenAlex files under
  // Human-Computer Interaction (`hci`): 832 people are called "Yue Jiang", ten
  // of them in HCI, and no list of the 25 best-known would reach the one at
  // CHI. If nobody there has the name typed, or on request (the list's last
  // row), everyone: plenty of CHI people are filed under other fields.
  const HCI_FILTER = 'topics.subfield.id:1709';
  const deepSeen = new Map();
  let deepTimer = null;
  function searchDeep(q, hci) {
    const k = (hci ? 'hci ' : 'all ') + plain(q);
    if (!deepSeen.has(k)) {
      deepSeen.set(k, getJSON('https://api.openalex.org/authors?per-page=25' + (hci ? '&filter=' + HCI_FILTER : '') +
        '&select=id,display_name,works_count,cited_by_count,last_known_institutions,affiliations&search=' + encodeURIComponent(q))
        .then(function (d) {
          const people = (d.results || []).filter(function (r) { return r.works_count > 0; }).map(function (r) {
            return {
              key: 'id:' + String(r.id || '').split('/').pop(),
              name: r.display_name,
              cites: r.cited_by_count || 0,
              sub: papersLabel(r.works_count) + ' · ' + (r.cited_by_count || 0) + ' citations',
              r: r,
            };
          });
          // Whoever is at several places at once: look at the newest papers
          // of the first few as they will be listed, to say which comes first.
          const unsure = closest(q, people)
            .filter(function (a) { return (a.r.last_known_institutions || []).length > 1; }).slice(0, PLACE_LOOKS);
          return Promise.all(unsure.map(function (a) {
            return recentPlaces(a.key.slice(3)).then(function (n) { a.papers = n; });
          })).then(function () {
            return people.map(function (a) {
              return { key: a.key, name: a.name, cites: a.cites, sub: a.sub, hci: hci ? 1 : 0,
                       aff: instNames(a.r.last_known_institutions, a.r.affiliations, a.papers) };
            });
          });
        }));
    }
    return deepSeen.get(k);
  }
  // The names on show plus what a fuller search found. (The quick search
  // knows one institution per person, with its country; the fuller one knows
  // all of them, so its list replaces that for anyone with several.)
  function merged(found, more) {
    const have = new Map(found.map(function (a) { return [a.key, a]; }));
    const fuller = new Map(more.map(function (a) { return [a.key, a]; }));
    return found.map(function (a) {
      const m = fuller.get(a.key);
      return m ? Object.assign({}, a, { hci: a.hci || m.hci, aff: m.aff.indexOf('; ') > 0 ? m.aff : a.aff }) : a;
    }).concat(more.filter(function (a) { return !have.has(a.key); }));
  }

  function lookup() {
    const q = whoInput.value.trim();
    const seq = ++whoSeq;                 // ignore answers to older keystrokes
    if (/scholar\.google\./i.test(q)) {
      $('who-results').textContent = '';
      status('Google Scholar links cannot be read from here. Type your name instead.', true);
      return;
    }
    const orcid = q.match(ORCID_RE);
    if (orcid) {                          // a pasted ORCID iD still works
      const id = orcid[1].toUpperCase();
      status('');
      showResults([{ key: 'orcid:' + id, name: 'ORCID ' + id, sub: 'Use the papers linked to this ORCID iD' }]);
      return;
    }
    clearTimeout(deepTimer);
    whoOpen = false;
    if (q.length < 3) { $('who-results').textContent = ''; status(''); return; }
    const quick = searchPeople(q);
    quick.then(function (found) {
      if (seq !== whoSeq) return;
      status(found.length ? '' : 'Nobody found yet. Keep typing, or add keywords yourself below.');
      showResults(closest(q, found));
      // The typing has stopped on a whole-looking word: look deeper once. (A
      // single word waits a little longer: it may be the start of two.)
      const words = plain(q).split(' ').filter(Boolean);
      if (!words.length || words[words.length - 1].length < 3) return;
      deepTimer = setTimeout(function () {
        let all = found;
        const show = function (wider) { if (all.length) { status(''); showResults(closest(q, all), wider); } };
        const everyone = function () {
          return searchDeep(q, false).then(function (more) {
            if (seq !== whoSeq) return;
            all = merged(all, more);
            show(null);
          }).catch(function () { if (seq === whoSeq) show(null); });   // out of allowance or offline: keep what is shown
        };
        searchDeep(q, true).catch(function () { return []; }).then(function (hci) {
          if (seq !== whoSeq) return;
          all = merged(all, hci);
          // Somebody in HCI has this name: list them first and leave the rest
          // to the last row. Nobody: look among everyone straight away.
          if (!hci.some(function (a) { return fits(words, plain(a.name).split(' ')); })) return everyone();
          show(everyone);
        });
      }, words.length < 2 ? 900 : 600);
    }).catch(function () {
      if (seq !== whoSeq) return;
      $('who-results').textContent = '';
      status('Search is unavailable right now. You can still add keywords yourself below.', true);
    });
  }

  whoInput.addEventListener('input', function () { clearTimeout(whoTimer); whoTimer = setTimeout(lookup, 250); });
  $('who-form').addEventListener('submit', function (e) { e.preventDefault(); clearTimeout(whoTimer); lookup(); });

  // --- Or by ORCID iD ----------------------------------------------------------
  // No search here: the iD says exactly who it is. Their name and papers come
  // from the same index, looked up by the iD (the lookup itself is free).
  const orcidStatus = function (text, error) {
    $('orcid-status').textContent = text || '';
    $('orcid-status').classList.toggle('error', !!error);
  };
  // There is no button: the lookup starts by itself as soon as a whole iD has
  // been typed or pasted (also a full orcid.org link), or on Enter.
  let orcidDone = '';
  function lookupOrcid(complain) {
    const m = $('orcid-q').value.match(ORCID_RE);
    if (!m) {
      if (complain) orcidStatus('That is not an ORCID iD. It is 16 digits, like 0000-0002-1825-0097.', true);
      return;
    }
    const id = m[1].toUpperCase();
    if (id === orcidDone) return;          // (already looking this one up)
    orcidDone = id;
    status('');
    orcidStatus('Looking up ' + id + '…');
    getJSON('https://api.openalex.org/authors/orcid:' + id + '?select=display_name,works_count,last_known_institutions,affiliations')
      .then(function (a) {
        const aff = instNames(a.last_known_institutions, a.affiliations);
        return { name: a.display_name || 'ORCID ' + id, sub: [aff, 'ORCID ' + id].filter(Boolean).join(' · ') };
      })
      // Unknown there, or the lookup failed: still try the papers under this iD.
      .catch(function () { return { name: 'ORCID ' + id, sub: '' }; })
      .then(function (who) { pick({ key: 'orcid:' + id, name: who.name, sub: who.sub }, orcidStatus); });
  }
  $('orcid-form').addEventListener('submit', function (e) { e.preventDefault(); lookupOrcid(true); });
  $('orcid-q').addEventListener('input', function () {
    orcidStatus('');
    if (!ORCID_RE.test($('orcid-q').value)) orcidDone = '';
    lookupOrcid(false);
  });

  // --- Their papers (titles + abstracts) -------------------------------------
  function fetchWorks(key) {
    const filter = key.indexOf('orcid:') === 0 ? 'author.orcid:' + key.slice(6) : 'author.id:' + key.slice(3);
    return getJSON('https://api.openalex.org/works?per-page=100&sort=publication_date:desc&select=title,abstract_inverted_index,keywords&filter=' + filter)
      .then(function (d) {
        // Newest first. Someone with more than 100 papers is read from their
        // 30 most recent only, so old topics do not swamp what they do now.
        const many = ((d.meta || {}).count || 0) > 100;
        return (d.results || []).slice(0, many ? 30 : 100).map(function (w) {
          const words = [];
          const inv = w.abstract_inverted_index || {};
          Object.keys(inv).forEach(function (word) { inv[word].forEach(function (pos) { words[pos] = word; }); });
          return {
            title: w.title || '', abstract: words.join(' '),
            kws: (w.keywords || []).map(function (k) { return k.display_name || ''; }),
          };
        });
      });
  }

  // The keywords shown for someone found by name say what their papers are
  // about; the matching itself is done on the papers (see paperProfile). They
  // are OpenAlex's own keywords for each paper ("haptic feedback", "gaze
  // tracking"): the ones that recur across the person's papers and occur in
  // this programme. (Words counted out of their titles and abstracts used to
  // fill the list up; they were mostly vague single words, and are gone.)
  const MAX_KEYWORDS = 10;
  function generateKeywords(ix, works) {
    // (counted in their folded form, "soft robotic"; shown as OpenAlex writes them, "Soft robotics")
    const n = ix.ids.length, count = new Map(), label = new Map();
    works.forEach(function (w) {
      const seen = new Set();
      (w.kws || []).forEach(function (name) {
        const k = norm(name);
        if (!k || seen.has(k)) return;
        seen.add(k);
        count.set(k, (count.get(k) || 0) + 1);
        if (!label.has(k)) label.set(k, name.trim());
      });
    });
    const usable = [];
    count.forEach(function (c, term) {
      const df = dfOf(ix, term);
      if (df < 1 || df > n * 0.05) return;        // not in the programme, or too generic
      usable.push({ term: term, c: c, df: df, score: c * Math.log(n / df) });
    });
    const need = works.length >= 8 ? 2 : 1;        // must recur unless there are few papers
    let chosen = usable.filter(function (u) { return u.c >= need; })
      .sort(function (a, b) { return b.score - a.score; }).slice(0, MAX_KEYWORDS);
    if (chosen.length < 6) {                       // few recurring ones: add one-offs common at CHI
      chosen = chosen.concat(usable.filter(function (u) { return u.c < need; })
        .sort(function (a, b) { return b.df - a.df; }).slice(0, 6 - chosen.length));
    }
    return chosen.map(function (u) { return label.get(u.term) || u.term; });
  }

  // `say` is where progress is reported: under whichever box was used.
  function pick(author, say) {
    say = say || status;
    // The list goes away and stays away: a search still on its way back (the
    // slower, deeper one runs a moment after typing stops) must not refill it.
    whoSeq++;
    clearTimeout(whoTimer);
    clearTimeout(deepTimer);
    $('who-results').textContent = '';
    $('who-q').value = '';
    (say === status ? orcidStatus : status)('');
    say('Reading ' + author.name + '’s papers…');
    Promise.all([loadIndex(), fetchWorks(author.key)]).then(function (got) {
      const works = got[1].filter(function (w) { return w.title; });
      const terms = works.length ? generateKeywords(got[0], works) : [];
      const vec = works.length ? paperProfile(got[0], works) : [];
      if (vec.length) papers.set(vec, works.length); else papers.clear();
      profile.muted = [];
      const manual = profile.keywords.filter(function (k) { return !k.auto; });
      const taken = new Set(manual.map(function (k) { return norm(k.k); }));
      profile.author = author;
      profile.keywords = terms.filter(function (t) { return !taken.has(norm(t)); })
        .map(function (t) { return { k: t, auto: true }; }).concat(manual);
      renderPicked();
      if (works.length) $('orcid-q').value = '';
      say(!works.length ? 'No papers found for this profile. Add keywords yourself below.'
        : 'Matched the program to your ' + works.length + (works.length === 1 ? ' paper. ' : ' papers. ') +
          (terms.length ? 'The keywords below are what stood out: remove any that are off, or add your own.'
            : 'Add keywords below to steer it.'));
      refresh();
      // In the walk-through: on to the keywords, whether or not any were made
      // (with none, that step says why and asks for some).
      if (obOn && obStep() === 'you') {
        kwNote = works.length ? '' : 'No papers found for ' + author.name + '. Add a few keywords yourself.';
        if (kwNote) refresh();
        obGo('keywords');
      }
    }).catch(function () {
      say('Could not read that profile right now. You can still add keywords yourself below.', true);
    });
  }

  // Someone found by name before scores were made from their papers has
  // keywords but no profile of their papers yet: read the papers once more,
  // quietly. Their keywords are left as they are.
  if (profile.author && profile.author.key && !papers.get()) {
    Promise.all([loadIndex(), fetchWorks(profile.author.key)]).then(function (got) {
      const works = got[1].filter(function (w) { return w.title; });
      const vec = works.length ? paperProfile(got[0], works) : [];
      if (!vec.length || papers.get()) return;
      papers.set(vec, works.length);
      refresh();
    }).catch(function () {});
  }

  // --- Topics: the CHI keyword list, picked by tapping ------------------------
  // A picked topic is a keyword like any other ({k: its name, topic: its id,
  // terms: what it looks for}), so removing its chip above unpicks it here.
  const topicChips = Array.from(document.querySelectorAll('.topic-chip'));
  function paintTopics() {
    const have = new Set(profile.keywords.map(function (k) { return k.topic; }).filter(Boolean));
    topicChips.forEach(function (c) { c.setAttribute('aria-pressed', have.has(c.dataset.topic)); });
    document.querySelectorAll('.topic-area').forEach(function (a) {
      a.querySelector('.topic-n').textContent = a.querySelectorAll('.topic-chip[aria-pressed="true"]').length || '';
    });
    if ($('topic-current')) $('topic-current').textContent = have.size ? have.size + ' picked' : 'None picked';
  }
  topicChips.forEach(function (c) {
    c.addEventListener('click', function () {
      const id = c.dataset.topic, at = profile.keywords.findIndex(function (k) { return k.topic === id; });
      if (at >= 0) profile.keywords.splice(at, 1);
      else if (TOPICS[id]) profile.keywords.push({ k: TOPICS[id][0], auto: false, topic: id, terms: TOPICS[id][1] });
      refresh();
    });
  });

  // --- The walk-through (a first visit, or "Show the introduction again") ------
  // This same page, one step at a time: what the app is for (intro), finding
  // yourself (you) or picking topics instead (topics), then your keywords
  // (keywords). The step is the address's #fragment, so the browser's own Back
  // goes back a step and a reload stays put. Which parts a step shows is in the
  // styles (body.ob, data-step); body.ob itself is set by the early script.
  const obOn = document.body.classList.contains('ob');
  // (no topics step while the topic list is switched off: see _TOPICS_ON)
  const OB_STEPS = $('topics-card') ? ['intro', 'you', 'topics', 'keywords'] : ['intro', 'you', 'keywords'];
  let topicsFrom = 'you';                // where Back goes from the topic list
  const obStep = function () {
    const h = location.hash.slice(1);
    return OB_STEPS.indexOf(h) > 0 ? h : 'intro';
  };
  const obGo = function (step) { if (step === obStep()) obShow(); else location.hash = '#' + step; };
  function obLabel() {
    if (!obOn) return;
    const step = obStep(), btn = $('ob-next');
    const skip = (step === 'you' && !profile.author) || (step === 'keywords' && !profile.keywords.length);
    btn.textContent = step === 'intro' ? 'Get started'
      : step === 'you' ? (skip ? 'Skip this step' : 'Continue')
      : step === 'topics' ? 'Continue'
      : (skip ? 'Skip for now' : 'Show my program');
    btn.classList.toggle('skip', skip);
  }
  function obShow() {
    const step = obStep();
    document.body.dataset.step = step;
    const at = { intro: 0, you: 1, topics: 1, keywords: 2 }[step];
    Array.from($('ob-dots').children).forEach(function (d, i) { d.classList.toggle('on', i === at); });
    $('ob-back').hidden = step === 'intro';
    if (step === 'topics' && $('topics-card')) $('topics-card').open = true;
    obLabel();
    window.scrollTo(0, 0);
    if (step === 'intro') demo.start();
  }
  function obFinish() {
    introDone = true;
    save();
    try { sessionStorage.removeItem('chi27.ob'); } catch (e) {}
    location.href = $('done').href;
  }

  // Step 1's picture: the week view on a little phone - the real page in a
  // frame, with example scores (?demo=1) - and three notes pointing into it.
  // When the page in the frame has loaded, this scrolls it to the day before
  // its "today", finds what each note is about (the paper session with the
  // most colour, the reddest workshop stripes, the Now line), puts each note at
  // that height and draws an arrow from it to the thing.
  const demo = {
    started: false, ready: false,
    start: function () {
      if (demo.started) { demo.draw(); return; }
      demo.started = true;
      const frame = $('ob-frame');
      frame.addEventListener('load', function () {
        demo.ready = true;
        demo.draw();
        setTimeout(demo.draw, 700);      // (once more, in case the little page was still settling)
      });
      frame.src = frame.dataset.src;
      window.addEventListener('resize', demo.draw);
      demo.draw();
    },
    draw: function () {
      const box = $('ob-demo'), frame = $('ob-frame'), screen = frame.parentNode;
      if (!box.offsetWidth) return;                     // (not on this step)
      const s = screen.clientWidth / 375;               // the little page is laid out 375px wide
      screen.style.setProperty('--s', s);
      if (!demo.ready) return;
      let win = null, doc = null;
      try { win = frame.contentWindow; doc = win.document; } catch (e) { return; }
      const today = doc.querySelector('.day-row.today');
      const day = (today && today.previousElementSibling) || doc.querySelector('.day-row');
      if (!day) return;
      const head = doc.querySelector('.top-bar');
      win.scrollTo(0, day.getBoundingClientRect().top + win.scrollY - (head ? head.getBoundingClientRect().height : 0) - 8);
      const o = frame.getBoundingClientRect(), b = box.getBoundingClientRect();
      const place = function (el) {                     // a thing on the little page, in this picture
        const r = el.getBoundingClientRect();
        return { x: o.left - b.left + r.left * s, y: o.top - b.top + r.top * s, w: r.width * s, h: r.height * s };
      };
      const colour = function (col) {
        let v = 0;
        col.querySelectorAll('i').forEach(function (c) {
          v += c.classList.contains('h') ? 4 : c.classList.contains('w') ? 2 : c.classList.contains('m') ? 1 : 0;
        });
        return v;
      };
      const talks = Array.from(day.querySelectorAll('.heat-col')).filter(function (c) {
        return !c.classList.contains('heat-tiles') && c.querySelector('i[data-id]');
      });
      const session = talks.sort(function (x, y) { return colour(y) - colour(x); })[0];
      let stripes = Array.from(day.querySelectorAll('i.s.h'));
      if (!stripes.length) stripes = Array.from(day.querySelectorAll('i.s.w'));
      // (one stripe per time block, two at most: in each block the one nearest the notes)
      stripes.sort(function (x, y) { return y.getBoundingClientRect().left - x.getBoundingClientRect().left; });
      const blocks = new Set();
      stripes = stripes.filter(function (st) {
        const blk = st.closest('.heat-block');
        if (blocks.has(blk)) return false;
        blocks.add(blk);
        return true;
      }).slice(0, 2).sort(function (x, y) { return x.getBoundingClientRect().top - y.getBoundingClientRect().top; });
      const nowLine = doc.querySelector('.heat-now');
      const targets = {
        session: session ? [place(session)] : [],
        workshop: stripes.map(place),
        now: nowLine ? [place(nowLine)] : [],
      };
      // each note level with what it is about, top to bottom, never overlapping
      const list = box.querySelector('.ob-notes'), l = list.getBoundingClientRect(), dy = l.top - b.top;
      const rows = Array.from(list.children).map(function (li) {
        const t = targets[li.dataset.target] || [];
        li.hidden = !t.length;
        if (!t.length) return null;
        const mid = t.reduce(function (sum, r) { return sum + r.y + r.h / 2; }, 0) / t.length;
        return { li: li, t: t, kind: li.dataset.target, mid: mid, h: li.offsetHeight };
      }).filter(Boolean).sort(function (x, y) { return x.mid - y.mid; });
      let floor = 0;
      rows.forEach(function (row, i) {
        row.top = Math.max(floor, row.mid - dy - row.h / 2);
        floor = row.top + row.h + 14;
        row.li.style.top = Math.round(row.top) + 'px';
        row.li.style.setProperty('--i', i);
      });
      // the arrows (and a box round the paper session), drawn over the whole picture
      const f = function (v) { return Math.round(v * 10) / 10; };
      let out = '<defs><marker id="ob-tip" viewBox="0 0 10 10" refX="8.5" refY="5" markerWidth="7" markerHeight="7" orient="auto">' +
        '<path d="M0 0.5L10 5L0 9.5z" fill="#1d1d1f"/></marker></defs>';
      rows.forEach(function (row, i) {
        const x0 = l.left - b.left - 6, y0 = row.top + dy + Math.min(row.h / 2, 17);
        let g = '';
        row.t.forEach(function (r) {
          // where it lands: beside a session's box or a stripe, or on the Now line near its end
          const x1 = row.kind === 'now' ? r.x + r.w * 0.86 : r.x + r.w + (row.kind === 'session' ? 5 : 3);
          // (a stripe is met near its top: its block's label sits across its middle)
          const y1 = r.y + r.h * (row.kind === 'workshop' ? 0.2 : 0.5), bend = Math.max(12, (x0 - x1) * 0.4);
          g += '<path d="M' + f(x0) + ' ' + f(y0) + 'C' + f(x0 - bend) + ' ' + f(y0) + ' ' + f(x1 + bend) + ' ' + f(y1) + ' ' +
            f(x1) + ' ' + f(y1) + '" fill="none" stroke="#1d1d1f" stroke-width="1.6" stroke-linecap="round" marker-end="url(#ob-tip)"/>';
          if (row.kind === 'session') {
            g += '<rect x="' + f(r.x - 2) + '" y="' + f(r.y - 2) + '" width="' + f(r.w + 4) + '" height="' + f(r.h + 4) +
              '" rx="3" fill="none" stroke="#1d1d1f" stroke-width="1.8"/>';
          }
        });
        out += '<g style="--i:' + i + '">' + g + '</g>';
      });
      const svg = $('ob-arrows');
      svg.setAttribute('viewBox', '0 0 ' + f(b.width) + ' ' + f(b.height));
      svg.innerHTML = out;
      box.classList.add('shown');
    },
  };

  if (obOn) {
    window.addEventListener('hashchange', obShow);
    $('ob-next').addEventListener('click', function () {
      const step = obStep();
      if (step === 'intro') obGo('you');
      else if (step === 'keywords') obFinish();
      else obGo('keywords');
    });
    $('ob-back').addEventListener('click', function () {
      const step = obStep();
      obGo(step === 'you' ? 'intro' : step === 'topics' ? topicsFrom : 'you');
    });
    $('ob-skip').addEventListener('click', function (e) { e.preventDefault(); obFinish(); });
    $('ob-orcid').addEventListener('click', function () {
      document.body.classList.add('ob-orcid-open');
      $('orcid-q').focus();
    });
    if ($('ob-topics')) $('ob-topics').addEventListener('click', function () { topicsFrom = 'you'; obGo('topics'); });
    if ($('ob-nopapers')) $('ob-nopapers').addEventListener('click', function () { obGo('keywords'); });
    if ($('ob-more-topics')) $('ob-more-topics').addEventListener('click', function () { topicsFrom = 'keywords'; obGo('topics'); });
    obShow();
  }

  renderPicked();
  refresh();
})();
"""

# The Starred page: everything starred on this device, as an agenda. The ids
# come from localStorage, the details from the same file Global Search uses.
# Author and Affiliation pages have no parent page: "Back" returns to wherever
# the visitor came from (the paper, the search), or home if they came from nowhere.
_JS_BACK = """
(function () {
  const back = document.querySelector('.top-back');
  if (!back) return;
  back.addEventListener('click', function (e) {
    let internal = false;
    try { internal = new URL(document.referrer).origin === location.origin; } catch (err) {}
    if (internal && history.length > 1) { e.preventDefault(); history.back(); }
  });
})();
"""

_JS_MAP = """
(function () {
  // Opened for a room (the Map button on a paper): start at that room's floor.
  const here = document.querySelector('.floor.here');
  if (here) here.scrollIntoView({ block: 'start' });
})();
"""

_JS_STARRED = r"""
(function () {
  const out = document.getElementById('st-list'), status = document.getElementById('st-status');
  let starred = [], scores = {};
  try { starred = (JSON.parse(localStorage.getItem('chi27.starred')) || []).map(String); } catch (e) {}
  try { scores = JSON.parse(localStorage.getItem('chi27.scores')) || {}; } catch (e) {}
  const now = new URLSearchParams(location.search).get('now');
  const link = function (path) { return path + (now ? '?now=' + encodeURIComponent(now) : ''); };
  if (!starred.length) {
    status.textContent = 'Nothing starred yet. Open a paper or a session and tap its star.';
    return;
  }
  const AWARDS = { 1: { key: 'best', label: 'Best Paper' }, 2: { key: 'hm', label: 'Honorable Mention' } };
  const DAYS = { Mon: 'Monday', Tue: 'Tuesday', Wed: 'Wednesday', Thu: 'Thursday', Fri: 'Friday', Sat: 'Saturday', Sun: 'Sunday' };

  function el(tag, cls, text) {
    const e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text) e.textContent = text;
    return e;
  }
  // A starred session that lists nothing (a breakfast, a reception): a plain row.
  function row(href, title, where) {
    const a = el('a', 'gs-row starred');
    a.href = link(href);
    const main = el('div', 'gs-main');
    main.appendChild(el('div', 'gs-title', title));
    main.appendChild(el('div', 'gs-where', where));
    a.appendChild(main);
    return a;
  }
  // A paper, as the same card the Session view uses: score strip, when and
  // where, award, title, authors (six at most).
  function card(p, when, score, award) {
    const tier = window.chi27Tier(score);
    const a = el('a', 'paper starred tier-' + tier + (award ? ' award award-' + award.key : ''));
    // (each winner's border starts somewhere else on its way round: the same sum as _rim in the Python)
    if (award) a.style.setProperty('--rim', '-' + (Number(p[0]) * 7919 % 1500 / 100) + 's');
    a.href = link('/chi27/content/' + p[0]);
    const strip = el('div', 'paper-score');
    strip.title = 'Score out of 10: how well this matches your keywords';
    strip.appendChild(el('span', 'score-num', (score / 10).toFixed(1)));
    const star = el('span', 'paper-star');
    star.setAttribute('role', 'button');
    star.setAttribute('aria-label', 'Star this paper');
    star.setAttribute('aria-pressed', 'true');
    star.tabIndex = 0;
    star.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3.2l2.7 5.6 6.1.8-4.5 4.3 1.1 6.1L12 17.1 6.6 20l1.1-6.1L3.2 9.6l6.1-.8z"/></svg>';
    strip.appendChild(star);
    a.dataset.ids = p[0];
    a.appendChild(strip);
    const body = el('div', 'paper-body'), meta = el('div', 'paper-meta');
    meta.appendChild(el('span', 'paper-time', when));
    if (award) {
      const tag = el('span', 'paper-award');
      tag.appendChild(el('i', 'aw aw-' + award.key));
      tag.appendChild(document.createTextNode(award.label));
      meta.appendChild(tag);
    }
    body.appendChild(meta);
    body.appendChild(el('div', 'paper-title', p[1]));
    const names = p[2] ? p[2].split(', ') : [];
    if (names.length) body.appendChild(el('div', 'paper-authors', names.length > 6 ? names.slice(0, 6).join(', ') + ', et al.' : p[2]));
    a.appendChild(body);
    return a;
  }

  status.textContent = 'Loading…';
  fetch('/chi27/search.json?v=__SEARCH_V__').then(function (r) {
    if (!r.ok) throw new Error('search');
    return r.json();
  }).then(function (d) {
    const want = new Set(starred), mine = {}, filled = new Set();
    // [id, title, authors, sid, award, start] — grouped under their session
    d.papers.forEach(function (p) {
      filled.add(p[3]);
      if (want.has(String(p[0]))) (mine[p[3]] = mine[p[3]] || []).push(p);
    });
    let day = '', papers = 0, sessions = 0;
    // Sessions come in time order: [sid, name, "Wed 11:15", room, type]
    d.sessions.forEach(function (x) {
      // A starred session is not listed itself, its papers are; unless it has
      // none (a breakfast, a reception), where the session is all there is.
      const own = want.has(x[0]) && !filled.has(x[0]), list = (mine[x[0]] || []).sort(function (a, b) {
        return (a[5] || '').localeCompare(b[5] || '') || a[1].localeCompare(b[1]);
      });
      if (!own && !list.length) return;
      const d3 = x[2].slice(0, 3);
      if (d3 !== day) { day = d3; out.appendChild(el('div', 'gs-head', DAYS[d3] || d3)); }
      if (own) {
        sessions++;
        out.appendChild(row('/chi27/session/' + x[0], x[1], [x[2], x[4], x[3]].filter(Boolean).join(' · ')));
      }
      list.forEach(function (p) {
        papers++;
        out.appendChild(card(p, (p[5] ? d3 + ' ' + p[5] : x[2]) + ' · ' + x[1], scores[p[0]] || 0, AWARDS[p[4]] || null));
      });
    });
    const count = function (n, word) { return n + ' ' + word + (n === 1 ? '' : 's'); };
    status.textContent = (papers || sessions)
      ? [papers ? count(papers, 'paper') : '', sessions ? count(sessions, 'event') : ''].filter(Boolean).join(', ')
      : 'Nothing starred yet. Open a paper or a session and tap its star.';
  }).catch(function () {
    status.textContent = 'Could not load the program. Check your connection and reload.';
    status.classList.add('error');
  });
})();
"""

_JS_SEARCH = r"""
(function () {
  const $ = function (id) { return document.getElementById(id); };
  const input = $('gs-q'), out = $('gs-results'), status = $('gs-status');
  const MAX = 40;
  let scores = {}, starred = new Set();
  try { scores = JSON.parse(localStorage.getItem('chi27.scores')) || {}; } catch (e) {}
  try { starred = new Set((JSON.parse(localStorage.getItem('chi27.starred')) || []).map(String)); } catch (e) {}
  const now = new URLSearchParams(location.search).get('now');
  const link = function (path) { return path + (now ? '?now=' + encodeURIComponent(now) : ''); };
  // Lower-case and strip accents so "garcia" finds "García".
  const fold = function (t) { return (t || '').toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, ''); };

  // Award winners are found by typing the award: "best papers", "honorable
  // mention", "awards"... (words: what each award answers to, singular).
  const AWARDS = {
    1: { key: 'best', label: 'Best Paper', many: 'Best Papers', words: 'best paper award winner' },
    2: { key: 'hm', label: 'Honorable Mention', many: 'Honorable Mentions',
         words: 'honorable honourable mention award winner' },
  };

  let data = null;
  status.textContent = 'Loading the program…';
  fetch('/chi27/search.json?v=__SEARCH_V__').then(function (r) {
    if (!r.ok) throw new Error('search');
    return r.json();
  }).then(function (d) {
    const sessions = {};
    d.sessions.forEach(function (x) {
      sessions[x[0]] = { sid: x[0], name: x[1], when: x[2], room: x[3], type: x[4], text: fold(x[1] + ' ' + x[3]) };
    });
    data = {
      affs: (d.affiliations || []).map(function (x) { return { name: x[0], papers: x[1], people: x[2], text: fold(x[0]) }; }),
      authors: (d.authors || []).map(function (x) { return { id: x[0], name: x[1], inst: x[2], n: x[3], text: fold(x[1]) }; }),
      sessions: d.sessions.map(function (x) { return sessions[x[0]]; }),
      papers: d.papers.map(function (x) {
        return { id: x[0], title: x[1], authors: x[2], sess: sessions[x[3]], tt: fold(x[1]), ta: fold(x[2]),
                 award: AWARDS[x[4]] || null };
      }),
    };
    status.textContent = '';
    run();
  }).catch(function () {
    status.textContent = 'Could not load the program. Check your connection and reload.';
    status.classList.add('error');
  });

  // Text with the query words wrapped in <mark>, built with DOM nodes only.
  function marked(text, words) {
    const span = document.createElement('span');
    const folded = fold(text);
    // Folding can change the length (rare); then skip highlighting.
    if (folded.length !== text.length || !words.length) { span.textContent = text; return span; }
    const hit = new Uint8Array(text.length);
    words.forEach(function (w) {
      for (let i = folded.indexOf(w); i >= 0; i = folded.indexOf(w, i + w.length)) hit.fill(1, i, i + w.length);
    });
    let i = 0;
    while (i < text.length) {
      let j = i;
      while (j < text.length && hit[j] === hit[i]) j++;
      const piece = text.slice(i, j);
      if (hit[i]) { const m = document.createElement('mark'); m.textContent = piece; span.appendChild(m); }
      else span.appendChild(document.createTextNode(piece));
      i = j;
    }
    return span;
  }

  function row(href, title, sub, where, words, dot, award) {
    const a = document.createElement('a');
    // (a starred paper or session gets its little purple star)
    a.className = 'gs-row' + (starred.has(href.split('/').pop()) ? ' starred' : '');
    a.href = link(href);
    if (dot !== null) {
      const d = document.createElement('span');
      d.className = 'gs-dot ' + window.chi27Tier(dot);
      a.appendChild(d);
    }
    const main = document.createElement('div');
    main.className = 'gs-main';
    [['gs-title', title, true], ['gs-sub', sub, true], ['gs-where', where, false]].forEach(function (part) {
      if (!part[1]) return;
      const el = document.createElement('div');
      el.className = part[0];
      if (part[2]) el.appendChild(marked(part[1], words)); else el.textContent = part[1];
      if (award && part[0] === 'gs-where') {
        const tag = document.createElement('span');
        tag.className = 'gs-award ' + award.key;
        const icon = document.createElement('i');
        icon.className = 'aw aw-' + award.key;
        tag.appendChild(icon);
        tag.appendChild(document.createTextNode(award.label + ' · '));
        el.insertBefore(tag, el.firstChild);
      }
      main.appendChild(el);
    });
    a.appendChild(main);
    return a;
  }

  function head(text) {
    const h = document.createElement('div');
    h.className = 'gs-head';
    h.textContent = text;
    return h;
  }

  function run() {
    if (!data) return;
    const q = input.value.trim();
    const url = new URL(location.href);
    if (q) url.searchParams.set('q', q); else url.searchParams.delete('q');
    history.replaceState(null, '', url.pathname + url.search);
    out.textContent = '';
    const words = fold(q).split(' ').filter(Boolean);
    if (!words.length || words.join('').length < 2) { status.textContent = ''; return; }
    const all = function (text) { return words.every(function (w) { return text.indexOf(w) >= 0; }); };
    const count = function (n, word) { return n + ' ' + word + (n === 1 ? '' : 's'); };
    // For award names a plural counts too: "best papers", "honorable mentions", "awards".
    const single = words.map(function (w) { return w.length > 3 ? w.replace(/s$/, '') : w; });

    const sess = data.sessions.filter(function (x) { return all(x.text); });
    // People: a name with a word that starts with what was typed comes first
    // ("ogan": Amy Ogan before Marina Kogan), then those with the most papers.
    const starts = function (text) {
      return words.every(function (w) {
        for (let i = text.indexOf(w); i >= 0; i = text.indexOf(w, i + 1)) {
          if (i === 0 || !/[a-z0-9]/.test(text.charAt(i - 1))) return true;
        }
        return false;
      });
    };
    const people = data.authors.filter(function (x) { return all(x.text); })
      .map(function (x) { return { x: x, mid: starts(x.text) ? 0 : 1 }; })
      .sort(function (a, b) { return a.mid - b.mid || b.x.n - a.x.n; })
      .map(function (r) { return r.x; });
    // Title matches first, then author matches; best score first within each.
    // Award winners whose award (with or without title/author words) is what
    // was typed are listed separately and in full.
    const papers = [], winners = [];
    data.papers.forEach(function (p) {
      const inTitle = all(p.tt), text = p.tt + ' ' + p.ta;
      if (inTitle || all(text)) papers.push({ p: p, rank: inTitle ? 0 : 1 });
      else if (p.award && words.every(function (w, i) {
        return text.indexOf(w) >= 0 || (' ' + p.award.words + ' ').indexOf(' ' + single[i] + ' ') >= 0;
      })) winners.push(p);
    });
    papers.sort(function (a, b) { return a.rank - b.rank || (scores[b.p.id] || 0) - (scores[a.p.id] || 0); });
    winners.sort(function (a, b) {
      return a.award.key.localeCompare(b.award.key) || (scores[b.id] || 0) - (scores[a.id] || 0);
    });

    const affs = data.affs.filter(function (x) { return all(x.text); })
      .sort(function (a, b) { return b.papers - a.papers; });
    status.textContent = (papers.length || winners.length || sess.length || people.length || affs.length)
      ? [count(papers.length + winners.length, 'paper'), count(people.length, 'author'), count(affs.length, 'affiliation'),
         count(sess.length, 'session')].join(', ')
      : 'Nothing found for “' + q + '”.';
    if (affs.length) {
      out.appendChild(head(affs.length > 5 ? 'Affiliations (first 5)' : 'Affiliations'));
      affs.slice(0, 5).forEach(function (x) {
        const a = row('/chi27/affiliation', x.name, '', count(x.papers, 'paper') + ' · ' + x.people + (x.people === 1 ? ' person' : ' people'), words, null);
        a.href = '/chi27/affiliation?name=' + encodeURIComponent(x.name) + (now ? '&now=' + encodeURIComponent(now) : '');
        out.appendChild(a);
      });
    }
    if (people.length) {
      out.appendChild(head(people.length > 8 ? 'Authors (first 8)' : 'Authors'));
      people.slice(0, 8).forEach(function (x) {
        out.appendChild(row('/chi27/author/' + x.id, x.name, '', [x.inst, count(x.n, 'paper')].filter(Boolean).join(' · '), words, null));
      });
    }
    if (sess.length) {
      out.appendChild(head('Sessions'));
      sess.slice(0, 12).forEach(function (x) {
        out.appendChild(row('/chi27/session/' + x.sid, x.name, '', [x.when, x.type, x.room].filter(Boolean).join(' · '), words, null));
      });
    }
    const paperRow = function (p) {
      return row('/chi27/content/' + p.id, p.title, p.authors,
        p.sess ? p.sess.when + ' · ' + p.sess.name : '', words, scores[p.id] || 0, p.award);
    };
    if (papers.length) {
      out.appendChild(head(papers.length > MAX ? 'Papers (first ' + MAX + ')' : 'Papers'));
      papers.slice(0, MAX).forEach(function (m) { out.appendChild(paperRow(m.p)); });
    }
    if (winners.length) {
      const one = winners.every(function (p) { return p.award === winners[0].award; });
      out.appendChild(head(one ? winners[0].award.many : 'Award winners'));
      winners.forEach(function (p) { out.appendChild(paperRow(p)); });
    }
  }

  let timer = null;
  input.addEventListener('input', function () { clearTimeout(timer); timer = setTimeout(run, 120); });
  input.value = new URLSearchParams(location.search).get('q') || '';
})();
"""

# Back buttons labelled "Back" return to wherever the visitor came from inside
# the app, and fall back to their href otherwise.
# Papers / People switch on the Affiliation View.
_JS_SEGS = """
(function () {
  const segs = Array.from(document.querySelectorAll('.seg'));
  segs.forEach(function (seg) {
    seg.addEventListener('click', function () {
      segs.forEach(function (x) {
        x.classList.toggle('on', x === seg);
        document.getElementById(x.dataset.show).hidden = x !== seg;
      });
    });
  });
})();
"""
