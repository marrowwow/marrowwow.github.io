# The Rotation chapter's wowsims runs: each rotation choice on and off, for the raid warrior (data/wowsims.R, "The raid
# warrior"). Each test edits one line of a copy of the gear sim's rotation (auction-watch/gear-sim/fury.apl.siml) and
# leaves the rest alone. Every variant uses the same random seed, so they play the same fights with the same luck, and
# the difference between two variants is the rule's effect. A port of drafts/rotation/rotation_tests.py (2026-12-01).
#
# The Sunder Armor tests take the raid's Sunder Armor and Expose Armor off the boss. The Rotation chapter assumes the
# raid applies them, so it doesn't use those tests; they're kept (and cached) for a chapter on Sunder Armor.
source("data/wowsims.R")

rot_apl <- readLines(raid_defaults$apl, warn = FALSE)

# Rotation edits. Each stops if the line it changes isn't in the rotation any more, so a change to the gear sim's
# rotation can't quietly turn a test into a copy of the reference.
apl_edit <- function(apl, old, new) {
  i <- which(apl == old)
  if (length(i) != 1) stop("rotation line not found once: ", old, call. = FALSE)
  append(apl[-i], new, after = i - 1)
}
apl_off <- function(apl, line) apl_edit(apl, line, sub("^  ", "  # ", line))   # comment a priority line out
apl_on  <- function(apl, line) apl_edit(apl, line, sub("^  # ", "  ", line))   # and back in

op_can    <- "    and current_rage <= 45"
op_group  <- '  group "Overpower Weaving"'
rend_grp  <- '  group "Rend Weave ON/OFF"'
ham_grp   <- '  group "Hamstring Weave ON/OFF"'
sunder    <- '  group "Sunder Armor" if number_targets == 1'
refresh   <- '  # group "Sunder Armor: Refresh" if number_targets == 1'
execute   <- "  cast execute if is_execute_phase(e20)"
rend_exec <- c("  strict_sequence(cast battle_stance, cast rend)",
               paste("      if is_execute_phase(e20) and number_targets == 1 and not dot(rend).is_active and current_rage >= 10",
                     "and $battle_stance_swap_ready"),
               "  cast rend if is_execute_phase(e20) and not dot(rend).is_active and aura(battle_stance).is_active and current_rage >= 10")
no_armor  <- "gift_of_arthas, faerie_fire, curse_of_recklessness"   # the raid's debuffs without Sunder and Expose Armor

# The variants: test, variant, whether it's the test's reference (what the others are compared with), the rotation's
# lines, and the raid's debuffs. Variants with the same rotation and debuffs share one run.
rot_variants <- function() {
  v <- function(test, variant, apl = rot_apl, ref = FALSE, debuffs = raid_defaults$debuffs)
    list(test = test, variant = variant, reference = ref, apl = apl, debuffs = debuffs)
  caps <- c(25, 30, 35, 40, 45, 50, 55, 60, 73, 100)
  c(list(v("baseline", "current rotation", ref = TRUE),
         v("overpower", "no Overpower", apl_off(rot_apl, op_group))),
    lapply(caps, function(cap) v("overpower", sprintf("swap at <= %d rage", cap),
                                 apl_edit(rot_apl, op_can, sprintf("    and current_rage <= %d", cap)), ref = cap == 45)),
    list(v("overpower_execute", "weave in execute too (current)", ref = TRUE),
         v("overpower_execute", "no Overpower in execute", apl_edit(rot_apl, op_can, c(op_can, "    and not is_execute_phase(e20)"))),
         v("overpower_execute", "in execute only at <= 25 rage",
           apl_edit(rot_apl, op_can, paste("    and (current_rage <= 45 and not is_execute_phase(e20)",
                                           "or current_rage <= 25 and is_execute_phase(e20))"))),
         v("rend", "no Rend", apl_off(rot_apl, rend_grp)),
         v("rend", "Rend outside execute (current)", ref = TRUE),
         v("rend", "Rend also in execute, before Execute", apl_edit(rot_apl, execute, c(rend_exec, execute))),
         v("hamstring", "Hamstring weave (current)", ref = TRUE),
         v("hamstring", "no Hamstring weave", apl_off(rot_apl, ham_grp)),
         v("sunder", "raid Sunder + Expose Armor (setup)"),
         v("sunder", "no armor debuff, no Sunder", apl_off(rot_apl, sunder), ref = TRUE, debuffs = no_armor),
         v("sunder", "self: stack to 5 first, re-stack on drop", debuffs = no_armor),
         v("sunder", "self: stack to 5 first + refresh", apl_on(rot_apl, refresh), debuffs = no_armor),
         v("sunder", "self: refresh only, no stacking first", apl_on(apl_off(rot_apl, sunder), refresh), debuffs = no_armor)))
}

