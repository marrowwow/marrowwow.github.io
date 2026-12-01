# How the book's sims run

The book uses two simulators.

1. **wowsims** ([github.com/wowsims/forever](https://github.com/wowsims/forever)) is the community simulator. The
   book treats it as the source of truth for how today's game works. Where the book's text or its own model
   disagrees with wowsims, the book changes. A local clone lives next to this repo, at
   `C:\Users\pedro\wow\wowsims-forever` (or wherever `WOWSIMS_REPO` points). The update script and the `statsheet`
   helper are shared with the gear sim, in `C:\Users\pedro\wow\wow-sim-tools` (or `WOW_SIM_TOOLS`).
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
from the book's warrior: they're keyed on the request and the **exact** wowsims commit, not the basis, and no canary
covers them. They take minutes, so they simply re-run when wowsims moves, and nothing in the raid setup can make the
book's warrior re-run. The Rotation chapter's tests are in `data/rotation.R` (`rotation_results()`), including the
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

A cached result is keyed on the full request (setup, rotation file, weapons, seed) and the basis commit. The basis
is the last wowsims commit that changed the book's results. wowsims commits many times a day, and most of those
commits change nothing the book's warrior does.

When wowsims moves to a new commit, `wowsims_check_basis()` runs the canaries first. The canaries are a small set of
sims, each with a fixed seed: the phase 2-like warrior, Windfury, the execute phase, the talent changes, the other two
rotations, three logged fights and the character sheet. The check takes about a minute.

- If every canary number is identical to the basis commit's, the new commit is recorded as giving the same results.
  Every cache stays valid.
  The character sheet is compared without its zeros, so a new sheet field at 0 (StatHP5, added in 297848d) doesn't
  count as a change.
- If any number differs, the new commit becomes the basis. Every wowsims sim runs again as the render needs it, and
  the stamps in the text change with them.

The record is `data/sim_cache/wowsims/basis.rds`: the basis commit, its canary results, and the commits found
equivalent to it. Each result still carries the commit that produced it. If the book starts to use a new part of
wowsims, add a canary for it in `wowsims_canaries()`. To key every cache on the exact commit instead, set
`options(wowsims.strict = TRUE)`.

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
`origin/master`). The first form changes nothing. It prints the commit range, the files changed by area (warrior,
core, shared, proto, data, other classes, outside the sim), the files the book's sims can reach, and the commits that
touch them. Read that list before you apply: if a commit changes a warrior or Forever rule, the text and
`fight_sim.R` need to follow it.

## Refreshing the numbers

- **Normal render:** run `bookdown::render_book("index.Rmd")` or `Rscript deploy.R`. The render uses the locked
  wowsims and re-runs only the sims whose inputs or basis commit changed. A full re-run of the wowsims sims takes about an hour
  on 12 workers. The biggest part is the 441-cell crit grid in Rage on Crit.
- **Stat Weights:** its runs (about 3,500 at first) take about an hour. Run `Rscript data/sw_prewarm.R` before a
  render to do them on their own.
- **Update wowsims:** `Rscript data/wowsims_update.R`, then `--apply` (see above).
- **A checkout somewhere else** (a git worktree, say): set `WOW_ROOT` to the folder that holds `wowsims-forever`,
  `wow-sim-tools` and `auction-watch`.
- **Force every sim to run again:** delete `data/sim_cache/` (our simulator) or `data/sim_cache/wowsims/` (wowsims).
- **When wowsims changes a rule:** the numbers update with the lock, but the text and `fight_sim.R` don't. Read the
  "commits touching them" list the update prints. If one changes a warrior or Forever rule, bring `fight_sim.R`'s
  Forever rules and the text in line with it.
