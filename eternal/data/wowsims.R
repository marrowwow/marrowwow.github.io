# The bridge from the book to wowsims (github.com/wowsims/forever), the community simulator for WoW: Forever. The
# book treats wowsims as the source of truth for how the game works today.
#
#   wowsims_ensure()            uses wowsimcli built from the commit in data/wowsims.lock (built if needed; never fetches)
#   wowsims_update()            fetches wowsims and shows what changed since the lock; apply = TRUE moves the lock
#                               (both in data/wowsims_version.R)
#   book_wowsims(phase, ...)    the book's warrior as a wowsims setup: its weapons, attack power, crit and hit, talents
#                               and rotation (see "The book's warrior" below)
#   wowsims_run(p)              runs a setup and returns tidy results
#   cached_wowsims(name, p)     the same, saved in data/sim_cache/wowsims/ and re-run when the input changes or a
#                               wowsims update changes it (data/wowsims_cache.R)
#   wowsims_sheet(p)            the character sheet wowsims computes for a setup (attack power, crit, hit, ...)
#   wowsims_stamp(res)          "Simmed with wowsims forever @abc1234, 2026-11-18" for the text
#   raid_wowsims_many(jobs)     the raid warrior (real pre-raid gear, raid buffs, the gear sim's rotation and boss), cached
#                               apart from the book's warrior (see "The raid warrior" below)
#
# How a run works: the setup becomes a SIML file, `wowsimcli siml parse -json` turns it into the player's settings, and
# R wraps those in a RaidSimRequest (as the CLI itself does for a SIML file) with three things SIML can't say: the
# book's weapons as custom items (any DPS and speed, no stats), a fixed random seed, and, on request, the combat log
# of the first iteration. Each result carries the wowsims commit that produced it (`res$version`). A cached result is
# keyed on what was asked, not on the wowsims commit, and is used while data/sim_cache/wowsims/validated.tsv says it's
# valid for the locked commit; a wowsims update keeps every cache its change provably can't reach, and probes the
# rest (data/wowsims_cache.R).
# See SIMS.md for how the book's sims run and how to refresh them.

# The wowsims clone and the shared tools (statsheet) sit next to this repo, under one parent folder
# (see ../../wow-sim-tools/README.md). Override the parent folder with WOW_ROOT (for a checkout somewhere else, such as
# a git worktree), or each one with WOWSIMS_REPO and WOW_SIM_TOOLS. The book doesn't use the clone's checkout or its
# bin/wowsimcli.exe: it builds the locked commit into its own folder (data/wowsims_version.R).
wow_root      <- function(...) file.path(Sys.getenv("WOW_ROOT", "../.."), ...)
wowsims_repo  <- function() normalizePath(Sys.getenv("WOWSIMS_REPO", wow_root("wowsims-forever")), "/", mustWork = FALSE)
wowsims_tools <- function() normalizePath(Sys.getenv("WOW_SIM_TOOLS", wow_root("wow-sim-tools")), "/", mustWork = FALSE)
# The binaries built from the locked commit (see data/wowsims_version.R)
wowsims_bin  <- function(name = "wowsimcli") {
  if (is.null(.wowsims$bin_dir)) wowsims_ensure()
  file.path(.wowsims$bin_dir, paste0(name, ".exe"))
}
.wowsims <- if (exists(".wowsims", inherits = FALSE) && is.environment(.wowsims)) .wowsims else new.env(parent = emptyenv())   # kept when sourced again
`%||%` <- function(a, b) if (is.null(a)) b else a
json_obj <- function(x = list()) if (length(x)) x else structure(list(), names = character(0))   # {} in JSON

source("data/sims_guard.R")       # sims run in the cloud, not on the home PC (cloud/README.md)
source("data/wowsims_version.R")   # data/wowsims.lock, wowsims_ensure(), wowsims_build() and wowsims_update()

# Parallel workers: load this file and use the same wowsims build as this session (or the one given), without
# re-checking.
wowsims_cluster_init <- function(cl, v = wowsims_ensure(), bin_dir = .wowsims$bin_dir) {
  init <- function(wd, v, bin_dir) {
    setwd(wd); source("data/wowsims.R"); .wowsims$version <- v; .wowsims$bin_dir <- bin_dir; NULL
  }
  environment(init) <- globalenv()   # don't ship this frame (and the cluster) to the workers
  parallel::clusterCall(cl, init, getwd(), v, bin_dir)
  invisible(NULL)
}

source("data/wowsims_cache.R")   # the cache ledger, the probes and wowsims_revalidate()

# ---- Setups ----------------------------------------------------------------------------------------------------------

# A setup is a list. Its fields, with the defaults below:
#   talents      the talent string (wowsims order). The default is the book's Forever 17/34/0.
#   apl          the rotation file, data/wowsims/book.apl.siml by default (the book's warrior; the site's fury rotation
#                is ../../auction-watch/gear-sim/fury.apl.siml)
#   settings     SIML settings lines (race, stance, ...)
#   weapons      list(mh = c(dps, speed), oh = c(dps, speed)): custom fist weapons with no stats, so no racial weapon
#                skill applies. NULL to use the `gear` slot rows instead.
#   gear         SIML slot rows, e.g. c(trinket1 = "hand_of_justice")
#   bonus_stats  named numbers for `bonus_stats(stats(...))`, e.g. c(attack_power = 600)
#   buffs, raid_buffs, debuffs, consumables   SIML flag lines
#   duration, execute   fight length (sec) and the share of it at the end that is the execute phase (0: none)
#   armor        the boss's armor. 1833 leaves 75% of physical damage at level 60, as the book assumes.
#   target_level the boss's level, 63 by default
#   iterations, seed, log   sim options; log = TRUE returns the first iteration's combat log too
wowsims_defaults <- list(
  spec = "dps_warrior",
  talents = "30303213002-450530005122100231",
  apl = "data/wowsims/book.apl.siml",
  settings = c("race human", "default_stance berserker", "distance_from_target 5"),
  weapons = NULL, gear = character(0), bonus_stats = numeric(0),
  buffs = character(0), raid_buffs = character(0), debuffs = character(0), consumables = character(0),
  duration = 180, execute = 0, armor = 1833, target_level = 63,
  iterations = 20000, seed = 1, log = FALSE
)

