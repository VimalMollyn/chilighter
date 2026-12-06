"""Write the files the iOS app bundles: the program, ready to show.

The app (ios/) has no server behind it. Everything the website works out when
it starts (apps/chi27.py: the days, each talk's time, the timetable's blocks,
authors, affiliations, the floors and the index that scores are made from) is
worked out here instead, by that same module, and written to ios/Data/:

    core.json     days, sessions, items, the timetable, rooms and floors (read at launch)
    details.json  abstracts, authors and affiliations (read just after launch)
    index.json    normalised text of every paper, for scoring (read when scores are made)
    demo.json     the example scores the introduction shows
    thumbs/       first pages of the papers (AVIF, named by DOI)
    floors/       the floor plans (WebP)

Run it again whenever the program data changes, then build the app:

    uv run python scripts/build_ios_data.py

ios/Data/ is not part of the repository, for the same reason data/ is not.
"""
import gzip
import hashlib
import json
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from apps import chi27 as web  # noqa: E402  (builds everything at import)

OUT = ROOT / "ios" / "Data"
FMT = "%Y-%m-%dT%H:%M"


def wall(dt):
    """A venue wall-clock time, to the minute: "2026-04-15T11:00" ("" if none)."""
    return dt.strftime(FMT) if dt else ""


def doi_id(url):
    return url.rsplit("doi.org/", 1)[-1] if url else ""