# The Cooldowns section's variants: when Death Wish, Recklessness and Mighty Rage Potion go up. The gear sim's rotation
# casts Death Wish only in the fight's last 30 seconds (multiple_cd_usages with align_cd_end: its 3-minute cooldown is
# longer than the fight less half its buff), never casts Recklessness (its group is commented out), and drinks the
# potion at 30 rage or less. Each variant swaps those three statements for new ones, in Death Wish's place in the
# priority list. Lines are a priority list: Death Wish before Recklessness, so Recklessness's 15 seconds fall inside
# Death Wish's 30 when both go up together.
cd_dw   <- "  cast death_wish if multiple_cd_usages(target_spell_id=death_wish, offset=0ms, align_cd_end=true)"
cd_reck <- c("  cast recklessness", '      if action_group_used("Recklessness ON/OFF")',
             "      and multiple_cd_usages(target_spell_id=recklessness, offset=0ms, align_cd_end=true)")
cd_pot  <- "  cast other.resource_potion if not $resource_potion_rage or current_rage <= 30"
apl_block <- function(apl, old) {   # where a run of lines is, once
  i <- which(vapply(seq_len(length(apl) - length(old) + 1), function(k) identical(apl[k:(k + length(old) - 1)], old), TRUE))
  if (length(i) != 1) stop("rotation lines not found once: ", old[1], call. = FALSE)
  i:(i + length(old) - 1)
}
# dw, reck: the new Death Wish and Recklessness lines ("" = never cast). pot: the new potion line ("" = never drink),
# or NULL to keep the gear sim's (drink at 30 rage or less, where it is in the list). A new potion line goes first.
cd_apl <- function(dw = cd_dw, reck = "", pot = NULL) {
  a <- rot_apl
  a[apl_block(a, cd_reck)] <- NA
  if (!is.null(pot)) a[apl_block(a, cd_pot)] <- NA
  i <- apl_block(a, cd_dw)
  new <- c(if (!is.null(pot)) pot, dw, reck)
  a <- append(a[-i], new[nzchar(new)], after = i - 1)
  a[!is.na(a)]
}
dw_pull <- "  cast death_wish";        dw_exec <- "  cast death_wish if is_execute_phase(e20)"
rk_pull <- "  cast recklessness";      rk_exec <- "  cast recklessness if is_execute_phase(e20)"
rk_after <- "  cast recklessness if current_time >= 30s"   # as soon as a Death Wish cast at the pull runs out

cd_variants <- function() {
  v <- function(test, variant, apl, ref = FALSE, duration = NULL)
    list(test = test, variant = variant, reference = ref, apl = apl, debuffs = raid_defaults$debuffs, duration = duration)
  list(
    v("cooldowns", "no Death Wish, no Recklessness", cd_apl(dw = ""), ref = TRUE),
    v("cooldowns", "Death Wish in the last 30 s (current)", rot_apl),
    v("cooldowns", "Death Wish at the pull", cd_apl(dw_pull)),
    v("cooldowns", "Death Wish in execute", cd_apl(dw_exec)),
    v("cooldowns", "Recklessness at the pull", cd_apl("", rk_pull)),
    v("cooldowns", "Recklessness in execute", cd_apl("", rk_exec)),
    v("cooldowns", "apart: Death Wish at the pull, Recklessness after it", cd_apl(dw_pull, rk_after)),
    v("cooldowns", "apart: Death Wish at the pull, Recklessness in execute", cd_apl(dw_pull, rk_exec)),
    v("cooldowns", "apart: Recklessness at the pull, Death Wish in execute", cd_apl(dw_exec, rk_pull)),
    v("cooldowns", "together at the pull", cd_apl(dw_pull, rk_pull)),
    v("cooldowns", "together in execute", cd_apl(dw_exec, rk_exec)),
    # When to drink Mighty Rage Potion, with Death Wish and Recklessness together in execute (potion_exec) or at the
    # pull (potion_pull). The potion's cooldown is 2 minutes, so it can go twice in a 3-minute fight. "Kept back":
    # drunk for rage early only while a second one will be ready again by the execute phase (about 36 s from the end).
    v("potion_exec", "no potion", cd_apl(dw_exec, rk_exec, "")),
    v("potion_exec", "at 30 rage or less (current)", cd_apl(dw_exec, rk_exec), ref = TRUE),
    v("potion_exec", "at 30 rage or less, the second kept for the cooldowns",
      cd_apl(dw_exec, rk_exec, pot_with("or current_rage <= 30 and remaining_time >= 160s"))),
    v("potion_exec", "at the pull, then with the cooldowns",
      cd_apl(dw_exec, rk_exec, pot_with("or current_time < 3s"))),
    v("potion_exec", "with the cooldowns only", cd_apl(dw_exec, rk_exec, pot_with())),
    v("potion_exec", "in execute only, at 30 rage or less",
      cd_apl(dw_exec, rk_exec, "  cast other.resource_potion if is_execute_phase(e20) and current_rage <= 30")),
    v("potion_pull", "no potion", cd_apl(dw_pull, rk_pull, "")),
    v("potion_pull", "at 30 rage or less (current)", cd_apl(dw_pull, rk_pull), ref = TRUE),
    v("potion_pull", "with the cooldowns, then at 30 rage or less",
      cd_apl(dw_pull, rk_pull, pot_with("or current_rage <= 30"))),
    v("potion_pull", "with the cooldowns, then in execute",
      cd_apl(dw_pull, rk_pull, pot_with("or is_execute_phase(e20)"))),
    # One potion a fight, with Death Wish and Recklessness together in execute: in the usual 3-minute fight when you
    # drink only one (potion_one), and in a 100-second fight, where the potion's 2-minute cooldown lets only one go
    # (potion_short). Early: at 30 rage or less in the first minute, so a second can't follow.
    v("potion_one", "no potion", cd_apl(dw_exec, rk_exec, ""), ref = TRUE),
    v("potion_one", "early, at 30 rage or less", cd_apl(dw_exec, rk_exec, pot_early)),
    v("potion_one", "with the cooldowns", cd_apl(dw_exec, rk_exec, pot_with())),
    v("potion_short", "no potion", cd_apl(dw_exec, rk_exec, ""), ref = TRUE, duration = 100),
    v("potion_short", "early, at 30 rage or less", cd_apl(dw_exec, rk_exec, pot_early), duration = 100),
    v("potion_short", "with the cooldowns", cd_apl(dw_exec, rk_exec, pot_with()), duration = 100))
}
pot_early <- "  cast other.resource_potion if current_rage <= 30 and current_time < 60s"
# Drink the potion while Death Wish is up, or when `or` says
pot_with <- function(or = "") trimws(paste("  cast other.resource_potion if aura(death_wish).is_active", or), "right")

