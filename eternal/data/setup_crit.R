# The Rage on Crit chapter's grid, used by How the Rules Changed too (see data/book_setup.R): every set of rage rules at
# every attack power, crit and hit (our simulator for Classic and the older Forever rules, wowsims for today's game),
# the three gear points, and the helpers that read the grid. Needs book_use("rage", "gear") first.
library(parallel)

C60 <- conv(60)
crit_wpn <- 58   # the phase 2-like weapon from the How Damage Scales chapter, held fixed
# The attack table against a level 63 boss with 300 weapon skill, as wowsims has it: 27% white miss for a dual wielder
# and 8% for abilities before hit from gear, 6.5% dodge, 40% glancing blows (a 55% to 75% damage roll in wowsims, 65%
# on average, as in Classic), and the boss takes 4.8% off your crit (sim_defaults$crit_suppression). Windfury Totem is
# always up.
crit_table <- function(hit) list(miss = 0.27 - hit, yellow_miss = max(0.08 - hit, 0),
                                 dodge = 0.065, glance = 0.40, wf = TRUE)
# Each version of the rage rules. Forever versions use the 17/34/0 Forever build as it was from 1 Oct to 2 Nov
# (`forever_oct_talents`: Bloodthirst at 45%, a 100 rage cap, Whirlwind for 22 rage, Flurry 25%); only the off-hand
# rage multiplier (Dual Wield Specialization), the crit multiplier and the Flurry bonus change, so the versions differ
# in their rage and nothing else. `Forever today` is v2 on the 2 Nov build (`forever_talents`: Flurry 30%, Improved
# Whirlwind, Reckless Swings), for the "Since 2 November" section.
#   v0: before 30 Sep 2026 (off hand x2, no crit bonus)
#   v1: the 30 Sep change (crits x1.75, off hand x1)
#   v2: the game since the 1 to 2 Oct hotfixes, as Zirene announced (crits x2, off hand x1.5)
crit_versions <- list(
  `Forever v0`             = list(game = "Forever", p = list(oh_rage_mult = 2, crit_rage_mult = 1)),
  `Off hand x1, no crit bonus` = list(game = "Forever", p = list(oh_rage_mult = 1, crit_rage_mult = 1)),
  `Forever v1`                = list(game = "Forever", p = list(oh_rage_mult = 1, crit_rage_mult = 1.75)),
  `Forever v2`                 = list(game = "Forever", p = list(oh_rage_mult = 1.5, crit_rage_mult = 2)),
  `Classic`                    = list(game = "Classic", p = list()),
  `Crits x2, off hand x2`      = list(game = "Forever", p = list(oh_rage_mult = 2, crit_rage_mult = 2)),
  `Flurry +1`                  = list(game = "Forever", p = list(oh_rage_mult = 1, crit_rage_mult = 1, flurry_rage = 1)),
  `Flurry +2`                  = list(game = "Forever", p = list(oh_rage_mult = 1, crit_rage_mult = 1, flurry_rage = 2)),
  `Flurry +3`                  = list(game = "Forever", p = list(oh_rage_mult = 1, crit_rage_mult = 1, flurry_rage = 3)),
  `Flurry +4`                  = list(game = "Forever", p = list(oh_rage_mult = 1, crit_rage_mult = 1, flurry_rage = 4)),
  `Flurry +5`                  = list(game = "Forever", p = list(oh_rage_mult = 1, crit_rage_mult = 1, flurry_rage = 5)),
  `Forever today`              = list(game = "Forever", p = list(), now = TRUE)
)
# Gear: every combination of attack power, crit (character sheet) and hit from gear. Forever's rage doesn't use
# damage, so the design options only run at 2000 attack power; the three main versions run everywhere, to show it.
full_ap  <- c("Forever v0", "Forever v1", "Forever v2", "Classic")
main_models <- full_ap   # the four versions most figures compare
crit_grid <- bind_rows(
  expand_grid(model = full_ap, ap = seq(1000, 3000, 250), crit = seq(0.15, 0.45, 0.05), hit = seq(0, 0.15, 0.025)),
  expand_grid(model = setdiff(names(crit_versions), full_ap), ap = 2000, crit = seq(0.15, 0.45, 0.05), hit = seq(0, 0.15, 0.025))
) %>% mutate(across(c(crit, hit), ~ round(.x, 3)))
# Three gear points, for the closer looks
gear_points <- tribble(~point, ~ap, ~crit, ~hit,
  "Early", 1250, 0.20, 0.05,
  "Mid",   2000, 0.30, 0.075,
  "Late",  2750, 0.40, 0.10)