wowsims_siml <- function(p) {
  section <- function(name, lines) if (length(lines)) c("", paste0(name, ":"), paste0("  ", lines)) else character(0)
  gear <- c(if (length(p$gear)) sprintf("%-10s %s", names(p$gear), p$gear),
            if (length(p$bonus_stats)) sprintf("bonus_stats(stats(%s))", paste0(names(p$bonus_stats), "=", round(p$bonus_stats, 2), collapse = ", ")))
  if (!length(gear)) gear <- "bonus_stats(stats(attack_power=0))"   # an empty gear section reads as no gear section
  paste(c("siml 1", paste("spec", p$spec), sprintf('talents "%s"', p$talents),
          sprintf('use "%s"', normalizePath(p$apl, "/", mustWork = TRUE)),
          section("settings", p$settings), section("gear", gear), section("consumables", p$consumables),
          section("buffs", p$buffs), section("raid_buffs", p$raid_buffs), section("debuffs", p$debuffs)),
        collapse = "\n")
}

# The book's weapons as custom items: fist weapons, average damage = dps x speed, spread +-25% around it. No race gets
# weapon skill in Forever, so it only comes from gear: `skill` adds that much fist weapon skill, as an item bonus (every
# copy counts, so the Stat Weights chapter puts it on the main hand only, and it applies to both hands).
book_weapon <- function(id, dps, speed, hand, skill = 0) {
  avg <- dps * speed
  scaling <- list(weaponDamageMin = avg * 0.75, weaponDamageMax = avg * 1.25, unroundedDps = dps)
  if (skill) scaling$weaponSkills <- list(list(skill = "WeaponSkillFistWeapons", value = skill))
  list(id = id, name = sprintf("Book %s %.1f DPS %.1f", hand, dps, speed), type = "ItemTypeWeapon",
       weaponType = "WeaponTypeFist", handType = "HandTypeOneHand", weaponSpeed = speed, quality = "ItemQualityEpic",
       scalingOptions = list(`0` = scaling))
}

# The player's settings (IndividualSimSettings, as a list) for a setup, with the book's weapons in place.
wowsims_settings <- function(p) {
  p <- utils::modifyList(wowsims_defaults, p)
  dir <- tempfile("wowsims"); dir.create(dir); on.exit(unlink(dir, recursive = TRUE))
  f <- file.path(dir, "in.siml"); writeLines(wowsims_siml(p), f, useBytes = TRUE)
  out <- suppressWarnings(system2(wowsims_bin(), c("siml", "parse", "-json", shQuote(f)), stdout = TRUE, stderr = TRUE))
  if (!is.null(attr(out, "status"))) stop("SIML did not load:\n", paste(out, collapse = "\n"), call. = FALSE)
  s <- jsonlite::fromJSON(paste(out, collapse = "\n"), simplifyVector = FALSE)
  if (!is.null(p$weapons)) {
    items <- s$player$equipment$items %||% rep(list(json_obj()), 17)
    while (length(items) < 17) items <- c(items, list(json_obj()))
    mh <- book_weapon(990001L, p$weapons$mh[[1]], p$weapons$mh[[2]], "MH", p$weapon_skill %||% 0)
    oh <- book_weapon(990002L, p$weapons$oh[[1]], p$weapons$oh[[2]], "OH")
    items[[15]] <- list(id = mh$id); items[[16]] <- list(id = oh$id)
    s$player$equipment$items <- items
    s$player$database <- list(items = list(mh, oh))
  }
  list(settings = s, p = p)
}

# The RaidSimRequest for a setup: the player alone in the first of five parties, as the CLI builds it for a SIML file.
wowsims_request <- function(p) {
  w <- wowsims_settings(p); s <- w$settings; p <- w$p
  target <- list(id = 31146, name = "Raid Target", level = p$target_level, mobType = "MobTypeMechanical",
                 stats = as.list(replace(numeric(37), c(28, 15, 30) , c(p$armor, 320, 1428900))),
                 swingSpeed = 2, minBaseDamage = 2601, parryHaste = TRUE, canCrush = TRUE, damageSpread = 0.5)
  list(raid = list(parties = c(list(list(players = list(s$player), buffs = json_obj(s$partyBuffs))), rep(list(json_obj()), 4)),
                   buffs = json_obj(s$raidBuffs), debuffs = json_obj(s$debuffs)),
       encounter = list(duration = p$duration, durationVariation = 0, executeProportion20 = p$execute,
                        executeProportion35 = p$execute, targets = list(target)),
       simOptions = list(iterations = p$iterations, randomSeed = p$seed, debugFirstIteration = isTRUE(p$log)),
       type = "SimTypeIndividual")
}

# ---- Running ---------------------------------------------------------------------------------------------------------

