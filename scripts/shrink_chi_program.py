"""Write a pruned, minified CHI program JSON: the file apps/chi27.py builds its pages from.

Author person IDs are resolved to display-name strings at prune time so the runtime
doesn't need the full people[] table. Break contents are dropped too.

    python scripts/shrink_chi_program.py
"""
import json
from pathlib import Path

ROOT = Path(__file__).parent.parent
SRC = ROOT / "data" / "chi2026_data" / "CHI_2026_program.json"
DST = ROOT / "data" / "chi2026_data" / "CHI_2026_program.min.json"


def _person_name(p):
    parts = [p.get("firstName", ""), p.get("middleInitial", ""), p.get("lastName", "")]
    return " ".join(x for x in parts if x)


def prune(raw):
    people_by_id = {p["id"]: _person_name(p) for p in raw["people"]}
    break_type_ids = {
        ct["id"] for ct in raw["contentTypes"] if ct.get("name") == "Break"
    }

    def resolve_authors(c):
        return [
            people_by_id.get(a["personId"], "Unknown") for a in c.get("authors", [])
        ]

    def keep_content(c):
        return not c.get("isBreak") and c.get("typeId") not in break_type_ids

    def doi_url(c):
        return c.get("addons", {}).get("doi", {}).get("url", "")

    return {
        "timeSlots": [
            {k: ts[k] for k in ("id", "startDate", "endDate")}
            for ts in raw["timeSlots"]
        ],
        "rooms": [{"id": r["id"], "name": r["name"]} for r in raw["rooms"]],
        "contentTypes": [
            {"id": ct["id"], "name": ct["name"]} for ct in raw["contentTypes"]
        ],
        "contents": [
            {
                "id": c["id"],
                "typeId": c.get("typeId"),
                "title": c.get("title", ""),
                "authors": resolve_authors(c),
                "doi": doi_url(c),
            }
            for c in raw["contents"]
            if keep_content(c)
        ],
        "sessions": [
            {
                "timeSlotId": s.get("timeSlotId"),
                "roomId": s.get("roomId"),
                "name": s.get("name"),
                "contentIds": s.get("contentIds", []),
            }
            for s in raw["sessions"]
        ],
        "events": [
            {
                "id": e.get("id"),
                "startDate": e.get("startDate"),
                "endDate": e.get("endDate"),
                "roomId": e.get("roomId"),
                "name": e.get("name"),
                "contentIds": e.get("contentIds", []),
            }
            for e in raw["events"]
        ],
    }


def main():
    with open(SRC) as f:
        raw = json.load(f)
    pruned = prune(raw)
    with open(DST, "w") as f:
        json.dump(pruned, f, separators=(",", ":"))
    src_mb = SRC.stat().st_size / 1_000_000
    dst_mb = DST.stat().st_size / 1_000_000
    print(f"{SRC.name}: {src_mb:.2f} MB -> {DST.name}: {dst_mb:.2f} MB")


if __name__ == "__main__":
    main()