def heat(day):
    """The day's timetable for the week view: the same blocks, columns and
    labels as web._heatmap draws, as data."""
    import itertools
    blocks = []
    for start, group in itertools.groupby(day["sessions"], key=lambda x: x["start"]):
        group = list(group)
        if len(group) == 1 and group[0]["type"] == "Event":
            continue
        talks = [x for x in group if web._is_talks(x)]
        tiles = [x for x in group if web._is_tiles(x)]
        others = [x for x in group if not web._is_talks(x) and not web._is_tiles(x)]
        cols = [{"sid": x["sid"], "kind": "talks", "ids": [i["id"] for i in x["items"]]} for x in talks]
        cols += [{"sid": x["sid"], "kind": "stripe", "ids": [i["id"] for i in x["items"]]} for x in others]
        alone = not talks and not others
        t_rows, t_gap, t_grow = (7, 2, 1.0) if alone else (13, 1, 0.8)
        for x in tiles:
            t_cols = -(-len(x["items"]) // t_rows)
            cols.append({"sid": x["sid"], "kind": "tiles", "ids": [i["id"] for i in x["items"]],
                         "rows": t_rows, "gap": t_gap, "grow": round(t_cols * t_grow, 1)})
        rows = max([len(x["items"]) for x in talks] + ([web._HEAT_ROWS] if (others or tiles) else []))
        end = max(x["end"] for x in group)
        blocks.append({
            "start": wall(start), "end": wall(end), "rows": rows,
            "startLabel": web._ampm(start), "endLabel": web._ampm(end) if rows > 1 else "",
            "label": web._heat_label(group), "cols": cols,
        })
    return blocks


def core():
    sessions = []
    for day in web.DAYS:
        for x in day["sessions"]:
            sessions.append({
                "id": x["sid"], "name": x["name"], "start": wall(x["start"]), "end": wall(x["end"]),
                "room": x["room"], "roomId": x["room_id"], "hasMap": bool(x["room_map"]),
                "type": x["type"], "kind": web._TYPE_SHORT.get(x["type"], x["type"]),
                # each item's own time in this session ("" if it has none: posters, demos)
                "items": [{"id": i["id"], "start": wall(i["start"]), "end": wall(i["end"])} for i in x["items"]],
            })
    items = []
    for cid in web._INDEX_IDS:
        item, sess = web._CONTENT[cid]
        items.append({
            "id": cid, "title": item["title"], "type": item["type"], "authors": item["authors"],
            "doi": doi_id(item["doi"]), "thumb": item["thumb"] or "", "award": item["award"] or "",
            # the session it is presented in, and its time there
            "sid": sess["sid"], "start": wall(item["start"]), "end": wall(item["end"]),
        })
    floors = []
    for fl in web._FLOORS:
        rooms = sorted(((r, web._rooms[r]) for r in fl["rooms"] if web._rooms.get(r)),
                       key=lambda x: web._natural(x[1]))
        out_rooms = []
        for rid, name in rooms:
            spot = web._room_spot(fl["key"], name) if fl["plan"] else None
            # (as in the Map view's cards, which show the page without its title strip)
            pin = [round(spot[0], 4), round((spot[1] - web._PLAN_STRIP) / (1 - web._PLAN_STRIP), 4)] if spot else None
            out_rooms.append({"id": rid, "name": name, "pin": pin})
        floors.append({"id": fl["id"], "name": fl["name"], "plan": fl["key"] if fl["plan"] else "",
                       "img": fl["img"], "rooms": out_rooms})
    return {
        "conference": "CHI 2027",
        "timeZone": web.VENUE_TZ.key,
        "defaultNow": web.DEFAULT_NOW,
        "talkCols": web._TALK_COLS,
        "planStrip": round(web._PLAN_STRIP, 5),
        "days": [{"date": d["date"].isoformat(), "start": wall(d["start"]), "end": wall(d["end"]),
                  "sessions": [x["sid"] for x in d["sessions"]], "heat": heat(d)} for d in web.DAYS],
        "sessions": sessions,
        "items": items,
        "floors": floors,
    }


def details():
    contents = []
    for cid in web._INDEX_IDS:
        d = web._DETAILS.get(cid, {})
        people = [{"id": pid, "name": name, "insts": insts} for pid, name, insts in d.get("people", [])]
        if d.get("abstract") or people:
            contents.append({"id": cid, "abstract": d.get("abstract", ""), "people": people})
    authors = [{"id": pid, "name": a["name"], "insts": a["insts"], "items": a["cids"]}
               for pid, a in web._AUTHORS.items()]
    affiliations = [{"name": f["name"], "items": f["cids"],
                     # most papers first, then by name (as on the affiliation's page)
                     "people": [[pid, k] for pid, k in sorted(
                         f["people"].items(), key=lambda kv: (-kv[1], web._AUTHORS[kv[0]]["name"].lower()))]}
                    for f in web._AFFS.values()]
    return {"contents": contents, "authors": authors, "affiliations": affiliations}


def demo():
    day = web.DAYS[min(3, len(web.DAYS) - 1)]["date"].isoformat()
    return {"now": f"{day}T10:20", "keywords": list(web._DEMO_KEYWORDS),
            "scores": {str(k): v for k, v in web._demo_scores().items()}}


def write(name, data):
    raw = json.dumps(data, separators=(",", ":"), ensure_ascii=False).encode()
    (OUT / name).write_bytes(raw)
    print(f"  {name:13} {len(raw) / 1_000_000:6.2f} MB")
    return raw


def online_only(path):
    """A file a cloud folder (Dropbox, iCloud) lists but has not downloaded:
    reading it would wait for the download, perhaps for ever."""
    st = path.stat()
    return st.st_size > 0 and st.st_blocks == 0


def main():
    (OUT / "thumbs").mkdir(parents=True, exist_ok=True)
    (OUT / "floors").mkdir(exist_ok=True)
    print(f"Writing {OUT.relative_to(ROOT)}/")

    index = gzip.decompress(web._INDEX_GZ)
    data = core()
    # Says which program this is: scores kept on a device were made for one
    # program, and are made again when the app comes with another.
    data["version"] = hashlib.md5(index).hexdigest()[:10]

    # First pages: only those that are really on this disk. An item whose
    # picture is missing is shown without one.
    missing = {i["thumb"] for i in data["items"] if i["thumb"] and online_only(web.THUMBS_DIR / i["thumb"])}
    for i in data["items"]:
        if i["thumb"] in missing:
            i["thumb"] = ""
    thumbs = {i["thumb"] for i in data["items"] if i["thumb"]}
    for old in OUT.glob("thumbs/*"):
        if old.name not in thumbs:
            old.unlink()
    for name in sorted(thumbs):
        src, dst = web.THUMBS_DIR / name, OUT / "thumbs" / name
        if not dst.exists() or dst.stat().st_size != src.stat().st_size:
            shutil.copyfile(src, dst)       # (the bytes only, none of the source folder's file attributes)
    plans = {f["plan"] for f in data["floors"] if f["plan"]}
    for old in OUT.glob("floors/*"):
        if old.stem not in plans:
            old.unlink()
    for key in sorted(plans):
        shutil.copyfile(web._FLOOR_PLANS[key][0], OUT / "floors" / f"{key}.webp")

    write("core.json", data)
    write("details.json", details())
    (OUT / "index.json").write_bytes(index)
    print(f"  {'index.json':13} {len(index) / 1_000_000:6.2f} MB")
    write("demo.json", demo())
    print(f"  {len(thumbs)} first pages, {len(plans)} floor plans")
    print(f"  {len(data['days'])} days, {len(data['sessions'])} sessions, {len(data['items'])} items")
    if missing:
        print(f"  NOTE: {len(missing)} first pages are listed in {web.THUMBS_DIR} but not downloaded to this "
              f"disk (online-only files of a cloud folder), and were left out. Download them and run this again.")


if __name__ == "__main__":
    main()