# Run one setup. Returns a list: dps (mean, sd), per_second (dps, rage gained per second), actions (one row per action
# and hand: casts, hits, crits, misses, dodges, glances, damage, all per fight), rage (one row per rage source: rage per
# fight, positive for gains and negative for costs), log (the first iteration's combat log, if asked for), the setup
# and the wowsims version.
wowsims_run <- function(p = list()) {
  v <- wowsims_ensure()
  req <- wowsims_request(p); p <- utils::modifyList(wowsims_defaults, p)
  out <- wowsims_exec(req, p$duration, log = isTRUE(p$log))
  c(out, list(setup = p[setdiff(names(p), "log")], version = v))
}

# Run a RaidSimRequest (a list) and parse the result. Used by wowsims_run() and by the per-fight runs.
wowsims_exec <- function(req, duration, log = FALSE) {
  dir <- tempfile("wowsims"); dir.create(dir); on.exit(unlink(dir, recursive = TRUE))
  infile <- file.path(dir, "request.json"); outfile <- file.path(dir, "out.json")
  writeLines(jsonlite::toJSON(req, auto_unbox = TRUE, digits = NA, null = "null"), infile, useBytes = TRUE)
  err <- suppressWarnings(system2(wowsims_bin(), c("sim", "--infile", shQuote(infile), "--outfile", shQuote(outfile)), stdout = TRUE, stderr = TRUE))
  if (!file.exists(outfile)) stop("wowsimcli failed:\n", paste(utils::tail(err, 20), collapse = "\n"), call. = FALSE)
  d <- jsonlite::fromJSON(outfile, simplifyVector = FALSE)
  if (length(d$error)) stop("wowsimcli: ", jsonlite::toJSON(d$error, auto_unbox = TRUE), call. = FALSE)
  n <- d$iterationsDone %||% req$simOptions$iterations
  pl <- d$raidMetrics$parties[[1]]$players[[1]]

  action_id <- function(id) if (!is.null(id$spellId)) as.character(id$spellId) else id$otherId %||% NA_character_
  hand <- function(tag) switch(as.character(tag %||% 0), `14` = "MH", `15` = "OH", NA_character_)
  num <- function(x) if (is.null(x)) 0 else as.numeric(x)
  actions <- purrr::map_dfr(pl$actions, function(a) {
    t <- if (length(a$targets)) a$targets[[1]] else list()
    tibble::tibble(id = action_id(a$id), tag = as.integer(a$id$tag %||% 0L), hand = hand(a$id$tag),
                   casts = num(t$casts) / n, hits = num(t$hits) / n,
                   crits = num(t$crits) / n, misses = num(t$misses) / n, dodges = num(t$dodges) / n,
                   glances = num(t$glances) / n, damage = num(t$damage) / n)
  })
  rage <- purrr::map_dfr(pl$resources, function(r) {
    if (!identical(r$type, "ResourceTypeRage")) return(NULL)
    tibble::tibble(id = action_id(r$id), tag = as.integer(r$id$tag %||% 0L), hand = hand(r$id$tag),
                   events = num(r$events) / n, rage = num(r$gain) / n, actual = num(r$actualGain %||% r$gain) / n)
  })
  rage <- wowsims_name(rage)
  list(dps = c(mean = pl$dps$avg, sd = pl$dps$stdev %||% NA_real_), iterations = n,
       per_second = c(dps = pl$dps$avg, rage = sum(rage$actual[rage$actual > 0]) / duration),
       actions = wowsims_name(actions), rage = rage, log = if (log) d$logs else NULL)
}

# ---- Fight by fight --------------------------------------------------------------------------------------------------

# One fight's numbers, in the columns the book's R model gives (data/fight_sim.R's simulate_fight), from a one-iteration
# result with its combat log: casts a minute, damage per second by source, rage per second, damage per rage of
# Bloodthirst and Whirlwind (after refunds), and from the log the time of every Heroic Strike and the rage each Execute
# spent. Abilities are looked up by name, so a rank change in wowsims needs a new name in wowsims_spell_names.
fight_summary <- function(res, duration, bt_cost = 30, refund = 0.8) {
  a <- res$actions; per_min <- 60 / duration
  dmg <- function(nm, tag = NULL) sum(a$damage[a$name %in% nm & (is.null(tag) | a$tag %in% tag)])
  casts <- function(nm, tag = 0L) sum(a$casts[a$name %in% nm & a$tag %in% tag])
  hs <- c("Heroic Strike", "Heroic Strike (rank 8)")
  bt <- a[a$name == "Bloodthirst", ]
  bt_spent <- sum(bt$casts) * bt_cost - refund * bt_cost * sum(bt$misses + bt$dodges)
  ww_spent <- -sum(res$rage$rage[res$rage$name == "Whirlwind"])
  ev <- if (!is.null(res$log)) wowsims_log_events(res$log) else list(hs_t = numeric(0), exec_rage = numeric(0), bt_t = numeric(0))
  # Bloodthirst starved (approximate): time Bloodthirst came back more than a global cooldown late, which in the book's
  # rotation means waiting for rage. NA without a log.
  starved <- if (is.null(res$log)) NA_real_ else sum(pmax(diff(ev$bt_t) - 6 - 1.5, 0)) / duration
  r <- res$rage
  tibble::tibble(
    bt_pm = casts("Bloodthirst") * per_min, ww_pm = casts("Whirlwind", 14L) * per_min, hs_pm = casts(hs) * per_min,
    rs_rps = sum(r$actual[r$name == "Reckless Swings"]) / duration,
    rps = sum(r$actual[r$actual > 0 & r$name != "Refund"]) / duration,
    total_dps = res$dps[["mean"]],
    dps_white = dmg("Melee") / duration, dps_hs = dmg(hs) / duration, dps_bt = dmg("Bloodthirst") / duration,
    dps_ww = dmg("Whirlwind") / duration, dps_dw = dmg("Deep Wounds") / duration, dps_exec = dmg("Execute") / duration,
    dps_wf = dmg("Windfury Totem strike") / duration,
    starved_share = starved,
    exec_n = casts("Execute"), exec_rage = list(ev$exec_rage), hs_t = list(ev$hs_t),
    dpr_bt = if (bt_spent > 0) dmg("Bloodthirst") / bt_spent else NA_real_,
    dpr_ww = if (ww_spent > 0) dmg("Whirlwind") / ww_spent else NA_real_)
}

