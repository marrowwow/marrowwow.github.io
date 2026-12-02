# Which wowsims the book uses, and how it moves to a newer one. Sourced by data/wowsims.R.
#
#   data/wowsims.lock           the wowsims commit the book is simmed with. Rendering only ever uses this commit: it
#                               never fetches, and it builds the commit if no binary for it exists yet.
#   wowsims_ensure()            reads the lock and makes sure wowsimcli is built from that commit (once per R session)
#   wowsims_update()            fetches wowsims and shows what changed since the lock; nothing else
#   wowsims_update(apply=TRUE)  also builds the new commit, checks which caches it changes, and moves the lock
#   Rscript data/wowsims_update.R [--apply] [--to REF] [--force]   the same from a shell
#
# The builds don't touch the clone's checkout (the gear sim keeps its own master and bin/wowsimcli.exe there). Each
# commit is built once, from a detached worktree of the clone, into its own folder:
#   <pinned>/<commit>/wowsimcli.exe, wowsimcli-statsheet.exe, version.json
# where <pinned> is WOWSIMS_PINNED, or wowsims-pinned next to the clone. Building needs Go, protoc and protoc-gen-go,
# as wow-sim-tools/wowsims_update.ps1 does.

wowsims_lock_path <- "data/wowsims.lock"
wowsims_pinned_root <- function()
  normalizePath(Sys.getenv("WOWSIMS_PINNED", file.path(dirname(wowsims_repo()), "wowsims-pinned")), "/", mustWork = FALSE)
wowsims_pinned_dir <- function(commit) file.path(wowsims_pinned_root(), commit)

# The lock: commit, short, date, subject (a DCF file, one field per line).
wowsims_lock <- function(path = wowsims_lock_path) {
  if (!file.exists(path)) stop(path, " is missing; it names the wowsims commit the book uses", call. = FALSE)
  lines <- grep("^[a-z]+: ", readLines(path, warn = FALSE), value = TRUE)   # "field: value"; # lines are comments
  v <- stats::setNames(as.list(sub("^[a-z]+: ", "", lines)), sub(": .*", "", lines))
  if (is.null(v$commit) || !grepl("^[0-9a-f]{40}$", v$commit)) stop(path, " has no full commit hash", call. = FALSE)
  v[c("commit", "short", "date", "subject")]
}
wowsims_write_lock <- function(v, path = wowsims_lock_path) {
  lines <- c("# The wowsims commit the book is simmed with. Move it with wowsims_update(apply = TRUE) (data/wowsims_version.R),",
             "# not by hand: the update also re-validates the caches in data/sim_cache/wowsims/.",
             sprintf("%s: %s", c("commit", "short", "date", "subject"), unlist(v[c("commit", "short", "date", "subject")])))
  writeLines(lines, path, useBytes = TRUE)
}

wowsims_git <- function(..., repo = wowsims_repo(), status_ok = FALSE) {
  out <- suppressWarnings(system2("git", c("-C", shQuote(repo), ...), stdout = TRUE, stderr = TRUE))
  st <- attr(out, "status")
  if (!status_ok && !is.null(st) && st != 0)
    stop("git ", paste(c(...), collapse = " "), " failed:\n", paste(out, collapse = "\n"), call. = FALSE)
  out
}
# The full hash, date and subject of a commit (or ref) in the clone; NULL if the clone doesn't have it.
wowsims_commit_info <- function(ref) {
  out <- wowsims_git("log", "-1", "--format=%H%x09%cs%x09%s", paste0(ref, "^{commit}"), "--", status_ok = TRUE)
  if (!is.null(attr(out, "status")) || !length(out)) return(NULL)
  f <- strsplit(out[[1]], "\t", fixed = TRUE)[[1]]
  list(commit = f[1], short = substr(f[1], 1, 7), date = f[2], subject = paste(f[-(1:2)], collapse = "\t"))
}

