# The Consumables chapter's wowsims runs, for the raid warrior (data/wowsims.R, "The raid warrior").
#
# Three kinds of run, all on the same fights (one fixed seed), so a difference between two runs is the consumable's effect:
#   single   the raid warrior with no consumables at all, plus one consumable: what it's worth on its own
#   kit      the raid warrior's full kit (raid_defaults$consumables) with one slot taken out or swapped: what each slot is
#            worth next to the others, which is less than on its own when they add the same thing
#   stack    pairs that share a wowsims group (only the first counts) or don't, to show what stacks
#
# The candidate list and the groups follow the auction-watch app's consumables study (gear-sim/consumes_study.py and
# consumes_kit.py, 2026-11-21), which simmed every consumable on Marrow's own gear. These runs repeat it on the book's
# raid warrior and the locked wowsims commit, so the chapter matches the Rotation chapter.
#
# Which consumables stack is wowsims' rule (sim/core/consumes.go, selectedConsumableIDs): every consumable has a group
# (assets/database/db.json, groupKey), and of each group only the first one listed counts. Food, flask and the two
# weapon imbues are one slot each, and every potion shares one 2-minute cooldown (spell category 4).
source("data/wowsims.R")

# The chapter's kit, the best one these runs found without a flask (Mongoose, Greater Strength, Winterfall Firewater,
# a Strength food, Mighty Rage, dense stones), by slot, so a kit run can take one slot out or swap it. It differs from
# the raid warrior's own kit (raid_defaults$consumables, which the Rotation chapter uses) in one slot: Ferocity in place
# of Greater Strength, whose Agility doesn't count next to Mongoose's (one Agility from elixirs and scrolls).
kit_slots <- list(
  crit     = "elixir elixir_of_the_mongoose",
  strength = "elixir elixir_of_greater_strength",
  ap       = "elixir winterfall_firewater",
  food     = "food smoked_desert_dumplings",
  potion   = "resource_pot mighty_rage_potion",
  imbues   = c("mh_imbue dense_weightstone", "oh_imbue dense_sharpening_stone"))

# SIML lines with one keyword each: lines that share a keyword (two elixirs, two scrolls) merged into one
merge_lines <- function(ls) {
  key <- sub(" .*", "", ls)
  unname(vapply(unique(key), function(k) paste(k, paste(sub("^[^ ]+ ", "", ls[key == k]), collapse = ", ")), ""))
}
kit_lines <- function(slots) merge_lines(unlist(slots, use.names = FALSE))

# The candidates: chapter group, name, SIML lines (alone), and the kit slot it can fill
cand <- function(group, name, lines, slot = NA_character_) tibble::tibble(group = group, name = name, lines = list(lines), slot = slot)
cons_candidates <- dplyr::bind_rows(
  cand("Crit elixir", "Elixir of the Mongoose", "elixir elixir_of_the_mongoose", "crit"),
  cand("Crit elixir", "Elixir of the Grizzly", "elixir elixir_of_the_grizzly", "crit"),
  cand("Crit elixir", "Elixir of the Owl", "elixir elixir_of_the_owl", "crit"),
  cand("Strength elixir", "Elixir of Ferocity", "elixir elixir_of_ferocity", "strength"),
  cand("Strength elixir", "Elixir of Greater Strength", "elixir elixir_of_greater_strength", "strength"),
  cand("Strength elixir", "Elixir of Brute Force", "elixir elixir_of_brute_force", "strength"),
  cand("Agility elixir", "Elixir of Greater Agility", "elixir elixir_of_greater_agility", "agility"),
  cand("Agility elixir", "Elixir of Cunning", "elixir elixir_of_cunning", "agility"),
  cand("Attack power elixir", "Winterfall Firewater", "elixir winterfall_firewater", "ap"),
  cand("Attack power elixir", "Distilled Firewater", "elixir distilled_firewater", "ap"),
  cand("Scroll", "Scroll of Strength IV", "extra scroll_of_strength_iv", "scroll_str"),
  cand("Scroll", "Scroll of Agility IV", "extra scroll_of_agility_iv", "scroll_agi"),
  cand("Food", "Smoked Desert Dumplings", "food smoked_desert_dumplings", "food"),
  cand("Food", "Bear Bruscitti", "food bear_bruscitti", "food"),
  cand("Food", "Steaming Stag Steak", "food steaming_stag_steak", "food"),
  cand("Food", "Flank au Poivre", "food flank_au_poivre", "food"),
  cand("Food", "Swiftstrike Steak", "food swiftstrike_steak", "food"),
  cand("Food", "Mightfish Steak", "food mightfish_steak", "food"),
  cand("Food", "Poached Sunscale Salmon", "food poached_sunscale_salmon", "food"),
  cand("Food", "Grilled Squid", "food grilled_squid", "food"),
  cand("Food", "Dragonbreath Chili", "food dragonbreath_chili", "food"),
  cand("Weapon", "Dense weightstone + sharpening stone", c("mh_imbue dense_weightstone", "oh_imbue dense_sharpening_stone"), "imbues"),
  cand("Weapon", "Solid weightstone + sharpening stone", c("mh_imbue solid_weightstone", "oh_imbue solid_sharpening_stone"), "imbues"),
  cand("Weapon", "Frost Oil on both", c("mh_imbue frost_oil", "oh_imbue frost_oil"), "imbues"),
  cand("Weapon", "Shadow Oil on both", c("mh_imbue shadow_oil", "oh_imbue shadow_oil"), "imbues"),
  cand("Potion", "Mighty Rage Potion", "resource_pot mighty_rage_potion", "potion"),
  cand("Potion", "Great Rage Potion", "resource_pot great_rage_potion", "potion"),
  cand("Potion", "Major Frenzy Potion", "offensive_pot major_frenzy_potion", "potion"),
  cand("Potion", "Dragonfire Potion", "offensive_pot dragonfire_potion", "potion"),
  cand("Potion", "Caustic Smog Potion", "offensive_pot caustic_smog_potion", "potion"),
  cand("Flask", "Flask of Natural Aggression", "flask flask_of_natural_aggression", "flask"),
  cand("Flask", "Flask of Natural Accuracy", "flask flask_of_natural_accuracy", "flask"),
  cand("Flask", "Flask of Natural Precision", "flask flask_of_natural_precision", "flask"),
  cand("Flask", "Flask of Natural Swiftness", "flask flask_of_natural_swiftness", "flask"))