# From a combat log: when each Heroic Strike went off (the swing, not the queueing), when each Bloodthirst was cast,
# and the rage each Execute spent (its cost plus the extra rage it uses up).
wowsims_log_events <- function(log) {
  lines <- strsplit(log, "\n", fixed = TRUE)[[1]]
  t_of <- function(x) as.numeric(sub("^\\[([0-9.]+)\\].*", "\\1", x))
  hs <- grep("Casting \\{SpellID: (11567|25286)\\} \\(Cost = [1-9]", lines, value = TRUE)
  bt <- grep("Casting \\{SpellID: 23894\\}", lines, value = TRUE)
  ex <- grep("Spent [0-9.]+ rage from \\{SpellID: 20662\\}", lines, value = TRUE)
  ex_amt <- as.numeric(sub(".*Spent ([0-9.]+) rage.*", "\\1", ex))
  list(hs_t = t_of(hs), bt_t = t_of(bt),
       exec_rage = if (length(ex)) unname(tapply(ex_amt, t_of(ex), sum)) else numeric(0))
}

# Fight by fight: every setup in `setups` (a named list) over `n` one-iteration fights, fight i with seed
# seed0 + i in every setup, so the setups are paired. Runs on `workers` R processes, and caches the result in
# data/sim_cache/wowsims/name.rds (see data/wowsims_cache.R; probe = FALSE opts out of the probe on a wowsims update).
# Returns one row per setup and fight (fight_summary's columns), plus the wowsims version as an attribute.
wowsims_fights <- function(name, setups, n, seed0 = 1000, log = TRUE, probe = TRUE,
                           workers = max(1, min(12, parallel::detectCores() - 2))) {
  v <- wowsims_ensure()
  full <- lapply(setups, function(p) utils::modifyList(wowsims_defaults, p))
  durs <- vapply(full, `[[`, 0, "duration")
  code <- lapply(list(fight_summary, wowsims_log_events, wowsims_exec, wowsims_request, wowsims_settings, wowsims_siml,
                      book_weapon), deparse)
  # The rotation's lines, not its path, so the cache survives moving the repo
  key <- rlang::hash(list(setups = lapply(full, function(p) p[names(p) != "apl"]),
                          apl = lapply(full, function(p) readLines(p$apl)), n = n, seed0 = seed0, log = log, code = code))
  cache <- paste0(name, ".rds")
  probe_of <- function(value) if (probe) {
    k <- min(n, ws_probe_fights)
    ws_probe_spec(full, "book", unlist(lapply(names(full), function(s) lapply(seq_len(k), function(i)
      ws_probe_job(s, seed0 + i, 1, log, ref = ws_norm_fight(value[value$setup == s & value$fight == i, ])))), recursive = FALSE))
  }
  saved <- ws_cache_read(cache, key)
  if (!is.null(saved)) return(saved$value)
  sims_offload_check(paste0("wowsims fights '", name, "'"))
  message("Running wowsims fight by fight: ", name, " @", v$short, " (", length(setups), " setups x ", n, " fights)")
  reqs <- lapply(setups, wowsims_request)
  jobs <- expand.grid(fight = seq_len(n), setup = names(setups), stringsAsFactors = FALSE)
  cl <- parallel::makeCluster(workers); on.exit(parallel::stopCluster(cl))
  wowsims_cluster_init(cl)
  parallel::clusterExport(cl, c("reqs", "durs", "seed0", "log"), envir = environment())
  rows <- parallel::parLapplyLB(cl, split(jobs, seq_len(nrow(jobs))), function(j) {
    req <- reqs[[j$setup]]
    req$simOptions <- list(iterations = 1, randomSeed = seed0 + j$fight, debugFirstIteration = log)
    res <- wowsims_exec(req, durs[[j$setup]], log = log)
    cbind(data.frame(setup = j$setup, fight = j$fight, stringsAsFactors = FALSE), fight_summary(res, durs[[j$setup]]))
  })
  value <- tibble::as_tibble(do.call(rbind, rows))
  attr(value, "version") <- v
  ws_cache_write(cache, key, value, probe_of(value))
}

