# Running the book's sims in the cloud

The home PC doesn't run sims. A Claude Code cloud session (a Linux machine, started from the Claude app or
claude.ai/code) runs them and pushes the results. The PC then renders the book from those results, which is quick
because every sim is already cached.

This works because every sim result is cached in `data/sim_cache/` (tracked in git), keyed only on things that are the
same on every machine (the request, the rotation file's lines, the code), and because both machines use the same
wowsims commit: the one in `data/wowsims.lock`. A result simmed in the cloud is a cache hit at home.

Every key goes through `stable_hash()` (`data/stable_hash.R`), which hashes its own text form of the inputs: code as
its parse tree, numbers to 12 significant digits, strings as UTF-8. So keys don't depend on the version of R or its
packages (the cloud's R comes from Ubuntu and can be older than the PC's) or on the operating system.

## The guard at home

On Windows, a sim that isn't cached stops the render with its name instead of running (`data/sims_guard.R`, called by
`cached_sim()`, `wowsims_fights()`, `cached_wowsims()`, `cached_wowsims_many()`, `raid_wowsims_many()` and the probes of
`wowsims_update(apply = TRUE)`). To run it on the PC anyway, set `options(sims.local = TRUE)` first. Off Windows (a
cloud session) sims run as usual. One-chapter previews (`data/preview_chapter.R`) leave uncached wowsims jobs out
instead of stopping.

## What goes to the cloud

- Any render the guard stops: a new or changed sim, a changed rotation file or setup.
- A wowsims update: `wowsims_update(apply = TRUE)` probes every cache on both commits (about 18 minutes on 12 cores when
  warrior or core code changed), then the render re-runs only the caches whose numbers changed.
- New sim sweeps and grids for the book, and anything that takes more than a few minutes of CPU.

Small things stay at home: reading code, `wowsims_sheet()`, one-chapter previews, and quick one-off answers (see
"Question sims" below).

## Starting one (from the home PC)

The cloud session clones github.com/marrowwow/marrowwow.github.io at the branch you name, so commit and push the code
it needs first (new sim code, rotation files, setups), on a branch of its own. Its brief says what to sim and why, and
to follow "Steps for the cloud session" below. The cloud environment needs push access to that repository.

## Steps for the cloud session

Run these from the repository root.

1. Set up the machine. This takes a few minutes the first time.

   ```bash
   bash eternal/cloud/setup.sh
   ```

   It clones wowsims forever into `~/wow/wowsims-forever`, builds the locked commit into `~/wow/wowsims-pinned/`, and
   writes `eternal/.Renviron` so R finds them. Its last lines give the wowsims commit and the number of cores.
2. Only if the brief asks for a wowsims update: from `eternal/`, run `Rscript data/wowsims_update.R` (a report: the
   commits and the files they touch), then `Rscript data/wowsims_update.R --apply`. It moves `data/wowsims.lock`,
   probes the caches and marks the changed ones stale in `data/sim_cache/wowsims/validated.tsv`.
3. Run the sims by rendering the book, from `eternal/`, in the background (a full re-sim takes about an hour on 12
   workers, much less when only a few caches are stale):

   ```bash
   cd eternal && Rscript -e 'bookdown::render_book("index.Rmd", "bookdown::bs4_book")' > /tmp/render.log 2>&1
   ```

   The render must finish without errors. The sims that ran are the rows with `how` = `ran` and the locked commit in
   `data/sim_cache/wowsims/validated.tsv`, and the changed files under `data/sim_cache/` (`git status`).
4. Commit only the results, and the lock if step 2 moved it. Don't commit `_book/`, `docs/` or `.Renviron`.

   ```bash
   git add eternal/data/sim_cache eternal/data/wowsims.lock
   git commit -m "Eternal: sims @<wowsims short commit> (cloud)"
   git push -u origin HEAD
   ```

5. End the session with the branch name, the wowsims commit, the sims that ran, and, after an update, the report's
   commits that touch warrior or core code. Those can change a rule that the text and `data/fight_sim.R` must follow
   (SIMS.md, "Keeping wowsims current").

## Back at home

A cloud session never reports back to a local one. When the user says it's done:

1. Take its results (and the lock, if it moved). From the repository root:

   ```powershell
   git fetch origin
   git checkout origin/<branch> -- eternal/data/sim_cache eternal/data/wowsims.lock
   ```

2. If the lock moved, fetch wowsims so the PC can build the new commit: `git -C ..\wowsims-forever fetch origin`.
3. Render as usual (`Rscript deploy.R` from `eternal/`). It should simulate nothing. If the guard stops, a key differs
   between the machines: find out why; don't re-sim at home. To see which part of the key differs, render that
   chapter on both machines with `options(stable_hash.dump = "<folder>")` first: it writes the text of every key to
   `<folder>/<hash>.txt`, and the two machines' files for that cache can be diffed.

## Question sims

The quick "which is better" sims (the `wow-sim-first` skill: `simreq.py` and the gear sim) use files outside this
repository (`auction-watch/gear-sim` and the skill's own scripts), so a cloud session can't run them yet. They take
seconds, so they run at home. A large sweep of them belongs in the cloud: first move the helpers into a repository
that the cloud session can clone.

## Files kept in this repository for the cloud

- `data/wowsims/raid.apl.siml`: the raid warrior's rotation, a copy of `auction-watch/gear-sim/fury.apl.siml`. Its
  lines are part of the raid caches' keys, so refresh it on purpose (and re-sim the raid caches in the cloud).
- `data/wowsims/statsheet/`: the character-sheet helper, a copy of `wow-sim-tools/statsheet`, built with each
  wowsims commit.
