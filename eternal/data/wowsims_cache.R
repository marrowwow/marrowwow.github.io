# The wowsims caches, and how they survive a wowsims update. Sourced by data/wowsims.R.
#
# Every wowsims result the book uses is cached in data/sim_cache/wowsims/ (cached_wowsims, wowsims_fights,
# cached_wowsims_many and raid_wowsims_many). A cache file holds:
#   key       a hash of what was asked: the setups, the rotation's lines, seeds, iterations, and the code that builds
#             the request and reads the result. Not the wowsims commit.
#   value     the result
#   produced  the wowsims version that ran it
#   probe     how to check it cheaply on another wowsims build (below), or NULL if the section opted out
# The ledger, data/sim_cache/wowsims/validated.tsv, records the wowsims commit each cache is validated for. A cache is
# used when its key matches and the ledger says it's validated for the locked commit (data/wowsims.lock). So a render
# with no wowsims update runs nothing that ran before.
#
# When wowsims_update(apply = TRUE) moves the lock from A to B, wowsims_revalidate() decides cache by cache whether B
# gives the same results as A:
#   1. If no file changed between A and B that the book's sims can reach (see wowsims_area(): the warrior, core
#      combat, the shared items, enchants, buffs and consumables, the protos and the item database), every cache valid
#      at A is stamped valid at B. Nothing runs.
#   2. Otherwise every cache valid at A runs its probe: a few of its own fights or iterations, with the same seeds.
#      wowsims is deterministic for a seed, so identical numbers mean the change didn't touch that setup, and the
#      cache is stamped valid at B. If any number differs, the cache is left stale and re-runs at the next render.
#      - Fight-by-fight caches (wowsims_fights) run the first ws_probe_fights fights of each setup on B and compare
#        them with the cached fights.
#      - Multi-iteration caches run ws_probe_iters iterations with the same seed on A's build and on B's (every
#        commit's build is kept) and compare the two.
#      - The book's warrior gets its bonus stats from the character sheet (book_bonus_stats), before the cache key is
#        known. One more probe calibrates a few setups on A and on B; if the sheet moved, every cache built that way
#        is stale.
#
# What a probe can't prove: it plays only the first few fights, or a few iterations. A change that only matters in a
# rare event (a proc that never happened in the probed fights, a longer fight, a path only some later execute phase
# reaches) passes the probe, and the cache keeps a result from before the change. A section whose numbers hang on such
# events can opt out with probe = FALSE in its cached_wowsims / wowsims_fights / cached_wowsims_many /
# raid_wowsims_many call: its cache then re-runs whenever anything the book's sims can reach changes.
# wowsims_update(apply = TRUE, force = TRUE) re-runs everything.

ws_dir <- "data/sim_cache/wowsims"
ws_ledger_file <- file.path(ws_dir, "validated.tsv")
ws_probe_fights <- 5    # fights per setup in a fight-by-fight cache's probe
ws_probe_iters  <- 20   # iterations in a multi-iteration cache's probe
ws_short <- function(x) substr(x, 1, 12)
# How many R processes run sims at once: options(wowsims.workers = n), else all cores but two (at most 12)
ws_workers <- function() getOption("wowsims.workers", max(1, min(12, parallel::detectCores() - 2)))

# ---- The ledger ------------------------------------------------------------------------------------------------------

ws_ledger <- function() {
  if (is.null(.wowsims$ledger)) {
    .wowsims$ledger <- if (file.exists(ws_ledger_file)) {
      utils::read.delim(ws_ledger_file, colClasses = "character", comment.char = "#", quote = "")
    } else data.frame(cache = character(0), key = character(0), version = character(0), how = character(0))
  }
  .wowsims$ledger
}
ws_ledger_save <- function(l) {
  l <- l[order(l$cache), c("cache", "key", "version", "how")]; rownames(l) <- NULL
  .wowsims$ledger <- l
  dir.create(ws_dir, recursive = TRUE, showWarnings = FALSE)
  con <- file(ws_ledger_file, "w"); on.exit(close(con))
  writeLines(c("# The wowsims commit each cache in this folder is validated for (data/wowsims_cache.R). Written by the",
               "# caches and by wowsims_update(); key and version are the first 12 characters of the hashes."), con)
  utils::write.table(l, con, sep = "\t", quote = FALSE, row.names = FALSE)
}
# Record caches (vectors of the same length, or recycled) as validated for `version` (a commit).
ws_stamp <- function(cache, key, version, how) {
  l <- ws_ledger()
  new <- data.frame(cache = cache, key = ws_short(key), version = ws_short(version), how = how)
  ws_ledger_save(rbind(l[!l$cache %in% cache, ], new))
}

# ---- Reading and writing a cache -------------------------------------------------------------------------------------

