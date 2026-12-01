# The Abilities chapter's Sunder Armor runs, for the raid warrior (data/wowsims.R, "The raid warrior").
#
# What each stack is worth: the raid's other armor debuffs (Faerie Fire, Curse of Recklessness) stay on the boss, its
# own Sunder Armor and Expose Armor come off, and the warrior never casts Sunder. Each stack is then simmed as 450
# less armor on the boss. That's what a stack does (wowsims' Sunder Armor is A_MOD_ARMOR_NO_MODS, -450 a stack), and
# it measures the armor alone, without the global cooldowns and rage it takes to put it there. Expose Armor (the
# rogue's, at 5 combo points) is simmed the same way, as the raid's debuff.
#
# How fast the stacks go up is worked out exactly rather than simmed: each Sunder lands with a fixed chance, so the
# number that have landed after n tries is binomial (see sunder_ramp()).
source("data/rotation.R")

sunder_armor_per_stack <- 450
sunder_boss_armor <- 3731   # the gear sim's boss (raid_defaults$encounter_target)

# The boss with `armor` armor, in raid_defaults' encounter terms
boss_with_armor <- function(armor) {
  t <- raid_defaults$encounter_target
  t[grepl("^stats\\(", t)] <- sprintf("stats(attack_power=320, block_value=54, armor=%d, health=1428900)", as.integer(armor))
  t
}

# Run the per-stack sims (0 to 5 stacks) and Expose Armor. Returns list(stacks, expose, version): `stacks` has one
# row per number of stacks (the boss's armor before Faerie Fire and the Curse, DPS and its standard error), `expose`
# the same for Expose Armor instead.
sunder_results <- function(iterations = raid_defaults$iterations, seed = raid_defaults$seed) {
  apl <- apl_off(rot_apl, sunder)   # never cast Sunder Armor
  dir <- tempfile("sunder"); dir.create(dir); on.exit(unlink(dir, recursive = TRUE))
  f <- file.path(dir, "no_sunder.apl.siml"); writeLines(apl, f)
  base <- list(apl = f, debuffs = no_armor, iterations = iterations, seed = seed)
  stacks <- 0:5
  jobs <- c(
    stats::setNames(lapply(stacks, function(k) utils::modifyList(base, list(
      encounter_target = boss_with_armor(sunder_boss_armor - sunder_armor_per_stack * k)))),
      sprintf("sunder_stacks%d_i%d_s%d", stacks, iterations, seed)),
    stats::setNames(list(utils::modifyList(base, list(debuffs = paste(no_armor, "expose_armor", sep = ", ")))),
                    sprintf("sunder_expose_i%d_s%d", iterations, seed)))
  res <- raid_wowsims_many(jobs)
  row <- function(r) tibble::tibble(dps = if (is.null(r)) NA_real_ else r$dps[["mean"]],
                                    err = if (is.null(r)) NA_real_ else r$dps[["sd"]] / sqrt(r$iterations))
  done <- Filter(Negate(is.null), res)
  list(stacks = dplyr::bind_cols(tibble::tibble(stacks = stacks, armor = sunder_boss_armor - sunder_armor_per_stack * stacks),
                                 purrr::map_dfr(res[seq_along(stacks)], row)),
       expose = row(res[[length(res)]]),
       version = if (length(done)) done[[1]]$version else wowsims_ensure())
}

# The chance a Sunder Armor lands, from behind the boss: it can miss or be dodged, but not parried (wowsims'
# OutcomeMeleeSpecialHit). Against a level 63 boss a yellow attack misses 8% of the time, less your hit, and the boss
# dodges 6.5%, less your expertise.
sunder_land <- function(hit = 0.08, expertise = 0) 1 - max(0.08 - hit, 0) - max(0.065 - expertise, 0)

# How the stacks go up when `warriors` warriors all press Sunder Armor on every global cooldown (1.5 s) from the pull,
# each landing with chance `p`. The n-th round of Sunders goes out at (n - 1) x 1.5 s; after it, n x warriors have been
# tried, and the number that landed is binomial. Returns one row per round and number of stacks (0 to 5, where 5 means
# 5 or more): `time` is when the round goes out, and the stacks hold until the next round.
sunder_ramp <- function(warriors, p, rounds = 12, gcd = 1.5) {
  purrr::map_dfr(seq_len(rounds), function(n) {
    pr <- stats::dbinom(0:4, n * warriors, p)
    tibble::tibble(warriors = warriors, round = n, time = (n - 1) * gcd, stacks = 0:5, prob = c(pr, 1 - sum(pr)))
  })
}

# The damage a ramp costs, as a share of a fight of `fight` seconds at full stacks: before the first round there are no
# stacks, and between rounds the expected damage at the stacks so far (`dps_by_stack`, for 0 to 5 stacks).
sunder_ramp_cost <- function(ramp, dps_by_stack, fight = 180, gcd = 1.5) {
  by_round <- ramp %>% dplyr::group_by(round) %>%
    dplyr::summarise(dps = sum(prob * dps_by_stack[stacks + 1]), .groups = "drop")
  lost <- sum((dps_by_stack[6] - by_round$dps) * gcd)   # each round's stacks hold for one global cooldown
  lost / (fight * dps_by_stack[6])
}
