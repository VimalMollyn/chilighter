<img src="static/chi27_assets/chilighter-icon-512.png" alt="" width="96">

# CHIlighter

A phone-first conference program for CHI 2027 that highlights the sessions and
papers relevant to you. Live at **[chilighter.com](https://chilighter.com)**.

This is a prototype. The CHI 2027 program does not exist yet, so the app runs
on the CHI 2026 program.

## What it does

- **The week at a glance.** One card per day with a timetable: time runs down,
  parallel sessions run across, and every talk is a tile coloured by how
  relevant it is to you (grey, yellow, orange, red).
- **Relevance from your own work.** Type your name or ORCID iD. Your papers
  are looked up on [OpenAlex](https://openalex.org), and every paper in the
  program gets a score from 0 to 10 for how close it is to them. Keywords you
  add or remove move the scores.
- **The rest of a program.** Day, session and paper pages, search across
  titles, authors, affiliations and sessions, author and affiliation pages, a
  venue map with a pin on the room, a "Now" button, stars, add-to-calendar and
  a CSV export of what you starred.
- **No account.** Everything personal (your keywords, scores and stars) stays
  in your browser's local storage. The only personal detail that leaves your
  device is the name or ORCID iD you type, which your browser sends to
  OpenAlex.
- **Phones first.** On a wide screen the week sits on the left and the page
  you opened beside it.

## Run it

You need Python 3.12 or later and [uv](https://docs.astral.sh/uv/).

```sh
git clone https://github.com/VimalMollyn/chilighter.git
cd chilighter
uv sync
# add the program data (see the next section), then:
uv run app.py
```

Then open <http://localhost:5001>. Set `PORT` to use another port.

## Program data

The program itself is not part of this repository. The app reads it from
`data/chi2026_data/`:

| File | What it is |
| --- | --- |
| `CHI_2026_program.json` | The full CHI 2026 program export, from <https://programs.sigchi.org/chi/2026>. It supplies abstracts, affiliations, awards, author pages and the venue's floors. |
| `CHI_2026_program.min.json` | A pruned copy that the pages are built from. Make it with `uv run python scripts/shrink_chi_program.py`. The app does not start without it. |
| `thumbs/` | Optional. A picture of each paper's first page, as AVIF files named by DOI (`10.1145_3772318.3793420.avif`). Without them, papers are shown without a picture. |

## How it is built

- One Python module, [`apps/chi27.py`](apps/chi27.py), on
  [FastHTML](https://fastht.ml). It holds the pages, the CSS and the scripts.
  There is no build step and no database. `app.py` starts it.
- Every page lives under `/chi27`, and `/` redirects there.
- Scores are computed in the browser, on the Settings page, from an index of
  the program (`/chi27/index.json`). The server never sees who you are.
- `static/chi27_assets/` holds the conference logo, the floor plans and the
  app icon. `scripts/chi27_floor_plans.py` makes the floor plan images from the
  venue's PDF.
- `apps/chi27_topics.txt` is the CHI keyword list for a topic picker, which is
  switched off at present (`_TOPICS_ON` in `apps/chi27.py`).

## Licence

The code is under the [MIT License](LICENSE).

Some things in or used by this repository belong to others and are not covered
by that licence:

- The CHI 2027 logo (`static/chi27_assets/chi27-logo.svg`), from the
  conference's site, [chi2027.acm.org](https://chi2027.acm.org).
- The floor plans (`static/chi27_assets/floors/`), made from the floor plan
  PDF of the CHI 2026 venue.
- The award symbols, from [Font Awesome Free](https://fontawesome.com) 6.7.2,
  under CC BY 4.0.
- [Add to Calendar Button](https://add-to-calendar-button.com) 3.7.0, under
  the Elastic License 2.0. It is loaded from a CDN on paper pages and is not
  included here.
- The program data and the papers' first pages, which are not included here.
