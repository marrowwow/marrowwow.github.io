# The Abilities chapter's Overpower numbers, for the raid warrior (data/wowsims.R, "The raid warrior").
#
#   overpower_dpr(rr)       damage per rage of Overpower and the abilities it competes with, from the Rotation
#                           chapter's suite (rotation_results(), passed in as `rr`)
#   overpower_limits(rr)    what each extra 5 rage of swap limit buys: the extra Overpowers and the extra rage lost
#   overpower_expertise()   the raid warrior with 0% to 7% expertise, with and without Overpower weaving
source("data/rotation.R")

op_stance_names <- c("Battle Stance", "Berserker Stance")
# Rage thrown away on stance swaps in one fight (what's above 25 when you swap)
op_stance_loss <- function(r) -sum(r$rage$rage[r$rage$name %in% op_stance_names])
op_action <- function(r, nm, hand = NULL) {
  a <- r$actions[r$actions$name %in% nm & (is.null(hand) | r$actions$hand %in% hand), ]
  c(casts = sum(a$casts), damage = sum(a$damage), dodges = sum(a$dodges))
}
op_rage <- function(r, nm) -sum(r$rage$rage[r$rage$name %in% nm])

# Damage per rage, in the current rotation. Each ability's damage over the rage it spent (after refunds). Overpower
# and Rend are also counted with the rage their stance swaps throw away: what's lost with them against without them.
# Heroic Strike goes off in place of a main-hand swing, and that swing's damage and rage are lost (wowsims gives rage
# only to plain swings), so it's also counted net of them.
overpower_dpr <- function(rr) {
  b <- rr$raw[["baseline | current rotation"]]
  no_op <- rr$raw[["overpower | no Overpower"]]; no_rend <- rr$raw[["rend | no Rend"]]
  hs_names <- c("Heroic Strike", "Heroic Strike (rank 8)")
  mh <- op_action(b, "Melee", "MH"); hs <- op_action(b, hs_names)
  mh_rage <- sum(b$rage$rage[b$rage$name == "Melee" & b$rage$hand %in% "MH"]) / mh[["casts"]]
  mh_dmg <- mh[["damage"]] / mh[["casts"]]
  dpr <- function(nm) op_action(b, nm)[["damage"]] / op_rage(b, nm)
  op <- op_action(b, "Overpower"); rend <- op_action(b, "Rend")
  tibble::tribble(
    ~ability,                                     ~kind,      ~dpr,
    "Overpower, its own 5 rage",                  "on paper", dpr("Overpower"),
    "Overpower, with the rage the swaps lose",    "real",     op[["damage"]] / (op_rage(b, "Overpower") + op_stance_loss(b) - op_stance_loss(no_op)),
    "Execute",                                    "real",     dpr("Execute"),
    "Rend, with the rage the swaps lose",         "real",     rend[["damage"]] / (op_rage(b, "Rend") + op_stance_loss(b) - op_stance_loss(no_rend)),
    "Whirlwind",                                  "real",     dpr("Whirlwind"),
    "Bloodthirst",                                "real",     dpr("Bloodthirst"),
    "Heroic Strike, its own rage",                "on paper", dpr(hs_names),
    "Heroic Strike, less the swing it replaces",  "real",     (hs[["damage"]] / hs[["casts"]] - mh_dmg) / (op_rage(b, hs_names) / hs[["casts"]] + mh_rage)
  ) %>% dplyr::mutate(
    per_cast = c(op[["damage"]] / op[["casts"]], NA, NA, NA, NA, NA, hs[["damage"]] / hs[["casts"]], hs[["damage"]] / hs[["casts"]] - mh_dmg))
}

# The swap limits the Rotation chapter tested, one row each: Overpowers per fight, damage per Overpower, and rage thrown
# away on swaps against no Overpower at all. `step_dpr` is what each step up in the limit buys: the damage of the
# extra Overpowers over their rage and the extra rage lost.
overpower_limits <- function(rr) {
  no_op <- rr$raw[["overpower | no Overpower"]]
  vs <- grep("^overpower \\| swap at", names(rr$raw), value = TRUE)
  out <- purrr::map_dfr(vs, function(v) {
    r <- rr$raw[[v]]; o <- op_action(r, "Overpower")
    tibble::tibble(limit = as.numeric(sub(".*<= ([0-9]+) rage", "\\1", v)), casts = o[["casts"]],
                   per_cast = o[["damage"]] / o[["casts"]], op_rage = op_rage(r, "Overpower"),
                   lost = op_stance_loss(r) - op_stance_loss(no_op), dps = r$dps[["mean"]])
  }) %>% dplyr::arrange(limit)
  out %>% dplyr::mutate(step_dpr = (casts * per_cast - dplyr::lag(casts * per_cast)) /
                          (op_rage + lost - dplyr::lag(op_rage + lost)))
}

# Expertise rating per 1% expertise on the raid warrior's sheet
op_expertise_rating <- function() {
  e0 <- raid_sheet()$pseudo$PseudoStatExpertisePercent %||% 0
  e1 <- raid_sheet(list(bonus_stats = c(expertise_rating = 100)))$pseudo$PseudoStatExpertisePercent
  100 / (e1 - e0)
}

# The raid warrior with `levels` of expertise (shares: 0.01 is 1%), with the current rotation and with Overpower
# weaving switched off. Returns one row per level and rotation: DPS, its standard error, Overpowers and dodges per
# fight.
overpower_expertise <- function(levels = seq(0, 0.07, by = 0.005), iterations = raid_defaults$iterations,
                                seed = raid_defaults$seed) {
  rpp <- op_expertise_rating()
  dir <- tempfile("overpower"); dir.create(dir); on.exit(unlink(dir, recursive = TRUE))
  apls <- c(weave = file.path(dir, "weave.apl.siml"), none = file.path(dir, "none.apl.siml"))
  writeLines(rot_apl, apls[["weave"]]); writeLines(apl_off(rot_apl, op_group), apls[["none"]])
  grid <- tidyr::expand_grid(rotation = names(apls), expertise = levels)
  jobs <- stats::setNames(purrr::pmap(grid, function(rotation, expertise) list(
    apl = apls[[rotation]], bonus_stats = c(expertise_rating = round(expertise * 100 * rpp, 2)),
    iterations = iterations, seed = seed)),
    sprintf("op_exp_%s_%.3f_i%d_s%d", grid$rotation, grid$expertise, iterations, seed))
  res <- raid_wowsims_many(jobs)
  done <- Filter(Negate(is.null), res)
  out <- dplyr::bind_cols(grid, purrr::map_dfr(res, function(r) {
    if (is.null(r)) return(tibble::tibble(dps = NA_real_, err = NA_real_, overpowers = NA_real_, dodges = NA_real_))
    tibble::tibble(dps = r$dps[["mean"]], err = r$dps[["sd"]] / sqrt(r$iterations),
                   overpowers = op_action(r, "Overpower")[["casts"]], dodges = sum(r$actions$dodges))
  }))
  attr(out, "version") <- if (length(done)) done[[1]]$version else wowsims_ensure()
  attr(out, "rating_per_pct") <- rpp
  out
}