# Names for the warrior actions the book uses (spell ids from the wowsims result; other ids are kept as they are).
wowsims_spell_names <- c(
  OtherActionAttack = "Melee", `23894` = "Bloodthirst", `1680` = "Whirlwind", `25286` = "Heroic Strike",
  `11567` = "Heroic Strike (rank 8)", `20662` = "Execute", `10610` = "Windfury Totem strike",
  `12964` = "Unbridled Wrath", `1329554` = "Reckless Swings", `1329555` = "Reckless Swings (cast)",
  `12296` = "Anger Management", `29131` = "Bloodrage", `2687` = "Bloodrage (cast)", `18499` = "Berserker Rage",
  OtherActionRefund = "Refund", `12328` = "Death Wish", `7373` = "Hamstring", `11574` = "Rend",
  `11597` = "Sunder Armor", `11585` = "Overpower", `25289` = "Battle Shout", `11551` = "Battle Shout",
  `2457` = "Battle Stance", `2458` = "Berserker Stance", `12721` = "Deep Wounds", `412609` = "Deep Wounds"
)
wowsims_name <- function(df) {
  if (!nrow(df)) return(df)
  df$name <- unname(ifelse(df$id %in% names(wowsims_spell_names), wowsims_spell_names[df$id], df$id))
  df
}
# One action's row (summed over hands unless `hand` is given), as a named vector of its columns.
wowsims_action <- function(res, name, hand = NULL) {
  a <- res$actions[res$actions$name == name & (is.null(hand) | res$actions$hand %in% hand), ]
  colSums(a[, c("casts", "hits", "crits", "misses", "dodges", "glances", "damage")])
}

# ---- The character sheet ---------------------------------------------------------------------------------------------

# The sheet wowsims computes for a setup (wow-sim-tools/statsheet): a list of stats and pseudo-stats.
wowsims_sheet <- function(p = list()) {
  wowsims_ensure()
  s <- wowsims_settings(p)$settings
  out <- suppressWarnings(system2(wowsims_bin("wowsimcli-statsheet"), stdout = TRUE, stderr = TRUE,
                                  input = jsonlite::toJSON(s, auto_unbox = TRUE, digits = NA)))
  if (!is.null(attr(out, "status"))) stop("statsheet failed:\n", paste(out, collapse = "\n"), call. = FALSE)
  jsonlite::fromJSON(paste(out, collapse = "\n"))
}
# Attack power, melee crit (%) and melee hit (%) on the sheet.
sheet_numbers <- function(sh) c(ap = sh$stats$StatAttackPower, crit = sh$pseudo$PseudoStatMeleeCritPercent %||% 0,
                                hit = sh$pseudo$PseudoStatMeleeHitPercent %||% 0)

# ---- The book's warrior ----------------------------------------------------------------------------------------------

# The book's warrior in wowsims: level 60 human (fist weapons, so no racial weapon skill), Berserker Stance, the
# Forever 17/34/0 talents, a 2.7 and a 2.0 speed weapon of the same DPS, no buffs or consumables, a level 63 boss
# whose armor leaves 75% of physical damage, and the book's rotation. `bonus_stats` brings the warrior to the given
# attack power, crit (a share, as in the book: 0.28 is 28%) and hit from gear (a share). The book's crit is the crit
# you have in the fight; wowsims adds Berserker Stance's 3% when the fight starts, outside the sheet it computes, so
# the sheet is set 3% lower. Other fields of `p` are passed on (talents, raid_buffs, execute, ...).
book_wowsims <- function(dps, ap, crit, hit = 0.07, p = list(), stance_crit = 0.03) {
  base <- utils::modifyList(list(weapons = list(mh = c(dps, 2.7), oh = c(dps, 2.0))), p)
  base$bonus_stats <- c(p$bonus_stats, book_bonus_stats(base, ap, crit - stance_crit, hit))
  base
}
# The book's talent string with one Fury talent changed: `fury_pos` is its place in the Fury part of the string
# (wowsims' order, proto/warrior.proto), e.g. 10 for Reckless Swings, 17 for Flurry, 11 for Improved Execute.
book_talents <- function(fury_pos, rank, talents = wowsims_defaults$talents) {
  parts <- strsplit(talents, "-", fixed = TRUE)[[1]]
  f <- strsplit(parts[2], "")[[1]]; f[fury_pos] <- as.character(rank); parts[2] <- paste(f, collapse = "")
  paste(parts, collapse = "-")
}

# The bonus stats that bring a setup's sheet to `ap`, `crit` and `hit`. Rating per percent and attack power per point
# are measured on the sheet, not assumed; the result is checked, and it stops if the sheet misses by more than 0.5 AP
# or 0.01%.
book_bonus_stats <- function(p, ap, crit, hit) {
  key <- rlang::hash(list(p[c("talents", "settings", "weapons", "weapon_skill", "gear", "bonus_stats", "buffs", "raid_buffs", "debuffs")], wowsims_ensure()$commit))
  if (is.null(.wowsims$rates[[key]])) {
    s0 <- sheet_numbers(wowsims_sheet(p))
    probe <- function(stat, amount) sheet_numbers(wowsims_sheet(utils::modifyList(p, list(bonus_stats = c(p$bonus_stats, setNames(amount, stat))))))
    .wowsims$rates[[key]] <- list(s0 = s0, ap = (probe("attack_power", 100)["ap"] - s0["ap"]) / 100,
                                  crit = 140 / (probe("crit_rating", 140)["crit"] - s0["crit"]),
                                  hit = 100 / (probe("hit_rating", 100)["hit"] - s0["hit"]))
  }
  r <- .wowsims$rates[[key]]
  b <- c(attack_power = unname((ap - r$s0["ap"]) / r$ap), crit_rating = unname((crit * 100 - r$s0["crit"]) * r$crit),
         hit_rating = unname((hit * 100 - r$s0["hit"]) * r$hit))
  got <- sheet_numbers(wowsims_sheet(utils::modifyList(p, list(bonus_stats = c(p$bonus_stats, b)))))
  if (abs(got[["ap"]] - ap) > 0.5 || abs(got[["crit"]] - crit * 100) > 0.01 || abs(got[["hit"]] - hit * 100) > 0.01)
    stop(sprintf("sheet calibration missed: got %.1f AP, %.2f%% crit, %.2f%% hit for %.0f, %.2f, %.2f",
                 got[["ap"]], got[["crit"]], got[["hit"]], ap, crit * 100, hit * 100), call. = FALSE)
  b
}

