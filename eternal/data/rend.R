# The Abilities chapter's Rend runs, for the raid warrior (data/wowsims.R, "The raid warrior"): Rend weaving on and
# off (the Rotation chapter's "Rend Weave ON/OFF" group), in two experiments.
#
#   rend_armor()   with the raid's armor debuffs, and with none of them (no Sunder Armor, Expose Armor, Faerie Fire or
#                  Curse of Recklessness), and the warrior never casting Sunder: Rend's ticks ignore armor, so its share
#                  should grow when everything else hits harder armor
#   rend_ap()      with 0 to 1000 more attack power: Rend's ticks are 21 + 2% of attack power, against Classic's flat
#                  damage
source("data/rotation.R")

rend_debuffs_none <- "gift_of_arthas"   # none of the armor debuffs

# Rend on and off for each setup in `setups` (a named list of raid setup fields), same seed throughout. Returns one row
# per setup and rotation: DPS, its standard error, and Rend's damage per second.
rend_runs <- function(setups, tag, iterations = raid_defaults$iterations, seed = raid_defaults$seed) {
  dir <- tempfile("rend"); dir.create(dir); on.exit(unlink(dir, recursive = TRUE))
  apls <- c(on = file.path(dir, "on.apl.siml"), off = file.path(dir, "off.apl.siml"))
  writeLines(rot_apl, apls[["on"]]); writeLines(apl_off(rot_apl, rend_grp), apls[["off"]])
  grid <- tidyr::expand_grid(setup = names(setups), rend = names(apls))
  jobs <- stats::setNames(purrr::pmap(grid, function(setup, rend) {
    s <- setups[[setup]]
    apl <- readLines(apls[[rend]])
    if (isTRUE(s$no_sunder)) { apl <- apl_off(apl, sunder); f <- tempfile(tmpdir = dir, fileext = ".apl.siml"); writeLines(apl, f) }
    else f <- apls[[rend]]
    utils::modifyList(s[setdiff(names(s), "no_sunder")], list(apl = f, iterations = iterations, seed = seed))
  }), sprintf("rend_%s_%s_%s_i%d_s%d", tag, grid$setup, grid$rend, iterations, seed))
  res <- raid_wowsims_many(jobs)
  done <- Filter(Negate(is.null), res)
  out <- dplyr::bind_cols(grid, purrr::map_dfr(res, function(r) {
    if (is.null(r)) return(tibble::tibble(dps = NA_real_, err = NA_real_, rend_dps = NA_real_))
    tibble::tibble(dps = r$dps[["mean"]], err = r$dps[["sd"]] / sqrt(r$iterations),
                   rend_dps = sum(r$sources$dps[r$sources$source == "Rend"]))
  }))
  attr(out, "version") <- if (length(done)) done[[1]]$version else wowsims_ensure()
  out
}

rend_armor <- function(...) rend_runs(list(
  raid = list(),
  none = list(debuffs = rend_debuffs_none, no_sunder = TRUE)), "armor", ...)

rend_ap <- function(extra = c(0, 250, 500, 750, 1000), ...) rend_runs(
  stats::setNames(lapply(extra, function(x) if (x) list(bonus_stats = c(attack_power = x)) else list()), extra), "ap", ...)