# The kit runs: the full kit, each kit slot taken out, each candidate swapped into (or added to) the kit
cons_kit_runs <- function() {
  full <- list(kind = "kit", test = "full", name = "Full kit", lines = kit_lines(kit_slots))
  without <- lapply(names(kit_slots), function(s)
    list(kind = "kit", test = "without", slot = s, name = paste("without", s), lines = kit_lines(kit_slots[setdiff(names(kit_slots), s)])))
  swaps <- lapply(seq_len(nrow(cons_candidates)), function(i) {
    x <- cons_candidates[i, ]; sl <- kit_slots
    sl[[x$slot]] <- x$lines[[1]]
    list(kind = "kit", test = "swap", slot = x$slot, name = x$name, lines = kit_lines(sl))
  })
  other <- list(
    list(kind = "kit", test = "other", name = "Raid warrior's kit (Ferocity, Dumplings)", lines = raid_defaults$consumables),
    list(kind = "kit", test = "other", name = "Grizzly + Greater Agility kit",
         lines = kit_lines(modifyList(kit_slots, list(crit = "elixir elixir_of_the_grizzly", strength = "elixir elixir_of_greater_agility")))),
    list(kind = "kit", test = "other", name = "Full kit + both scrolls",
         lines = kit_lines(c(kit_slots, list(scrolls = c("extra scroll_of_strength_iv", "extra scroll_of_agility_iv"))))))
  c(list(full), without, swaps, other)
}

# What stacks: pairs from one wowsims group (only the first counts) and from different groups (both count)
cons_stack_runs <- function() {
  s <- function(name, lines) list(kind = "stack", test = "stack", name = name, lines = lines)
  list(
    s("Mongoose + Grizzly (one group)", "elixir elixir_of_the_mongoose, elixir_of_the_grizzly"),
    s("Ferocity + Greater Strength (one group)", "elixir elixir_of_ferocity, elixir_of_greater_strength"),
    s("Greater Strength + Scroll of Strength IV", c("elixir elixir_of_greater_strength", "extra scroll_of_strength_iv")),
    s("Greater Agility + Scroll of Agility IV", c("elixir elixir_of_greater_agility", "extra scroll_of_agility_iv")),
    s("Mongoose + Greater Agility", "elixir elixir_of_the_mongoose, elixir_of_greater_agility"),
    s("Winterfall + Distilled Firewater (one group)", "elixir winterfall_firewater, distilled_firewater"))
}

cons_runs <- function() {
  singles <- lapply(seq_len(nrow(cons_candidates)), function(i)
    list(kind = "single", test = "single", group = cons_candidates$group[i], slot = cons_candidates$slot[i],
         name = cons_candidates$name[i], lines = cons_candidates$lines[[i]]))
  c(list(list(kind = "none", test = "none", name = "No consumables", lines = character(0))),
    singles, cons_kit_runs(), cons_stack_runs())
}

# Run every setup (cached) and return list(results, sources, version). results: one row per run with its DPS, the
# DPS over no consumables (`over_none`) and over the full kit (`over_kit`), and the error of the mean.
consumables_results <- function(iterations = raid_defaults$iterations, seed = raid_defaults$seed) {
  rs <- cons_runs()
  key <- vapply(rs, function(x) stable_hash(sort(x$lines, method = "radix")), "")
  u <- which(!duplicated(key))
  jobs <- stats::setNames(lapply(u, function(i) list(consumables = rs[[i]]$lines, iterations = iterations, seed = seed)),
                          paste0("cons_", substr(key[u], 1, 12), "_i", iterations, "_s", seed))
  res <- raid_wowsims_many(jobs)
  res <- stats::setNames(res, key[u])[key]
  g <- function(x, f) if (is.null(x[[f]])) NA_character_ else x[[f]]
  results <- purrr::map2_dfr(rs, res, function(x, r) tibble::tibble(
    kind = x$kind, test = x$test, group = g(x, "group"), slot = g(x, "slot"), name = x$name,
    lines = paste(x$lines, collapse = "; "),
    dps = if (is.null(r)) NA_real_ else r$dps[["mean"]],
    error_of_mean = if (is.null(r)) NA_real_ else r$dps[["sd"]] / sqrt(r$iterations)))
  none <- results$dps[results$kind == "none"]; kit <- results$dps[results$test == "full"]
  results <- dplyr::mutate(results, over_none = dps - none, over_kit = dps - kit, pct_over_none = dps / none - 1)
  sources <- purrr::map2_dfr(rs, res, function(x, r) if (!is.null(r)) dplyr::mutate(r$sources, name = x$name, kind = x$kind, .before = 1))
  done <- Filter(Negate(is.null), res)
  list(results = results, sources = sources, version = if (length(done)) done[[1]]$version else wowsims_ensure())
}
