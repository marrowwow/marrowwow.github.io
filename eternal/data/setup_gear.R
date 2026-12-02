# The How Damage Scales chapter's model, used by the later chapters (see data/book_setup.R): the gear phases, the
# talent profiles, the rage each game gives, and the rage blocks (ladder()), the average-value model of one second of
# fighting. Needs book_use("rage") first.
source("data/sim_cache.R")  # saved simulation results (only re-run when the simulation or its inputs change)
source("data/wowsims.R")    # wowsims, for today's game: the book's warrior run fight by fight (see SIMS.md)
source("data/flurry.R")     # how much Flurry speeds up your swings, used in the rage blocks below

# Gear at each phase, used by the rest of the book: main-hand weapon DPS (phase 3 is the midpoint of phases 2 and
# 4), plus our rough guesses for attack power and crit on the character sheet.
phases <- tibble(phase = c("Pre-BiS", "Phase 1", "Phase 2", "Phase 3", "Phase 4"),
                 dps   = c(42, 51, 58, (58 + 73) / 2, 73)) %>%
  mutate(phase = factor(phase, levels = phase))
gear <- phases %>% mutate(ap = c(1000, 1150, 1300, 1400, 1500), crit = c(0.20, 0.25, 0.28, 0.30, 0.32))

# In this chapter gear is one number, the main-hand weapon's DPS. Attack power rises along the straight line through
# our phase guesses, and crit stays at the phase 2 guess, so that only the damage of your hits changes.
ap_fit     <- lm(ap ~ dps, data = gear)
ap_for     <- function(dps) unname(predict(ap_fit, tibble(dps = dps)))
crit_fixed <- gear$crit[gear$phase == "Phase 2"]
C60        <- conv(60)
games      <- c("Classic", "Forever")
game_colours <- c(Classic = "grey45", Forever = "#8f5a2a")
profile  <- function(game) modifyList(sim_defaults, if (game == "Classic") classic_talents else forever_talents)
gear_p   <- function(game, dps) modifyList(profile(game), list(ap = ap_for(dps), crit = crit_fixed))
rage_fns <- list(Classic = function(hand, dmg, speed) classic_k * dmg / C60,
                 Forever = function(hand, dmg, speed) sample(forever_draws[[hand]], 1) * speed)
p2_dps   <- phases$dps[phases$phase == "Phase 2"]

# The rage blocks: an average-value model of one second of fighting. Where rage comes from, and what each block of
# it buys, in the order the rotation spends it (Bloodthirst, Whirlwind, then Heroic Strike).
# Whirlwinds a minute: about 5 with a 10-second cooldown behind Bloodthirst, and about 6.5 with Improved Whirlwind's 8
# (from the fight simulator).
ww_per_min <- c(Classic = 5, Forever = 6.5)
ladder <- function(game, dps, ap = ap_for(dps), crit = crit_fixed, ww_pm = ww_per_min[[game]], tal = list()) {
  p <- modifyList(profile(game), c(list(ap = ap, crit = crit), tal))   # `tal` overrides talents, e.g. no_dws below
  cr     <- p$crit - p$crit_suppression
  spd    <- c(MH = p$mh_speed, OH = p$oh_speed)
  hand_m <- c(MH = 1, OH = 0.5 * p$oh_dmg_mult)
  miss   <- c(MH = p$miss, OH = p$miss - p$oh_hit_bonus)
  land   <- 1 - miss - p$dodge
  cr_w   <- pmin(land - p$glance, cr)                                                # white crit stops where the table is full
  hit    <- (dps + ap / 14) * spd * p$armor * hand_m                                 # one normal hit
  swing  <- hit * (p$glance * p$glance_dmg + cr_w * 2 + (land - p$glance - cr_w))   # an average swing, misses included
  yl     <- 1 - p$yellow_miss - p$dodge
  yellow <- yl * (1 + cr * (p$crit_mult_yellow - 1))                                 # an average yellow attack, per normal hit
  swings <- flurry_stats(cr_w[["MH"]], p$flurry_haste, yellow_cps = 1 / p$bt_cd + ww_pm / 60,
                         crit_yellow = cr * yl)$swing_mult / spd * p$extra_haste     # swings per second, with Flurry and haste
  # Forever: rate x speed on every landed swing, and a crit gives `crit_rage_mult` times that
  rage_swing <- (if (game == "Forever") c(MH = forever_mh, OH = forever_oh * p$oh_rage_mult) * spd * (land + (p$crit_rage_mult - 1) * cr_w)
                 else classic_k / C60 * (swing + p$dodge_rage * p$dodge * hit)) + p$ubw_chance * land
  bt_rage <- p$bt_cost * (1 - p$refund * (1 - yl))                                   # after refunds on misses
  hs_rage <- p$hs_cost * (1 - p$refund * (1 - yl)) + rage_swing[["MH"]] -          # plus the rage of the swing it replaces,
    (if (isTRUE(p$ubw_hs)) p$ubw_chance * yl else 0)                                 # less the Unbridled Wrath it rolls itself (Forever)
  ww_hit  <- function(h) (dps * spd[[h]] + ap / 14 * p$wpn_norm) * p$armor * hand_m[[h]]
  blocks <- tibble(
    ability = factor(c("Bloodthirst", "Whirlwind", "Heroic Strike"), levels = c("Bloodthirst", "Whirlwind", "Heroic Strike")),
    width = c(bt_rage / p$bt_cd, p$ww_cost * ww_pm / 60, hs_rage * swings[["MH"]]),
    dpr   = c(yellow * (p$bt_ap * ap + p$bt_flat) * p$armor / bt_rage,
              yellow * (ww_hit("MH") + if (p$ww_offhand) ww_hit("OH") else 0) * p$ww_dmg_mult / p$ww_cost,
              (yellow * (hit[["MH"]] + p$hs_bonus * p$armor) - swing[["MH"]]) / hs_rage)) %>%
    mutate(end = cumsum(width), start = end - width)
  # where the rage per second comes from
  ubw <- p$ubw_chance * land * swings
  dodge <- if (game == "Classic") classic_k / C60 * p$dodge_rage * p$dodge * hit * swings else c(MH = 0, OH = 0)
  # Reckless Swings: all its charges are used well within its 8 seconds, so it's a steady income
  rs <- p$rs_rage * p$rs_charges / p$rs_cd
  sources <- c(`Main hand` = (rage_swing * swings)[["MH"]] - ubw[["MH"]] - dodge[["MH"]],
               `Off hand` = (rage_swing * swings)[["OH"]] - ubw[["OH"]] - dodge[["OH"]],
               `Unbridled Wrath` = sum(ubw), `Dodged swings` = sum(dodge), `Anger Management` = p$anger_rps,
               `Reckless Swings` = rs)
  list(income = sum(rage_swing * swings) + p$anger_rps + rs, white = sum(swing * swings), blocks = blocks,
       hs_rage = hs_rage, hs_gain = yellow * (hit[["MH"]] + p$hs_bonus * p$armor) - swing[["MH"]], sources = sources)
}
filled     <- function(blocks, R) sum(pmax(pmin(R, blocks$end) - blocks$start, 0) * blocks$dpr)
ladder_dps <- function(l, R = l$income) l$white + filled(l$blocks, R)