# Setups built with book_wowsims() cost two wowsims calls each (the sheet calibration above), even when their sims are
# cached. wowsims_setups_memo("name", inputs, build) keeps the list build() returns in data/sim_cache/setups/name.rds,
# keyed on `inputs`, build's code, the locked wowsims commit and the code that calibrates, so a chapter with hundreds of
# setups (Rage on Crit's grid) loads them at once. The folder is local to each machine (not in git); after a wowsims
# update or a change to that code the setups are built again.
wowsims_setups_memo <- function(name, inputs, build) {
  code <- lapply(list(build, book_wowsims, book_bonus_stats, book_weapon, wowsims_settings, wowsims_siml, wowsims_sheet,
                      sheet_numbers), deparse)
  key <- rlang::hash(list(inputs, wowsims_ensure()$commit, code, wowsims_defaults))
  path <- file.path("data/sim_cache/setups", paste0(name, ".rds"))
  if (file.exists(path)) {
    saved <- readRDS(path)
    if (identical(saved$key, key)) return(saved$value)
  }
  value <- build()
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  saveRDS(list(key = key, value = value), path)
  value
}

# ---- Caching ---------------------------------------------------------------------------------------------------------

# cached_wowsims("name", setup) runs wowsims_run() and saves the result in data/sim_cache/wowsims/name.rds. It re-runs
# when the request (setup, rotation, weapons, seed) changes, or when a wowsims update changes its probe (see
# data/wowsims_cache.R; probe = FALSE opts out of the probe).
cached_wowsims <- function(name, p = list(), probe = TRUE) {
  v <- wowsims_ensure()
  full <- utils::modifyList(wowsims_defaults, p)
  # The SIML names the rotation file by its absolute path; leave it out, so the cache survives moving the repo (the
  # rotation itself is in the key through its lines).
  siml_key <- sub("use \"[^\"]*\"", "use", wowsims_siml(full))
  key <- rlang::hash(list(setup = full[names(full) != "apl"], siml = siml_key, apl = readLines(full$apl),
                          code = deparse(wowsims_exec)))
  cache <- paste0(name, ".rds")
  spec <- if (probe) ws_probe_run_spec(full, "book")
  saved <- ws_cache_read(cache, key)
  if (!is.null(saved)) return(saved$value)
  sims_offload_check(paste0("wowsims '", name, "'"))
  message("Running wowsims: ", name, " @", v$short)
  ws_cache_write(cache, key, wowsims_run(p), spec)
}

# Many runs of the book's warrior at once, on `workers` R processes. `jobs` is a named list (the names are the cache
# names); each job is a list of arguments to book_wowsims() (dps, ap, crit, hit, p) plus `iterations` and `seed`.
# Each result is cached in data/sim_cache/wowsims/jobs/name.rds, keyed on the job's arguments, the rotation, the
# defaults and the code that builds the warrior. So a cached job comes back without building its setup, which needs a
# few character-sheet calls. probe = FALSE opts out of the probe on a wowsims update. Returns the results in the order
# of `jobs`.
cached_wowsims_many <- function(jobs, probe = TRUE, workers = max(1, min(12, parallel::detectCores() - 2))) {
  v <- wowsims_ensure()
  code <- lapply(list(book_wowsims, book_bonus_stats, book_weapon, wowsims_settings, wowsims_request, wowsims_siml), deparse)
  # Numbers are keyed to 12 significant digits: callers reach the same job by different arithmetic (0.07 - 0.01 and
  # 0.06), and the bits that differ never reach wowsims (the SIML rounds bonus stats to 0.01).
  keys <- lapply(jobs, function(j) rlang::hash(list(rapply(j, function(x) signif(x, 12), classes = "numeric", how = "replace"),
                                                     readLines(j$p$apl %||% wowsims_defaults$apl),
                                                     wowsims_defaults[setdiff(names(wowsims_defaults), "apl")], code)))
  cache <- file.path("jobs", paste0(names(jobs), ".rds"))
  probe_of <- function(value) if (probe) ws_probe_run_spec(value$setup, "book")
  saved <- unname(Map(ws_cache_read, cache, keys))
  hit <- !vapply(saved, is.null, TRUE)
  run <- function(j, key, f, probe) {
    p <- book_wowsims(j$dps, j$ap, j$crit, j$hit, j$p %||% list())
    value <- wowsims_run(utils::modifyList(p, list(iterations = j$iterations, seed = j$seed)))
    value$log <- NULL
    ws_cache_save(f, key, value, if (probe) ws_probe_run_spec(value$setup, "book"))
    NULL
  }
  environment(run) <- environment(book_wowsims)   # don't ship this function's frame (and the cluster) to the workers
  todo <- which(!hit)
  # A preview render (options(wowsims.cached_only = TRUE)) runs nothing: jobs not cached yet come back as NULL.
  if (isTRUE(getOption("wowsims.cached_only"))) {
    if (length(todo)) message(length(todo), " wowsims jobs not cached yet; left out of this preview")
    return(stats::setNames(lapply(saved, function(s) s$value), names(jobs)))
  }
  if (length(todo)) sims_offload_check(paste(length(todo), "wowsims jobs, e.g.", names(jobs)[todo[1]]))
  if (length(todo)) {
    message("Running ", length(todo), " wowsims jobs @", v$short)
    if (length(todo) > 4 && workers > 1) {
      cl <- parallel::makeCluster(min(workers, length(todo))); on.exit(parallel::stopCluster(cl))
      wowsims_cluster_init(cl)
      parallel::clusterMap(cl, run, jobs[todo], keys[todo], cache[todo], MoreArgs = list(probe = probe), .scheduling = "dynamic")
    } else Map(run, jobs[todo], keys[todo], cache[todo], MoreArgs = list(probe = probe))
    ws_stamp(cache[todo], unlist(keys[todo]), v$commit, "ran")
    saved[todo] <- lapply(cache[todo], function(f) readRDS(file.path(ws_dir, f)))
  }
  stats::setNames(lapply(saved, function(s) s$value), names(jobs))
}