# Run every variant (cached) and return list(results, sources, version):
#   results  one row per variant: dps, its standard deviation and standard error, casts per fight of the weaved
#            abilities, and dps_vs_reference / pct_vs_reference against the test's reference
#   sources  damage per second by source for each variant (see raid_sources)
#   raw      each variant's full result (actions, rage, ...), named "test | variant"
rotation_results <- function(vs = rot_variants(), iterations = raid_defaults$iterations, seed = raid_defaults$seed) {
  key <- vapply(vs, function(x) stable_hash(if (is.null(x$duration)) list(x$apl, x$debuffs) else list(x$apl, x$debuffs, x$duration)), "")
  u <- which(!duplicated(key))
  # The rotation files live in a temporary folder: the request carries the parsed rotation, not the file's path,
  # so the cache doesn't depend on where they were written.
  dir <- tempfile("rotation"); dir.create(dir); on.exit(unlink(dir, recursive = TRUE))
  jobs <- stats::setNames(lapply(u, function(i) {
    f <- file.path(dir, paste0(key[i], ".apl.siml")); writeLines(vs[[i]]$apl, f)
    c(list(apl = f, debuffs = vs[[i]]$debuffs, iterations = iterations, seed = seed), if (!is.null(vs[[i]]$duration)) list(duration = vs[[i]]$duration))
  }), paste0("rot_", substr(key[u], 1, 12), "_i", iterations, "_s", seed))
  res <- raid_wowsims_many(jobs)
  res <- stats::setNames(res, key[u])[key]

  casts <- function(r, nm) if (is.null(r)) NA_real_ else sum(r$actions$casts[r$actions$name %in% nm])
  # wowsims_exec keeps spell and "other" ids only, so an item's action has no id or name. The raid warrior's only
  # item used from the rotation is the potion (no on-use trinkets or engineering items), so that row is the potion.
  casts_potion <- function(r) if (is.null(r)) NA_real_ else sum(r$actions$casts[is.na(r$actions$id)])
  results <- purrr::map2_dfr(vs, res, function(x, r) tibble::tibble(
    test = x$test, variant = x$variant, reference = x$reference,
    dps = if (is.null(r)) NA_real_ else r$dps[["mean"]],
    dps_stdev = if (is.null(r)) NA_real_ else r$dps[["sd"]],
    error_of_mean = if (is.null(r)) NA_real_ else r$dps[["sd"]] / sqrt(r$iterations),
    casts_overpower = casts(r, "Overpower"), casts_rend = casts(r, "Rend"), casts_hamstring = casts(r, "Hamstring"),
    casts_sunder_armor = casts(r, "Sunder Armor"), casts_execute = casts(r, "Execute"),
    casts_heroic_strike = casts(r, c("Heroic Strike", "Heroic Strike (rank 8)")),
    casts_death_wish = casts(r, "Death Wish"), casts_recklessness = casts(r, c("Recklessness", "1719")),
    casts_potion = casts_potion(r)))
  results <- results %>% dplyr::group_by(test) %>%
    dplyr::mutate(dps_vs_reference = dps - dps[reference], pct_vs_reference = dps / dps[reference] - 1) %>% dplyr::ungroup()
  sources <- purrr::map2_dfr(vs, res, function(x, r)
    if (!is.null(r)) dplyr::mutate(r$sources, test = x$test, variant = x$variant, .before = 1))
  done <- Filter(Negate(is.null), res)
  list(results = results, sources = sources,
       raw = stats::setNames(res, paste(vapply(vs, `[[`, "", "test"), vapply(vs, `[[`, "", "variant"), sep = " | ")),
       version = if (length(done)) done[[1]]$version else wowsims_ensure())
}