n_crit <- 60; crit_fight_len <- 600   # fights per gear point, and their length (long, so the opening matters little)
# rage per second Bloodthirst and Whirlwind use when cast on cooldown (the How Damage Scales chapter's rage blocks),
# on the 1 Oct build (Whirlwind every 10 sec, about 5 a minute) and today's (Improved Whirlwind)
bt_ww_need     <- round(ladder("Forever", crit_wpn, ww_pm = ww_per_min[["Classic"]], tal = forever_oct_talents)$blocks$end[2], 1)
bt_ww_need_now <- round(ladder("Forever", crit_wpn)$blocks$end[2], 1)

# ---- The sims ----
# functions go into the key as their code (stable_hash), so where the chapter sits in the merged book doesn't change it
crit_res <- cached_sim("crit_grid", deps = list(crit_grid, crit_versions, crit_table, gear_points, n_crit, crit_fight_len, crit_wpn, classic_k, forever_draws, C60, sim_defaults, forever_talents, forever_oct_talents, classic_talents), {
  cl <- makeCluster(getOption("wowsims.workers", max(1, min(14, detectCores() - 2))))
  on.exit(stopCluster(cl))
  clusterCall(cl, setwd, getwd())
  clusterExport(cl, c("crit_versions", "crit_table", "gear_points", "n_crit", "crit_fight_len", "crit_wpn", "classic_k", "forever_draws", "C60", "full_ap"), envir = environment())
  invisible(clusterEvalQ(cl, { suppressMessages(library(tidyverse)); source("data/fight_sim.R") }))
  rows <- split(crit_grid, seq_len(nrow(crit_grid)))
  bind_rows(parLapplyLB(cl, rows, function(j) {
    v <- crit_versions[[j$model]]
    talents <- if (v$game == "Classic") classic_talents else if (isTRUE(v$now)) forever_talents else forever_oct_talents
    p <- modifyList(modifyList(modifyList(sim_defaults, talents), crit_table(j$hit)),
                    c(list(ap = j$ap, crit = j$crit, fight_len = crit_fight_len), v$p))
    rage_fn <- if (v$game == "Classic") function(hand, dmg, speed) classic_k * dmg / C60
               else function(hand, dmg, speed) sample(forever_draws[[hand]], 1) * speed
    r <- map_dfr(seq_len(n_crit), function(i) { set.seed(900 + i); simulate_fight(rage_fn, crit_wpn, p) })
    gaps <- unlist(lapply(r$hs_t, diff))   # seconds between one Heroic Strike and the next
    # keep every gap only at the three gear points (Forever's options stand in at any attack power)
    keep <- any(abs(gear_points$crit - j$crit) < 1e-9 & abs(gear_points$hit - j$hit) < 1e-9 &
                (gear_points$ap == j$ap | !(j$model %in% full_ap)))
    tibble(j, rps = mean(r$rps), dps = mean(r$total_dps), bt = mean(r$bt_pm), ww = mean(r$ww_pm), hs = mean(r$hs_pm),
           starved = mean(r$starved_share), wasted = mean(r$wasted_pm),
           gap_med = median(gaps), gap_p90 = unname(quantile(gaps, 0.9)), gaps = list(if (keep) gaps else NULL))
  }))
})

# Bored's spreadsheet (75% Crit Rage Mod tab), and our simulator with its assumptions swapped for ours one at a time
sheet_rows <- tribble(~row, ~hit, ~exp, ~crit, ~sheet_rps,
  "No hit, 25% crit",                 0.00, 0.00, 0.25, 6.355,
  "9% hit, 30% crit",                 0.09, 0.00, 0.30, 7.398,
  "12% hit, 6% expertise, 40% crit",  0.12, 0.06, 0.40, 8.727,
  "18% hit, 6% expertise, 45% crit",  0.18, 0.06, 0.45, 9.551)
