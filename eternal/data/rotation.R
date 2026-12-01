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

# Run every variant (cached) and return list(results, sources, version):
#   results  one row per variant: dps, its standard deviation and standard error, casts per fight of the weaved
#            abilities, and dps_vs_reference / pct_vs_reference against the test's reference
#   sources  damage per second by source for each variant (see raid_sources)
#   raw      each variant's full result (actions, rage, ...), named "test | variant"
rotation_results <- function(iterations = raid_defaults$iterations, seed = raid_defaults$seed) {
  vs <- rot_variants()
  key <- vapply(vs, function(x) rlang::hash(list(x$apl, x$debuffs)), "")
  u <- which(!duplicated(key))
  # The rotation files live in a temporary folder: the request carries the parsed rotation, not the file's path,
  # so the cache doesn't depend on where they were written.
  dir <- tempfile("rotation"); dir.create(dir); on.exit(unlink(dir, recursive = TRUE))
  jobs <- stats::setNames(lapply(u, function(i) {
    f <- file.path(dir, paste0(key[i], ".apl.siml")); writeLines(vs[[i]]$apl, f)
    list(apl = f, debuffs = vs[[i]]$debuffs, iterations = iterations, seed = seed)
  }), paste0("rot_", substr(key[u], 1, 12), "_i", iterations, "_s", seed))
  res <- raid_wowsims_many(jobs)
  res <- stats::setNames(res, key[u])[key]

  casts <- function(r, nm) if (is.null(r)) NA_real_ else sum(r$actions$casts[r$actions$name %in% nm])
  results <- purrr::map2_dfr(vs, res, function(x, r) tibble::tibble(
    test = x$test, variant = x$variant, reference = x$reference,
    dps = if (is.null(r)) NA_real_ else r$dps[["mean"]],
    dps_stdev = if (is.null(r)) NA_real_ else r$dps[["sd"]],
    error_of_mean = if (is.null(r)) NA_real_ else r$dps[["sd"]] / sqrt(r$iterations),
    casts_overpower = casts(r, "Overpower"), casts_rend = casts(r, "Rend"), casts_hamstring = casts(r, "Hamstring"),
    casts_sunder_armor = casts(r, "Sunder Armor"), casts_execute = casts(r, "Execute"),
    casts_heroic_strike = casts(r, c("Heroic Strike", "Heroic Strike (rank 8)"))))
  results <- results %>% dplyr::group_by(test) %>%
    dplyr::mutate(dps_vs_reference = dps - dps[reference], pct_vs_reference = dps / dps[reference] - 1) %>% dplyr::ungroup()
  sources <- purrr::map2_dfr(vs, res, function(x, r)
    if (!is.null(r)) dplyr::mutate(r$sources, test = x$test, variant = x$variant, .before = 1))
  done <- Filter(Negate(is.null), res)
  list(results = results, sources = sources,
       raw = stats::setNames(res, paste(vapply(vs, `[[`, "", "test"), vapply(vs, `[[`, "", "variant"), sep = " | ")),
       version = if (length(done)) done[[1]]$version else wowsims_ensure())
}
