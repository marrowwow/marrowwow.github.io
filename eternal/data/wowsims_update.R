# Move the book to a newer wowsims, from a shell (run from eternal/):
#
#   Rscript data/wowsims_update.R                 fetch, and show what changed since data/wowsims.lock
#   Rscript data/wowsims_update.R --apply         also build it, check the caches, and move the lock
#   Rscript data/wowsims_update.R --to <ref>      a commit or branch other than origin/master
#   Rscript data/wowsims_update.R --apply --force treat every cache as changed (a full refresh)
#   Rscript data/wowsims_update.R --no-fetch      use what the clone already has
#
# See wowsims_update() in data/wowsims_version.R.
args <- commandArgs(trailingOnly = TRUE)
to <- if ("--to" %in% args) args[[which(args == "--to") + 1]] else "origin/master"
suppressMessages(library(tidyverse))
source("data/wowsims.R")
wowsims_update(to = to, apply = "--apply" %in% args, force = "--force" %in% args, fetch = !"--no-fetch" %in% args)