# "Simmed with wowsims forever @abc1234, 2026-11-18", from one result or a list of them (they should share a commit;
# if not, every commit is listed, which is a sign the cache needs a refresh).
wowsims_stamp <- function(res) {
  vs <- if (!is.null(res$version)) list(res$version) else lapply(res, `[[`, "version")
  # A result whose version was dropped (dplyr verbs drop attributes) is from this session's commit, since every cache
  # is keyed on it.
  vs <- lapply(if (length(vs)) vs else list(NULL), function(v) v %||% wowsims_ensure())
  vs <- unique(lapply(vs, function(v) v[c("short", "date")]))
  link <- function(v) sprintf("[wowsims forever \\@%s](https://github.com/wowsims/forever/commit/%s), %s", v$short, v$short, v$date)
  paste0("Simmed with ", paste(vapply(vs, link, ""), collapse = "; "))
}

# ---- The raid warrior ------------------------------------------------------------------------------------------------
# The book's warrior above is built from numbers (weapon DPS, attack power, crit, hit), with no items, buffs or
# consumables, so its results answer "how does damage scale". Some questions need a real raid setup instead: the
# Rotation chapter's, where rage, Windfury and item procs decide what's worth casting. That's the raid warrior: the
# same level 60 human with the 17/34/0 talents, in pre-raid best-in-slot gear (the auction-watch app's Full BiS set,
# with the wowsims site's Pre-BiS enchants), the gear sim's buffs, debuffs and consumables (Windfury Totem included)
# and the gear sim's rotation and boss (auction-watch/gear-sim: sim_swaps.py and fury.apl.siml).
#
# Its runs are cached apart from the book's warrior, in data/sim_cache/wowsims/raid/, so a change that only touches the
# raid setup never invalidates the book's warrior. Like every cache, a wowsims update probes them (data/wowsims_cache.R).

raid_gear <- c(
  head = "lionheart_helm + arcanum_of_rapidity", neck = "mark_of_fordring + necklace_strength",
  shoulder = "highlanders_plate_spaulders", back = "howlers_furs + cloak_agility",
  chest = "timbermaw_tunic + chest_greater_stats", wrist = "battleborn_armbraces + bracer_superior_strength",
  hands = "theramore_gauntlets + gloves_greater_strength", waist = "highlanders_plate_girdle",
  legs = "outriders_plate_legguards + arcanum_of_rapidity", feet = "highlanders_plate_greaves + boots_greater_agility",
  finger1 = "magnis_will", finger2 = "don_julios_band", trinket1 = "counterattack_lodestone",
  trinket2 = "heart_of_wyrmthalak", main_hand = "persuader + weapon_crusader", off_hand = "felstriker + weapon_crusader",
  ranged = "satyrs_bow")

raid_defaults <- list(
  spec = "dps_warrior", talents = wowsims_defaults$talents,
  apl = "data/wowsims/raid.apl.siml",   # a copy of the gear sim's rotation (auction-watch/gear-sim/fury.apl.siml), kept in
                                        # this repo so a cloud session has it; refresh it on purpose (its lines are in the keys)
  settings = c("race human", "profession1 blacksmithing", "profession2 mining", "reaction_time 100ms",
               "distance_from_target 25", "default_stance berserker", "starting_rage 50", "queue_delay 250",
               "stance_snapshot, use_battle_shout"),
  weapons = NULL, gear = raid_gear, bonus_stats = numeric(0),
  consumables = c("food smoked_desert_dumplings", "elixir elixir_of_ferocity, elixir_of_the_mongoose, winterfall_firewater",
                  "resource_pot mighty_rage_potion", "mh_imbue dense_weightstone", "oh_imbue dense_sharpening_stone"),
  buffs = c("greater_blessing_of_kings", "greater_blessing_of_might 1"),
  raid_buffs = c("power_word_fortitude, mark_of_the_wild", "strength_of_earth_totem 1", "grace_of_air_totem 1",
                 "windfury_totem", "leader_of_the_pack"),
  debuffs = "gift_of_arthas, expose_armor, faerie_fire, sunder_armor, curse_of_recklessness",
  # The gear sim's boss: 3 minutes give or take 5 seconds, the execute phase below 20% (and 35%), 3731 armor
  duration = 180, duration_variation = 5, execute = 0.2, execute35 = 0.35,
  encounter_target = c("level=63", "stats(attack_power=320, block_value=54, armor=3731, health=1428900)",
                       "min_base_damage=2601", "damage_spread=0.5", "swing_speed=2", "parry_haste", "can_crush"),
  iterations = 20000, seed = 12345
)

