# The book's sims run in a Claude Code cloud session, not on the home PC (cloud/README.md). On Windows (the home PC),
# a sim that isn't cached stops the render with its name instead of running, unless options(sims.local = TRUE). Off
# Windows (a cloud session) sims run as usual. Sourced by data/sim_cache.R and data/wowsims.R.
#
# Previews with options(wowsims.cached_only = TRUE) never reach this: they leave uncached wowsims jobs out instead.

sims_local_ok <- function() .Platform$OS.type != "windows" || isTRUE(getOption("sims.local"))

sims_offload_check <- function(what) {
  if (sims_local_ok()) return(invisible(TRUE))
  stop("not cached: ", paste(what, collapse = ", "), ". The book's sims run in a cloud session (eternal/cloud/README.md). ",
       "To run them on this PC anyway, set options(sims.local = TRUE) first.", call. = FALSE)
}