# Make sure the binaries for `commit` exist, building them if not. Returns the folder. Stops if the clone doesn't have
# the commit (run wowsims_update() to fetch it) or if a build fails; a half-built folder is never left looking done.
wowsims_build <- function(commit, force = FALSE) {
  out <- wowsims_pinned_dir(commit)
  done <- file.path(out, "version.json")
  if (!force && file.exists(done) && all(file.exists(file.path(out, c("wowsimcli.exe", "wowsimcli-statsheet.exe")))))
    return(out)
  info <- wowsims_commit_info(commit)
  if (is.null(info)) stop("the wowsims clone (", wowsims_repo(), ") doesn't have commit ", commit,
                          "; run wowsims_update() to fetch it", call. = FALSE)
  message("Building wowsimcli @", info$short, " into ", out, " (once per commit)")

  # Go, protoc (winget Google.Protobuf) and protoc-gen-go (go install) may not be on R's PATH.
  extra <- c("C:/Program Files/Go/bin", file.path(Sys.getenv("USERPROFILE"), "go", "bin"),
             Sys.glob(file.path(Sys.getenv("LOCALAPPDATA"), "Microsoft/WinGet/Packages/Google.Protobuf_*/bin")))
  old_path <- Sys.getenv("PATH"); on.exit(Sys.setenv(PATH = old_path), add = TRUE)
  Sys.setenv(PATH = paste(c(extra[dir.exists(extra)], old_path), collapse = .Platform$path.sep))
  run <- function(cmd, args, wd, what) {
    owd <- setwd(wd); on.exit(setwd(owd))
    res <- suppressWarnings(system2(cmd, args, stdout = TRUE, stderr = TRUE))
    if (!is.null(attr(res, "status")) && attr(res, "status") != 0)
      stop(what, " failed for wowsims @", info$short, ":\n", paste(utils::tail(res, 30), collapse = "\n"), call. = FALSE)
  }

  # One detached worktree of the clone, reused for every build, so Go's build cache stays warm.
  src <- file.path(wowsims_pinned_root(), "_src")
  dir.create(wowsims_pinned_root(), recursive = TRUE, showWarnings = FALSE)
  if (!dir.exists(file.path(src))) {
    wowsims_git("worktree", "prune")
    wowsims_git("worktree", "add", "--detach", "--force", shQuote(src), info$commit)
  } else {
    wowsims_git("checkout", "--detach", "--force", info$commit, repo = src)
    wowsims_git("clean", "-fdxq", repo = src)
  }
  protos <- paste0("./proto/", list.files(file.path(src, "proto"), pattern = "\\.proto$"))
  run("protoc", c("--proto_path=./proto",
                  "--go_opt=Mgoogle/protobuf/descriptor.proto=google.golang.org/protobuf/types/descriptorpb",
                  "--go_out=./sim/core", protos), src, "protoc")
  tmp <- paste0(out, ".building"); unlink(tmp, recursive = TRUE); dir.create(tmp, recursive = TRUE)
  run("go", c("build", "--tags=with_db", "-o", shQuote(file.path(tmp, "wowsimcli.exe")), "./cmd/wowsimcli"), src, "go build")
  # The character-sheet helper (data/wowsims/statsheet, a copy of wow-sim-tools/statsheet kept in this repo for the cloud), built against the same commit from a copy, so the shared
  # tools folder's go.mod isn't edited.
  sheet <- file.path(tmp, "statsheet-src"); dir.create(sheet)
  file.copy(list.files(normalizePath("data/wowsims/statsheet", "/"), full.names = TRUE, pattern = "\\.(go|mod)$"), sheet)
  file.copy(file.path(src, "go.sum"), file.path(sheet, "go.sum"), overwrite = TRUE)
  run("go", c("mod", "edit", paste0("-replace=github.com/wowsims/forever=", normalizePath(src, "/"))), sheet, "go mod edit (statsheet)")
  run("go", c("build", "--tags=with_db", "-o", shQuote(file.path(tmp, "wowsimcli-statsheet.exe")), "."), sheet, "statsheet build")
  unlink(sheet, recursive = TRUE)
  writeLines(jsonlite::toJSON(c(info, built_at = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")), auto_unbox = TRUE),
             file.path(tmp, "version.json"), useBytes = TRUE)
  unlink(out, recursive = TRUE)
  if (!file.rename(tmp, out)) stop("could not move the build into ", out, call. = FALSE)
  out
}

# Read the lock and use the binaries built from it (building them if needed). Once per R session; never fetches.
# Returns the version (commit, short, date, subject) that results carry.
wowsims_ensure <- function() {
  if (!is.null(.wowsims$version)) return(.wowsims$version)
  lock <- wowsims_lock()
  dir <- wowsims_build(lock$commit)
  v <- jsonlite::fromJSON(file.path(dir, "version.json"))
  if (!identical(v$commit, lock$commit)) stop("the build in ", dir, " is from ", v$short, ", not the locked ", lock$short, call. = FALSE)
  .wowsims$bin_dir <- dir
  .wowsims$version <- v[c("commit", "short", "date", "subject")]
}

# ---- Updating ----------------------------------------------------------------------------------------------------------

# Where a changed wowsims file sits, for the update's report and for the triage in wowsims_update(): "warrior", "core"
# (combat, the attack table, auras, stats, the SIML parser and the CLI), "shared" (items, enchants, buffs, consumables
# and the APL code that every class uses), "proto", "data" (the item and spell database), "other class", or "outside"
# (the web UI, docs, tests, tooling). The book's sims can only be changed by the first five.
wowsims_area <- function(files) {
  classes <- c("druid", "hunter", "mage", "paladin", "priest", "rogue", "shaman", "warlock")
  top <- sub("/.*", "", files)
  sim <- ifelse(top == "sim", sub("^sim/([^/]+).*", "\\1", files), "")
  out <- rep("outside", length(files))
  out[sim == "warrior"] <- "warrior"
  out[sim %in% classes] <- "other class"
  out[sim %in% c("core", "siml", "lib", "encounters") | top == "cmd" | files %in% c("go.mod", "go.sum")] <- "core"
  out[sim %in% c("common", "register_all.go")] <- "shared"
  out[top == "proto"] <- "proto"
  out[grepl("^assets/(database|db_inputs|enchants)/", files)] <- "data"
  # Go tests never change a result
  out[grepl("_test\\.go$", files)] <- "outside"
  out
}
wowsims_reachable_areas <- c("warrior", "core", "shared", "proto", "data")

# Fetch wowsims and report what changed between the lock and `to` (origin/master by default): the commits, and the
# files changed, grouped by where they sit. With apply = TRUE it then builds `to`, works out which caches the change
# can affect (see wowsims_revalidate()), and moves the lock. force = TRUE treats every cache as changed (a full
# refresh: every wowsims sim re-runs at the next render).
wowsims_update <- function(to = "origin/master", apply = FALSE, force = FALSE, fetch = TRUE) {
  if (fetch) { message("Fetching wowsims..."); wowsims_git("fetch", "--quiet", "origin") }
  lock <- wowsims_lock()
  new <- wowsims_commit_info(to)
  if (is.null(new)) stop("no commit ", to, " in the wowsims clone", call. = FALSE)
  if (identical(new$commit, lock$commit) && !force) {
    message("wowsims is locked at ", lock$short, " (", lock$date, "), which is ", to, "; nothing to do")
    return(invisible(NULL))
  }
  range <- paste0(lock$commit, "..", new$commit)
  commits <- wowsims_git("log", "--no-merges", "--format=%h%x20%s", range)
  files <- wowsims_git("diff", "--name-only", lock$commit, new$commit)
  area <- wowsims_area(files)
  reach <- files[area %in% wowsims_reachable_areas]
  # The commits that touch any of them (one log with each commit's files, rather than every path on the command line)
  log <- wowsims_git("log", "--no-merges", "--name-only", "--format=@@%h%x20%s", range)
  head_of <- cumsum(startsWith(log, "@@"))
  hits <- tapply(log, head_of, function(x) any(x[-1] %in% reach))
  touching <- sub("^@@", "", log[startsWith(log, "@@")][as.logical(hits)])
  message(sprintf("wowsims %s..%s (%s -> %s): %d commits, %d of them touch what the book's sims can reach",
                  lock$short, new$short, lock$date, new$date, length(commits), length(touching)))
  if (length(files)) {
    tab <- table(factor(area, levels = c(wowsims_reachable_areas, "other class", "outside")))
    message("  files changed: ", paste(sprintf("%s %d", names(tab), tab)[tab > 0], collapse = ", "))
  }
  if (length(reach)) message("  reachable files:\n", paste0("    ", reach, " [", area[area %in% wowsims_reachable_areas], "]", collapse = "\n"))
  if (length(touching)) message("  commits touching them:\n", paste0("    ", touching, collapse = "\n"))
  plan <- list(from = lock, to = new, commits = commits, files = files, area = area, reachable = reach, touching = touching)
  if (!apply) {
    message("The lock stays at ", lock$short, ". wowsims_update(apply = TRUE",
            if (to != "origin/master") sprintf(', to = "%s"', to), ") builds ", new$short, ", checks the caches and moves the lock.")
    return(invisible(plan))
  }
  wowsims_build(new$commit)
  report <- wowsims_revalidate(plan, force = force)
  wowsims_write_lock(new)
  .wowsims$version <- NULL; .wowsims$bin_dir <- NULL   # the next wowsims_ensure() picks up the new lock
  message("Locked wowsims at ", new$short, " (", new$date, "): ", new$subject)
  invisible(c(plan, list(report = report)))
}
