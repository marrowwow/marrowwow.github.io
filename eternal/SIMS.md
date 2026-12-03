# How the book's sims run

**Where sims run:** in a Claude Code cloud session, not on the home PC. On Windows a render stops on any sim that isn't
cached (`data/sims_guard.R`). The procedure, both sides: `cloud/README.md`.

The book uses two simulators.

1. **wowsims** ([github.com/wowsims/forever](https://github.com/wowsims/forever)) is the community simulator. The
   book treats it as the source of truth for how today's game works. Where the book's text or its own model
   disagrees with wowsims, the book changes. A local clone lives next to this repo, at
   `C:\Users\pedro\wow\wowsims-forever` (or wherever `WOWSIMS_REPO` points). The `statsheet` helper is kept in
   `data/wowsims/statsheet/` (a copy of the one in `C:\Users\pedro\wow\wow-sim-tools`), so a cloud session has it.
2. **Our simulator** (`data/fight_sim.R`, `data/flurry.R`) is a simplified model. It runs what wowsims can't:
   Classic, the older Forever builds, the readings of a tooltip that turned out not to be the rule, and the
   rage-block formula. Its Forever rules follow wowsims (see the header of `fight_sim.R`). The text labels its
   numbers as our simulator's.

Which sim uses which simulator, and why: `wowsims-migration.md`.

## The book's warrior in wowsims

`book_wowsims(dps, ap, crit, hit)` in `data/wowsims.R` builds the warrior the book describes:

- level 60 human, Berserker Stance, the Forever 17/34/0 talents;
- custom fist weapons of exactly the book's DPS (2.7 and 2.0 speed, no stats, no racial weapon skill);
- `bonus_stats` set so wowsims' own character sheet shows the book's attack power, crit and hit. The rates are
  measured on the sheet, and the result is checked. Berserker Stance's 3% crit is allowed for;
- no buffs or consumables, and a level 63 boss whose armor leaves 75% of physical damage;
- the book's rotation, `data/wowsims/book.apl.siml`: Reckless Swings, Execute in the execute phase, Bloodthirst,
  Whirlwind, then Heroic Strike at 72 rage. Two variants exist: `book_ww_first.apl.siml` (Whirlwind first) and
  `white_only.apl.siml` (the Flurry check).

## The raid warrior

Some chapters need a real raid setup instead: the Rotation chapter's choices depend on rage, Windfury and item procs.
The raid warrior (`raid_defaults` in `data/wowsims.R`) is the same level 60 human with the 17/34/0 talents, in pre-raid
best-in-slot gear (the auction-watch app's Full BiS set, with the wowsims site's Pre-BiS enchants), with the gear sim's
buffs, debuffs and consumables (Windfury included), its rotation (`../../auction-watch/gear-sim/fury.apl.siml`) and its
boss (3731 armor, 180 ± 5 s, execute below 20%). Chapters describe its gear by its character sheet (`raid_sheet()`),
and name only the items that do something beyond their stats.

`raid_wowsims_many(jobs)` runs it on parallel workers. Its caches (`data/sim_cache/wowsims/raid/`) are kept apart
from the book's warrior, so nothing in the raid setup can make the book's warrior re-run. The Rotation chapter's tests are in `data/rotation.R` (`rotation_results()`), including the
Sunder Armor tests the chapter doesn't use (kept for a Sunder Armor chapter).

SIML can't express custom items, a random seed or the combat log. So R turns the SIML into the player's settings
(`wowsimcli siml parse -json`), wraps them in a full `RaidSimRequest` (as the CLI itself does), and adds those three
things.

## Running sims

| Function                            | What it does                                                                                       |
| ----------------------------------- | -------------------------------------------------------------------------------------------------- |
| `wowsims_ensure()`                  | Uses wowsimcli built from the commit in `data/wowsims.lock`, building it if needed. Never fetches. Every wowsims call goes through it. |
| `cached_wowsims(name, p)`           | One multi-iteration run, cached in `data/sim_cache/wowsims/name.rds`.                              |
| `wowsims_fights(name, setups, n)`   | `n` one-iteration fights per setup, on parallel workers. Fight *i* gets seed `seed0 + i` in every setup, so setups are paired. Each fight's combat log gives Heroic Strike times, rage per Execute and an approximate "Bloodthirst starved" share. Returns the columns of `fight_sim.R`'s `simulate_fight`, cached. |
| `cached_wowsims_many(jobs)`         | Many runs of the book's warrior on parallel workers. Each job is the arguments to `book_wowsims()` plus iterations and seed, cached in `data/sim_cache/wowsims/jobs/` and keyed on those arguments, so a cached job skips calibrating the sheet. The Stat Weights chapter's runs (`data/stat_weights.R`) use it. |
| `wowsims_sheet(p)`                  | The character sheet wowsims computes (the `statsheet` helper).                                     |
| `wowsims_stamp(res)`                | "Simmed with wowsims forever @abc1234, 2026-11-19" for the text, linked to the commit.             |

Each of these takes `probe = FALSE` to opt its cache out of the probe on a wowsims update (see below).

## The caches

A cached result (in `data/sim_cache/wowsims/`) is keyed on what was asked: the setups, the rotation's lines, the
seeds and iterations, and the code that builds the request and reads the result. The wowsims commit isn't in the key.
Keys are made with `stable_hash()` (`data/stable_hash.R`), so they're the same on the PC and in a cloud session,
whatever their versions of R.
Instead, the ledger `data/sim_cache/wowsims/validated.tsv` records, for each cache, the wowsims commit it is
validated for. A render uses a cache when its key matches and the ledger says it's valid for the locked commit. So a
render with no wowsims update runs no wowsims sims, and a change to one chapter's setup re-runs only that cache.

When `wowsims_update(apply = TRUE)` moves the lock from commit A to commit B, it checks each cache valid at A
(`wowsims_revalidate()` in `data/wowsims_cache.R`):

1. **Nothing reachable changed.** If no file changed between A and B that the book's sims can reach (the warrior,
   core combat, the shared items, enchants, buffs and consumables, the protos and the item database; see
   `wowsims_area()`), every cache is stamped valid at B. Nothing runs. Commits that only touch other classes, the web
   UI, docs or tests end here.
2. **Otherwise, probe.** Each cache runs a few of its own fights again on B, with the same seeds. wowsims is
   deterministic for a seed, so identical numbers mean the change didn't touch that setup: the cache is stamped valid
   at B. If any number differs, the cache stays stale, and the next render re-runs it.
   - A fight-by-fight cache (`wowsims_fights`) plays its first 5 fights of each setup on B and compares them with the
     cached fights.
   - A multi-iteration cache plays 20 iterations with its seed on A's build and on B's (every commit's build is kept)
     and compares the two.
   - The book's warrior gets its bonus stats from the character sheet before its cache key is known. So one more probe
     calibrates a few setups on A and on B. If the sheet moved, every cache built that way is stale.

The update prints one line. A test commit that made Rend 10% stronger gave
`e89b707 -> c67fa48: 1 commits, 1 touch warrior/core/shared code; probes: 2817 unchanged, 63 changed (1060 s) ->
re-running at the next render: raid/ (63)`. The 63 were every raid run whose rotation casts Rend. The 8 without Rend
and all of the book's warrior passed. A test commit that only touched a mage file and the UI re-stamped all 2,880
caches in seconds. Probing takes about 18 minutes on 12 workers, most of it the 2,874 Stat Weights and raid runs
(each on both builds), against well over an hour to re-run everything.

What a probe can't prove: it plays only the first few fights, or 20 iterations. A change that only matters in a rare
event (a proc that didn't happen in the probed fights, a longer fight, a path that only a later execute phase reaches)
passes the probe, and the cache keeps its result from before the change. A section whose numbers hang on such events
can opt out with `probe = FALSE`: its cache then re-runs whenever anything reachable changes. To re-run everything,
use `wowsims_update(apply = TRUE, force = TRUE)` (or `--force`).

Each result still carries the commit that produced it (`res$version`), and the stamps in the text show that commit.
A cache that a probe carried forward keeps its old stamp, which is still the commit that ran it.

## Keeping wowsims current

The book is pinned to one wowsims commit: `data/wowsims.lock`. A render uses that commit and nothing else. It never
fetches, so a render that only changes a chart can't pick up a new wowsims by accident.

Each commit is built once, into its own folder: `wowsims-pinned/<commit>/` next to the clone (or `WOWSIMS_PINNED`).
The build uses a detached worktree of the clone (`wowsims-pinned/_src`), so it never moves the clone's checkout or
touches its `bin\wowsimcli.exe`, which the gear sim keeps current with `wow-sim-tools/wowsims_update.ps1`. If the
locked commit has no build yet, the render builds it (about 30 seconds with a warm Go cache). The render stops if the
clone doesn't have the commit or the build fails. Building needs Go, `protoc` and `protoc-gen-go`, as the script does.

To move to a newer wowsims, run the update from `eternal/`:

```
Rscript data/wowsims_update.R            # fetch, and show what changed since the lock
Rscript data/wowsims_update.R --apply    # also build it and move the lock
```

(or `wowsims_update()` and `wowsims_update(apply = TRUE)` in R; `--to <ref>` picks a commit other than
`origin/master`). The first form changes nothing. The second also checks the caches (see "The caches" above). It prints the commit range, the files changed by area (warrior,
core, shared, proto, data, other classes, outside the sim), the files the book's sims can reach, and the commits that
touch them. Read that list before you apply: if a commit changes a warrior or Forever rule, the text and
`fight_sim.R` need to follow it.

## Refreshing the numbers

- **Normal render:** run `bookdown::render_book("index.Rmd")` or `Rscript deploy.R`. The render uses the locked
  wowsims and re-runs only the sims whose inputs changed, or that the last update marked stale. A full re-run of the wowsims sims takes about an hour
  on 12 workers. The biggest part is the 441-cell crit grid in Rage on Crit.
- **Preview one chapter:** run `Rscript data/preview_chapter.R 05b` (a chapter by the start of its file name, or any
  part of it, such as `rotation`). It renders that chapter alone into `_preview/<chapter>/`, in a few seconds (Stat
  Weights 21 s, Rotation 6 s, Rage on Crit 8 s), and runs no new Stat Weights or raid sims. Each chapter's setup chunk
  sources `data/book_setup.R` and asks for the shared parts it needs (`book_use("rage", "gear")`, from
  `data/setup_*.R`), so a chapter renders the same alone as in the whole book. Links to other chapters don't resolve
  in a preview.
- **Calibrated setups:** building the book's warrior calibrates its bonus stats on wowsims' character sheet, two wowsims
  calls per setup. Rage on Crit's 441 setups are kept in `data/sim_cache/setups/` (`wowsims_setups_memo()`, local to
  each machine and not in git), and rebuilt after a wowsims update. The first render after one takes about 3 minutes
  longer.
- **Stat Weights:** its runs (about 3,500 at first) take about an hour. Run `Rscript data/sw_prewarm.R` before a
  render to do them on their own.
- **Update wowsims:** `Rscript data/wowsims_update.R`, then `--apply` (see above).
- **A checkout somewhere else** (a git worktree, say): set `WOW_ROOT` to the folder that holds `wowsims-forever`,
  `wow-sim-tools` and `auction-watch`.
- **Force every sim to run again:** delete `data/sim_cache/` (our simulator). For wowsims, apply an update with
  `--force`, or delete `data/sim_cache/wowsims/`.
- **When wowsims changes a rule:** the numbers update with the lock, but the text and `fight_sim.R` don't. Read the
  "commits touching them" list the update prints. If one changes a warrior or Forever rule, bring `fight_sim.R`'s
  Forever rules and the text in line with it.
