# The Abilities chapter's fight setups and its fights in our simulator, used by How the Rules Changed too (see
# data/book_setup.R). Needs book_use("rage", "gear") first (`gear`, `profile()`, `C60`, `forever_draws`).
n_fights <- 500   # simulated fights for each game and phase

# `gear` (weapon DPS, attack power and crit at each phase) comes from the Scaling chapter.
phase_p <- function(game, ph) {
  g <- gear[gear$phase == ph, ]
  modifyList(profile(game), list(ap = g$ap, crit = g$crit))   # sheet crit; the simulator takes off the boss suppression
}
rage_models <- list(Classic = function(hand, dmg, speed) classic_k * dmg / C60,
                    Forever = function(hand, dmg, speed) sample(forever_draws[[hand]], 1) * speed)

# Both games across the phases in our simulator. The Abilities chapter shows Classic from it (Forever is from wowsims);
# How the Rules Changed compares today's build with the 1 Oct one on it.
ability_sims_r <- cached_sim("abilities_fights", deps = list(classic_k, gear, forever_draws, C60, n_fights, sim_defaults, forever_talents, classic_talents), {
set.seed(36)
expand_grid(game = c("Classic", "Forever"), phase = gear$phase) %>%
  mutate(res = map2(game, phase, function(g, ph) {
    p <- phase_p(g, ph)
    map_dfr(seq_len(n_fights), function(i) simulate_fight(rage_models[[g]], gear$dps[gear$phase == ph], p))
  })) %>% unnest(res) %>%
  mutate(phase = factor(phase, levels = levels(phases$phase)))
})