sheet_steps <- list(
  `Our simulator, the sheet's assumptions, no Heroic Strike` = function(r) list(hs_threshold = 1e6),
  `... with Heroic Strike` = function(r) list(),
  `... Windfury with a 1.5 sec cooldown` = function(r) list(wf_icd = 1.5),
  `... no extra 3% attack speed` = function(r) list(wf_icd = 1.5, extra_haste = 1),
  `... our miss table` = function(r) list(wf_icd = 1.5, extra_haste = 1, miss = 0.27 - r$hit, yellow_miss = max(0.08 - r$hit, 0), dodge = 0.065 - r$exp),
  `... Anger Management` = function(r) list(wf_icd = 1.5, extra_haste = 1, miss = 0.27 - r$hit, yellow_miss = max(0.08 - r$hit, 0), dodge = 0.065 - r$exp, anger_rps = 1 / 3),
  `... a 2.0 speed off hand (our assumptions)` = function(r) list(wf_icd = 1.5, extra_haste = 1, miss = 0.27 - r$hit, yellow_miss = max(0.08 - r$hit, 0), dodge = 0.065 - r$exp, anger_rps = 1 / 3, oh_speed = 2.0)
)
sheet_res <- cached_sim("crit_sheet", deps = list(sheet_rows, sheet_steps, sim_defaults, forever_oct_talents), {
  fixed_rates <- function(hand, dmg, speed) (if (hand == "MH") 3.46 else 1.73) * speed   # the sheet's base rage values
  expand_grid(i = seq_len(nrow(sheet_rows)), step = names(sheet_steps)) %>%
    mutate(rps = map2_dbl(i, step, function(ii, s) {
      r <- sheet_rows[ii, ]
      # the sheet: tooltip misses (27.6% / 8.6% before hit), 6.6% dodge, no crit suppression, Windfury on every
      # attack, 3% attack speed from enchants, a 2.7 speed off hand, no Anger Management
      p <- modifyList(modifyList(sim_defaults, forever_oct_talents),   # the build the spreadsheet models
                      list(miss = 0.276 - r$hit, yellow_miss = max(0.086 - r$hit, 0), dodge = 0.066 - r$exp, crit = r$crit,
                           crit_suppression = 0, anger_rps = 0, wf = TRUE, wf_icd = 0, extra_haste = 1.03, oh_speed = 2.7,
                           oh_rage_mult = 1, crit_rage_mult = 1.75, ap = 1300, fight_len = 600))
      p <- modifyList(p, sheet_steps[[s]](r))
      mean(map_dbl(1:60, function(k) { set.seed(900 + k); simulate_fight(fixed_rates, 58, p)$rps }))
    })) %>% mutate(row = sheet_rows$row[i])
})