# The saved cache (list(key, value, produced, probe)) if it can be used with the locked wowsims, else NULL. `cache` is
# the file's path inside data/sim_cache/wowsims/.
ws_cache_read <- function(cache, key) {
  path <- file.path(ws_dir, cache)
  if (!file.exists(path)) return(NULL)
  saved <- readRDS(path)
  if (!identical(saved$key, key)) return(NULL)
  lock <- wowsims_ensure()$commit
  l <- ws_ledger(); i <- match(cache, l$cache)
  if (!is.na(i) && l$version[i] == ws_short(lock) && l$key[i] == ws_short(key)) return(saved)
  # Ran with the locked commit but missing from the ledger (a render stopped before writing it)
  if (identical(saved$produced$commit, lock)) { ws_stamp(cache, key, lock, "ran"); return(saved) }
  NULL
}
ws_cache_save <- function(cache, key, value, probe, version = wowsims_ensure()) {
  path <- file.path(ws_dir, cache); dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  saveRDS(list(key = key, value = value, produced = version, probe = probe), path)
}
ws_cache_write <- function(cache, key, value, probe) {
  ws_cache_save(cache, key, value, probe)
  ws_stamp(cache, key, wowsims_ensure()$commit, "ran")
  value
}

# ---- Probes ----------------------------------------------------------------------------------------------------------

# A cache's probe: its setups (defaults filled in, with the rotation's lines, so the probe doesn't depend on files that
# may have changed since), how to build their requests ("book": wowsims_request, "raid": raid_request), the runs to
# repeat (setup, seed, iterations, combat log, and for a fight-by-fight cache the cached fight to compare with, `ref`),
# and whether the setups' bonus stats came from the character sheet (book_wowsims).
ws_probe_spec <- function(setups, builder, jobs, calibrated = builder == "book") {
  setups <- lapply(setups, function(p) { p$apl_lines <- readLines(p$apl, warn = FALSE); p })
  list(setups = setups, builder = builder, jobs = jobs, calibrated = calibrated)
}
ws_probe_job <- function(setup, seed, iterations, log = FALSE, ref = NULL)
  list(setup = setup, seed = seed, iterations = iterations, log = log, ref = ref)
# The probe's runs, each with its setup and builder, ready to run on their own.
ws_probe_expand <- function(spec)
  lapply(spec$jobs, function(j) c(j[c("seed", "iterations", "log", "ref")], list(setup = spec$setups[[j$setup]], builder = spec$builder)))

# The probe of a multi-iteration run: ws_probe_iters iterations of its setup with its seed.
ws_probe_run_spec <- function(setup, builder) ws_probe_spec(list(setup), builder, list(ws_probe_job(1, setup$seed, ws_probe_iters)))

# The numbers a probe compares: a fight's summary (fight_summary's columns), or a run's DPS, actions and rage.
ws_norm_fight <- function(row) {
  row <- as.data.frame(row)[1, setdiff(names(row), c("setup", "fight")), drop = FALSE]
  lapply(as.list(row), function(x) if (is.list(x)) unname(as.numeric(x[[1]])) else unname(as.numeric(x)))
}
ws_norm_run <- function(out) {
  srt <- function(df) { df <- as.data.frame(df); df <- df[order(df$id, df$tag), ]; rownames(df) <- NULL; df }
  list(dps = out$dps, iterations = out$iterations, per_second = out$per_second,
       actions = srt(out$actions), rage = srt(out$rage))
}

ws_probe_exec <- function(job) {
  tryCatch({
    setup <- job$setup
    f <- tempfile(fileext = ".apl.siml"); writeLines(setup$apl_lines, f); on.exit(unlink(f))
    setup$apl <- f; setup$apl_lines <- NULL
    req <- if (identical(job$builder, "raid")) raid_request(setup) else wowsims_request(setup)
    req$simOptions <- list(iterations = job$iterations, randomSeed = job$seed, debugFirstIteration = isTRUE(job$log))
    out <- wowsims_exec(req, setup$duration, log = isTRUE(job$log))
    if (!is.null(job$ref)) ws_norm_fight(fight_summary(out, setup$duration)) else ws_norm_run(out)
  }, error = function(e) structure(conditionMessage(e), class = "ws_probe_error"))
}

# Use the build of another commit for `code`, in this session.
ws_with_build <- function(commit, code) {
  dir <- wowsims_build(commit)
  old <- list(.wowsims$version, .wowsims$bin_dir)
  on.exit({ .wowsims$version <- old[[1]]; .wowsims$bin_dir <- old[[2]] })
  .wowsims$version <- jsonlite::fromJSON(file.path(dir, "version.json"))[c("commit", "short", "date", "subject")]
  .wowsims$bin_dir <- dir
  force(code)
}

# Run probe jobs on the build of `commit`, on parallel workers.
ws_probe_runs <- function(jobs, commit, workers = ws_workers()) {
  if (!length(jobs)) return(list())
  if (length(jobs) <= 4 || workers <= 1) return(ws_with_build(commit, lapply(jobs, ws_probe_exec)))
  dir <- wowsims_build(commit)
  v <- jsonlite::fromJSON(file.path(dir, "version.json"))[c("commit", "short", "date", "subject")]
  cl <- parallel::makeCluster(min(workers, length(jobs))); on.exit(parallel::stopCluster(cl))
  wowsims_cluster_init(cl, v, dir)
  run <- function(job) ws_probe_exec(job); environment(run) <- globalenv()
  parallel::parLapplyLB(cl, jobs, run)
}

