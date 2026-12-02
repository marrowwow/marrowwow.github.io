# The setup every chapter shares. Each chapter's setup chunk starts with
#
#   source("data/book_setup.R")
#   book_use("rage", "gear")      # the shared parts it needs, from data/setup_<part>.R
#
# so any chapter renders on its own (Rscript data/preview_chapter.R 05b), as well as in the whole book.
#
# Each part runs once per R session. In a full render (every chapter knitted in one session, in rmd_files order) a
# part runs where the first chapter that needs it asks for it, which is where that code used to sit, so the book's
# order of evaluation, its random number stream and its output are unchanged. A later chapter that asks for the same
# part gets the objects already there.
#
#   rage        data/setup_rage.R       the logs and the Forever rage rates (Rage Generation), conv(), classic_k,
#                                       Unbridled Wrath's rate, and the fight simulator (data/fight_sim.R)
#   gear        data/setup_gear.R       the gear phases, the talent profiles and the rage blocks, ladder() (How Damage
#                                       Scales), with data/sim_cache.R, data/wowsims.R and data/flurry.R
#   crit        data/setup_crit.R       the crit grid and its helpers (Rage on Crit), for How the Rules Changed
#   abilities   data/setup_abilities.R  the phases' fight setups and the fights in our simulator (Abilities), for How
#                                       the Rules Changed

if (!exists(".book_parts")) {
  .book_parts <- character(0)
  library(tidyverse)
  knitr::opts_chunk$set(echo = FALSE, message = FALSE, warning = FALSE)
  source("theme/charts.R")  # the book's chart theme and Warrior palette (matches the site's colours)
  # Every plot in the book starts its value axis at 0, so differences aren't exaggerated. This wraps
  # ggplot() for all chapters; plots whose values are on the x axis set that separately.
  ggplot <- function(...) ggplot2::ggplot(...) + ggplot2::expand_limits(y = 0)
}

# Source data/setup_<part>.R for each part not loaded yet in this session, in the order given.
book_use <- function(...) {
  for (part in c(...)) {
    if (part %in% .book_parts) next
    .book_parts <<- c(.book_parts, part)
    source(file.path("data", paste0("setup_", part, ".R")))
  }
  invisible(NULL)
}