# Today's game (the 2 Nov build, `forever_talents`) at every attack power, crit and hit, and the same game without the
# crit bonus. Forever's rage doesn't use damage, so the no-bonus game only runs at 2000 attack power. Classic comes
# from the grid above.
now_versions <- list(
  `Forever`                = list(p = list()),
  `Forever, no crit bonus` = list(p = list(crit_rage_mult = 1))
)
now_grid <- bind_rows(
  expand_grid(model = "Forever", ap = seq(1000, 3000, 250), crit = seq(0.15, 0.45, 0.05), hit = seq(0, 0.15, 0.025)),
  expand_grid(model = "Forever, no crit bonus", ap = 2000, crit = seq(0.15, 0.45, 0.05), hit = seq(0, 0.15, 0.025))
) %>% mutate(across(c(crit, hit), ~ round(.x, 3)))
# Today's Forever in wowsims: every cell of the grid, 30 ten-minute fights each, fight by fight so the Heroic Strike
# waits come from the combat logs. The no-crit-bonus game can't be run in wowsims, so it stays on our simulator.
n_crit_ws <- 30
now_ws_grid <- filter(now_grid, model == "Forever")
# 441 setups take about 3 minutes to calibrate on the character sheet, so they're kept on disk (wowsims_setups_memo)
now_ws_setups <- wowsims_setups_memo("crit_grid_now", list(now_ws_grid, crit_wpn, crit_fight_len), function() {
  setNames(pmap(now_ws_grid, function(model, ap, crit, hit) {
    book_wowsims(crit_wpn, ap, crit, hit, p = list(raid_buffs = "windfury_totem", duration = crit_fight_len))
  }), paste(now_ws_grid$ap, now_ws_grid$crit, now_ws_grid$hit, sep = "|"))
})
now_ws_fights <- wowsims_fights("crit_grid_now", now_ws_setups, n_crit_ws, seed0 = 900)
crit_ws_stamp <- wowsims_stamp(list(version = attr(now_ws_fights, "version")))
crit_res_now_ws <- now_ws_fights %>%
  separate(setup, c("ap", "crit", "hit"), sep = "\\|", convert = TRUE) %>%
  group_by(ap, crit, hit) %>%
  summarise(rps = mean(rps), dps = mean(total_dps), bt = mean(bt_pm), ww = mean(ww_pm), hs = mean(hs_pm),
            starved = mean(starved_share), wasted = NA_real_, gaps = list(unlist(lapply(hs_t, diff))), .groups = "drop") %>%
  mutate(model = "Forever", gap_med = map_dbl(gaps, median), gap_p90 = map_dbl(gaps, ~ unname(quantile(.x, 0.9))),
         keep = pmap_lgl(list(ap, crit, hit), function(a, c, h)
           any(abs(gear_points$crit - c) < 1e-9 & abs(gear_points$hit - h) < 1e-9 & gear_points$ap == a)),
         gaps = map2(gaps, keep, ~ if (.y) .x else NULL)) %>%
  select(-keep)
crit_res_now_nb <- cached_sim("crit_grid_now", deps = list(filter(now_grid, model != "Forever"), now_versions, crit_table, gear_points, n_crit, crit_fight_len, crit_wpn, forever_draws, sim_defaults, forever_talents), {
  cl <- makeCluster(getOption("wowsims.workers", max(1, min(14, detectCores() - 2))))
  on.exit(stopCluster(cl))
  clusterCall(cl, setwd, getwd())
  clusterExport(cl, c("now_versions", "crit_table", "gear_points", "n_crit", "crit_fight_len", "crit_wpn", "forever_draws"), envir = environment())
  invisible(clusterEvalQ(cl, { suppressMessages(library(tidyverse)); source("data/fight_sim.R") }))
  rows <- split(filter(now_grid, model != "Forever"), seq_len(sum(now_grid$model != "Forever")))
  bind_rows(parLapplyLB(cl, rows, function(j) {
    p <- modifyList(modifyList(modifyList(sim_defaults, forever_talents), crit_table(j$hit)),
                    c(list(ap = j$ap, crit = j$crit, fight_len = crit_fight_len), now_versions[[j$model]]$p))
    rage_fn <- function(hand, dmg, speed) sample(forever_draws[[hand]], 1) * speed
    r <- map_dfr(seq_len(n_crit), function(i) { set.seed(900 + i); simulate_fight(rage_fn, crit_wpn, p) })
    gaps <- unlist(lapply(r$hs_t, diff))   # seconds between one Heroic Strike and the next
    # keep every gap only at the three gear points (the no-bonus game stands in at any attack power)
    keep <- any(abs(gear_points$crit - j$crit) < 1e-9 & abs(gear_points$hit - j$hit) < 1e-9)
    tibble(j, rps = mean(r$rps), dps = mean(r$total_dps), bt = mean(r$bt_pm), ww = mean(r$ww_pm), hs = mean(r$hs_pm),
           starved = mean(r$starved_share), wasted = mean(r$wasted_pm),
           gap_med = median(gaps), gap_p90 = unname(quantile(gaps, 0.9)), gaps = list(if (keep) gaps else NULL))
  }))
})
crit_res_now <- bind_rows(crit_res_now_ws, crit_res_now_nb)