# The RaidSimRequest for a raid setup (fields of raid_defaults, overridden by `p`). The SIML carries the encounter
# too, so the boss is exactly the gear sim's.
raid_request <- function(p = list()) {
  p <- utils::modifyList(raid_defaults, p)
  enc <- c("", "encounter:", sprintf("  duration %s", p$duration), sprintf("  duration_variation %s", p$duration_variation),
           sprintf("  execute_proportion_20 %s", p$execute), sprintf("  execute_proportion_35 %s", p$execute35),
           sprintf('  targets(id=31146, name="Raid Target", %s)', paste(p$encounter_target, collapse = ", ")))
  dir <- tempfile("wowsims"); dir.create(dir); on.exit(unlink(dir, recursive = TRUE))
  f <- file.path(dir, "in.siml"); writeLines(c(wowsims_siml(p), enc), f, useBytes = TRUE)
  out <- suppressWarnings(system2(wowsims_bin(), c("siml", "parse", "-json", shQuote(f)), stdout = TRUE, stderr = TRUE))
  if (!is.null(attr(out, "status"))) stop("SIML did not load:\n", paste(out, collapse = "\n"), call. = FALSE)
  s <- jsonlite::fromJSON(paste(out, collapse = "\n"), simplifyVector = FALSE)
  list(raid = list(parties = c(list(list(players = list(s$player), buffs = json_obj(s$partyBuffs))), rep(list(json_obj()), 4)),
                   buffs = json_obj(s$raidBuffs), debuffs = json_obj(s$debuffs)),
       encounter = s$encounter,
       simOptions = list(iterations = p$iterations, randomSeed = p$seed, debugFirstIteration = FALSE),
       type = "SimTypeIndividual")
}

# Damage per second by source, from a result's actions: the share of all damage each source did, times the DPS (so
# the sources add up to the DPS, whatever each fight's length). White swings and Whirlwind get their hand.
raid_sources <- function(res) {
  a <- res$actions
  a$source <- ifelse(a$name %in% c("Melee", "Whirlwind") & !is.na(a$hand), paste0(a$name, " (", a$hand, ")"), a$name)
  a$source <- dplyr::recode(a$source, `Melee (MH)` = "White (MH)", `Melee (OH)` = "White (OH)",
                            `Windfury Totem strike` = "Windfury", `Heroic Strike (rank 8)` = "Heroic Strike")
  out <- stats::aggregate(damage ~ source, data = a, FUN = sum)
  out$dps <- out$damage / sum(out$damage) * res$dps[["mean"]]
  tibble::as_tibble(out[order(-out$dps), c("source", "dps")])
}

# Many raid runs at once, on `workers` R processes. `jobs` is a named list of setups (fields of raid_defaults); the
# names are the cache names. Each result is wowsims_exec()'s, plus its sources (raid_sources) and the wowsims version.
# Cached in data/sim_cache/wowsims/raid/name.rds, keyed on the setup and the rotation's lines (see
# data/wowsims_cache.R; probe = FALSE opts out of the probe on a wowsims update). A preview render
# (options(wowsims.cached_only = TRUE)) runs nothing: jobs not cached yet come back as NULL.
raid_wowsims_many <- function(jobs, probe = TRUE, workers = max(1, min(12, parallel::detectCores() - 2))) {
  v <- wowsims_ensure()
  full <- lapply(jobs, function(p) utils::modifyList(raid_defaults, p))
  durs <- vapply(full, `[[`, 0, "duration")
  code <- lapply(list(raid_request, wowsims_siml, wowsims_exec, raid_sources), deparse)
  keys <- lapply(full, function(p) rlang::hash(list(p[names(p) != "apl"], readLines(p$apl), code)))
  cache <- file.path("raid", paste0(names(jobs), ".rds"))
  spec <- function(p) if (probe) ws_probe_run_spec(p, "raid")
  saved <- unname(Map(ws_cache_read, cache, keys))
  hit <- !vapply(saved, is.null, TRUE)
  todo <- which(!hit)
  if (length(todo) && isTRUE(getOption("wowsims.cached_only"))) {
    message(length(todo), " raid wowsims jobs not cached yet; left out of this preview")
  } else if (length(todo)) {
    sims_offload_check(paste(length(todo), "raid wowsims jobs, e.g.", names(jobs)[todo[1]]))
    message("Running ", length(todo), " raid wowsims jobs @", v$short)
    reqs <- lapply(jobs[todo], raid_request)
    run <- function(req, dur, key, f, v, spec) {
      value <- wowsims_exec(req, dur)
      value$sources <- raid_sources(value); value$version <- v
      ws_cache_save(f, key, value, spec, version = v)
      NULL
    }
    environment(run) <- environment(raid_sources)   # don't ship this function's frame (and the cluster) to the workers
    specs <- lapply(full[todo], spec)
    if (length(todo) > 1 && workers > 1) {
      cl <- parallel::makeCluster(min(workers, length(todo))); on.exit(parallel::stopCluster(cl))
      wowsims_cluster_init(cl)
      parallel::clusterMap(cl, run, reqs, durs[todo], keys[todo], cache[todo], specs, MoreArgs = list(v = v),
                           .scheduling = "dynamic")
    } else Map(run, reqs, durs[todo], keys[todo], cache[todo], specs, MoreArgs = list(v = v))
    ws_stamp(cache[todo], unlist(keys[todo]), v$commit, "ran")
    saved[todo] <- lapply(cache[todo], function(f) readRDS(file.path(ws_dir, f)))
  }
  stats::setNames(lapply(saved, function(s) s$value), names(jobs))
}

# The raid warrior's character sheet as wowsims computes it (the statsheet helper), to describe the gear in numbers.
raid_sheet <- function(p = list()) wowsims_sheet(utils::modifyList(raid_defaults, p))