# The sheet calibration (book_bonus_stats) for a few setups like the book's: the phases' gear, Windfury, a talent
# change, and haste, expertise and weapon skill from gear. If any of these moves, every calibrated cache is stale.
ws_calibration <- function() {
  cases <- list(list(42, 1000, 0.20, 0.07, list()), list(58, 1300, 0.28, 0.07, list()),
                list(73, 1500, 0.32, 0.06, list()), list(58, 1300, 0.28, 0.07, list(raid_buffs = "windfury_totem")),
                list(58, 1300, 0.28, 0.07, list(talents = book_talents(11, 0))),
                list(42, 1000, 0.20, 0.00, list(weapon_skill = 5,
                                                bonus_stats = c(haste_rating = 100, expertise_rating = 50))))
  lapply(cases, function(a) book_wowsims(a[[1]], a[[2]], a[[3]], a[[4]], a[[5]])$bonus_stats)
}

# ---- Moving the lock -------------------------------------------------------------------------------------------------

# How caches are named in the report: the Stat Weights jobs and the raid runs are counted, not listed.
ws_cache_names <- function(caches) {
  if (!length(caches)) return("none")
  grp <- ifelse(grepl("/", caches), sub("/.*", "/", caches), sub("\\.rds$", "", caches))
  tab <- table(grp)
  paste(ifelse(grepl("/$", names(tab)), sprintf("%s (%d)", names(tab), tab), names(tab)), collapse = ", ")
}

# Called by wowsims_update(apply = TRUE) after `plan$to` is built and before the lock moves (see the top of this file).
# Returns a list: unchanged and changed caches, and how they were decided.
wowsims_revalidate <- function(plan, force = FALSE, workers = ws_workers()) {
  A <- plan$from; B <- plan$to
  l <- ws_ledger()
  here <- l$version == ws_short(A$commit) & file.exists(file.path(ws_dir, l$cache))
  caches <- l$cache[here]
  already <- sum(!here)
  how <- NA_character_; probe_note <- ""
  if (force) {
    same <- rep(FALSE, length(caches)); how <- "forced"
  } else if (!length(plan$reachable)) {
    same <- rep(TRUE, length(caches)); how <- "no reachable change"
  } else {
    how <- "probe"
    sims_offload_check("the probes of this wowsims update (run wowsims_update(apply = TRUE) in a cloud session)")
    t0 <- Sys.time()
    calib_same <- identical(ws_with_build(A$commit, ws_calibration()), ws_with_build(B$commit, ws_calibration()))
    specs <- lapply(caches, function(c) readRDS(file.path(ws_dir, c))$probe)
    same <- rep(NA, length(caches))
    same[vapply(specs, is.null, TRUE)] <- FALSE                                     # opted out of probing
    if (!calib_same) same[vapply(specs, function(s) isTRUE(s$calibrated), TRUE)] <- FALSE
    todo <- which(is.na(same))
    jobs <- unlist(lapply(specs[todo], ws_probe_expand), recursive = FALSE)
    owner <- rep(todo, vapply(specs[todo], function(s) length(s$jobs), 0L))
    fight <- vapply(jobs, function(j) !is.null(j$ref), TRUE)
    message(sprintf("Probing %d caches on %s: %d fights and %d short runs (the runs on %s too)%s", length(todo), B$short,
                    sum(fight), sum(!fight), A$short, if (calib_same) "" else "; the sheet calibration changed"))
    on_b <- ws_probe_runs(jobs, B$commit, workers)
    ref <- vector("list", length(jobs))
    ref[fight] <- lapply(jobs[fight], `[[`, "ref")
    ref[!fight] <- ws_probe_runs(jobs[!fight], A$commit, workers)
    ok <- mapply(function(a, b) !inherits(a, "ws_probe_error") && !inherits(b, "ws_probe_error") && identical(a, b),
                 on_b, ref)
    errs <- Filter(function(x) inherits(x, "ws_probe_error"), c(on_b, ref))
    if (length(errs)) message("  ", length(errs), " probe runs failed (counted as changed), e.g.: ", errs[[1]])
    if (length(todo)) same[todo] <- as.logical(tapply(ok, factor(owner, levels = todo), all))
    same[is.na(same)] <- FALSE   # a probe with no runs proves nothing
    probe_note <- sprintf(" (%.0f s)", as.numeric(difftime(Sys.time(), t0, units = "secs")))
  }
  if (any(same)) ws_stamp(caches[same], l$key[here][same], B$commit, how)
  changed <- caches[!same]
  message(sprintf("%s -> %s: %d commits, %d touch warrior/core/shared code; %s: %d unchanged, %d changed%s -> re-running at the next render: %s",
                  A$short, B$short, length(plan$commits), length(plan$touching),
                  if (how == "probe") "probes" else how, sum(same), sum(!same), probe_note, ws_cache_names(changed)))
  if (already) message("  (", already, " caches were already stale before this update and stay so)")
  invisible(list(unchanged = caches[same], changed = changed, how = how))
}