# ---- Reading the grid ----
crit_res <- crit_res %>% mutate(across(c(crit, hit), ~ round(.x, 3)))
# Every simulated set of rules in one table: today's game, Classic, and the older rule versions (for How the Rules Changed)
crit_all <- bind_rows(crit_res, crit_res_now) %>% mutate(across(c(crit, hit), ~ round(.x, 3)))
main_models <- c("Forever", "Classic")   # the two sets of rules most figures compare
# One value from the grid. Only Classic and today's Forever were run at every attack power; Forever's rage doesn't
# depend on it, so the other Forever rules are read at 2000.
gv <- function(model, crit, hit, ap = 2000, col = "rps") {
  if (!(model %in% c("Classic", "Forever"))) ap <- 2000
  x <- crit_all[[col]][crit_all$model == model & crit_all$ap == ap & abs(crit_all$crit - crit) < 1e-9 & abs(crit_all$hit - hit) < 1e-9]
  stopifnot(length(x) == 1); x
}
f2 <- function(x) sprintf("%.2f", x); f1 <- function(x) sprintf("%.1f", x); f0 <- function(x) sprintf("%.0f", x)
pc  <- function(x) paste0(round(x * 100, 1), "%")   # 6.5%, 27%
pc0 <- function(x) paste0(round(x * 100), "%")
gp <- split(gear_points, gear_points$point)[gear_points$point]
at_point <- function(model, pt, col = "rps") with(gp[[pt]], gv(model, crit, hit, ap, col))
gear_label <- function(pt) with(gp[[pt]], sprintf("%s: %d AP, %s crit, %s hit", pt, ap, pc(crit), pc(hit)))
# Every gap between Heroic Strikes at a gear point
gaps_at <- function(model, pt) {
  g <- gp[[pt]]; a <- if (model %in% c("Classic", "Forever")) g$ap else 2000
  crit_all$gaps[crit_all$model == model & crit_all$ap == a & abs(crit_all$crit - g$crit) < 1e-9 & abs(crit_all$hit - g$hit) < 1e-9][[1]]
}
# The crit you need for Bloodthirst + Whirlwind at a given hit (not used now that every gear covers it; kept for checks) (at 2000 attack power)
crit_needed <- function(model, hit, need = bt_ww_need_now) {
  d <- crit_all %>% filter(model == !!model, ap == 2000, abs(hit - !!hit) < 1e-9) %>% arrange(crit)
  if (min(d$rps) >= need) return("under 15%")
  if (max(d$rps) < need) return("over 45%")
  pc0(approx(d$rps, d$crit, xout = need, ties = "ordered")$y)
}
# The crit where a version's crit bonus gives back the off-hand rage it took away, against v0 (How the Rules Changed):
# oh is the version's off-hand multiplier, bonus its crit bonus (m - 1)
be_crit <- function(oh, bonus, hit = 0.075) {
  land_oh <- 1 - max(0.27 - hit - forever_talents$oh_hit_bonus, 0) - 0.065
  (2 - oh) * forever_oh * land_oh / (bonus * (forever_mh + oh * forever_oh))
}
v2_gain <- crit_res %>% filter(ap == 2000, model %in% c("Forever v0", "Forever v2")) %>% select(model, crit, hit, rps) %>%
  pivot_wider(names_from = model, values_from = rps) %>% with(range(`Forever v2` - `Forever v0`))
# The most crit a swing can have: whatever is left of the attack table after misses, dodges and glancing blows
crit_cap <- function(hit, hand) 1 - pmax(0.27 - hit - (if (hand == "OH") forever_talents$oh_hit_bonus else 0), 0) - 0.065 - 0.40
# What the crit bonus adds to today's rage, across the grid at 2000 attack power
bonus_diff <- crit_all %>% filter(ap == 2000, model %in% c("Forever", "Forever, no crit bonus")) %>%
  select(model, crit, hit, rps) %>% pivot_wider(names_from = model, values_from = rps) %>%
  mutate(d = Forever - `Forever, no crit bonus`)

crit_cols <- c(`Forever` = "#8f5a2a", `Forever, no crit bonus` = "#c69b6d", `Classic` = "grey45",
               `Classic (1250 AP)` = "grey70", `Classic (2000 AP)` = "grey45",
               `Forever v0` = "#d1a36f", `Forever v1` = "#b0703a", `Forever v2` = "#8f5a2a")
