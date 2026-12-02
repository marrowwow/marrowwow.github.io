# Marrow's Compendium: notes for Claude

## Where things are

- **This folder is the only home of the book:** `C:\Users\pedro\wow\marrow.github.io`. Sibling folders in
  `C:\Users\pedro\wow`: `wowsims-forever` (shared wowsims clone, never moved by the book), `wowsims-pinned` (the book's
  own wowsims builds), `wow-sim-tools` (statsheet helper, siml.py).
- **GitHub:** `origin` = https://github.com/marrowwow/marrowwow.github.io, branch `master`. Pushes authenticate through
  the GitHub CLI's `marrowwow` login (`credential.helper` in this repo's git config). `ppach` = the old repository,
  retired and read-only: never push there.
- **Old copy:** `C:\Users\pedro\Documents\marrow.github.io` is an archive. Don't work, commit or push there.
- **Website:** https://marrowwow.com, GitHub Pages from `docs/` on `master`:
  - `docs/index.html`: the landing page, hand-written (not generated). Same colours and font as the book.
  - `docs/compendium/`: the Eternal book (WoW: Forever), copied in by `eternal/deploy.R`.
  - `docs/classic/`: the Classic guide (archive), rendered from `classic/`.
  - `docs/eternal/`: redirect pages from the launch-day URLs to `/compendium/`. Keep them.
  - `docs/CNAME` (marrowwow.com) and `docs/.nojekyll`. The domain is at Cloudflare, DNS only (no proxy).
- The user's untracked work lives in this checkout (`eternal/drafts/`, `eternal/bug-reports/`, some
  `sw_proto_*.rds` caches). Leave it alone; never `git add -A` the whole tree.

## Publishing the book

1. From `eternal/`: `Rscript deploy.R`. It renders into an empty `_book/` and copies it to `../docs/compendium/`
   (`--posit` also updates the old Posit Connect copy; normally not needed).
2. Check the pages locally (serve `docs/` with `python -m http.server`), then commit `docs/` and the sources, and push
   `master`. GitHub Pages rebuilds in about a minute.

## Previewing one chapter

From `eternal/`: `Rscript data/preview_chapter.R 05b` (the chapter's file prefix). It renders that chapter alone into
`eternal/_preview/`, in seconds to about half a minute. Chapters are independent: `data/book_setup.R` loads packages,
knitr options, the chart theme and the `ggplot()` wrapper, and each chapter asks for the shared parts it needs with
`book_use("rage", "gear", ...)` (`data/setup_*.R`). Shared code goes in those files, not in another chapter.

## Look and charts

- Site theme: `eternal/_output.yml` (bs4_book) and `eternal/theme/marrow.css`. Warrior colours: class tan `#c69b6d`,
  brown `#8f5a2a` (Forever, the main series), rage red `#d1312a` (highlights), slate `#5b6b8c`; Classic is grey.
- Every chart uses `eternal/theme/charts.R` (theme, palettes `warrior`, `warrior_qual`, `warrior_seq`,
  `warrior_heat`). Don't hard-code other colours. Captions that name colours must match.
- Interactive charts: wrap the ggplot in `book_plotly()` and give the points a `text` aesthetic for the hover, with
  chunk option `out.width = "100%"`. Use it where reading exact values matters; keep static ggplot elsewhere.
- `theme/kofi.html` adds the Ko-fi links and the "← marrowwow.com" link to every page.

## wowsims and the sim caches

- Renders never fetch or update wowsims. The book uses the commit in `eternal/data/wowsims.lock`, built once into
  `wowsims-pinned/<commit>/`.
- To update wowsims, on purpose only: `Rscript data/wowsims_update.R` (report) then `--apply`. It checks each cache on
  its own (ledger: `eternal/data/sim_cache/wowsims/validated.tsv`) and re-runs only the caches whose numbers change.
  Details: `eternal/SIMS.md`.
- A render with no wowsims update must run no sims. If one does, find out why before going on.
- **Sims run in a Claude Code cloud session, not on this PC.** Procedure: `eternal/cloud/README.md`.
  - On Windows, a render stops on any sim that isn't cached and names it (`data/sims_guard.R`). Don't get around it
    with `options(sims.local = TRUE)` unless the user asks for that run on the PC.
  - When sims are needed (the guard stopped, a new or changed sim, a wowsims update, a sweep), start a cloud session:
    `start_session` with `target: "cloud"`, on a branch pushed with the code it needs (ask the user before committing
    or pushing). Its brief says what to sim and why, and to follow `eternal/cloud/README.md`, "Steps for the cloud
    session".
  - A cloud session never reports back here. When the user says it's done, take `eternal/data/sim_cache` (and
    `data/wowsims.lock` if it moved) from its branch ("Back at home") and render: the render must simulate nothing.
  - Stays on this PC: reading the sim code, `wowsims_sheet()` checks, one-chapter previews, renders from the cache,
    and the quick question sims of the `wow-sim-first` skill.
- The raid warrior's rotation (`eternal/data/wowsims/raid.apl.siml`) and the statsheet helper
  (`eternal/data/wowsims/statsheet/`) are copies kept in this repo so the cloud has them. Refresh them on purpose.

## Rules for the book's content

wowsims is the source of truth for Forever mechanics; state Blizzard's announcements as fact; model after wowsims, not
Classic (see the memories). Each chapter starts with its version line and keeps a changelog: update both when a
chapter changes.
