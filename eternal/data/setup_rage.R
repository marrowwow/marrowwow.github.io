# The Rage Generation chapter's data, used by most of the book (see data/book_setup.R): the logs, the measured Forever
# rage rates, Classic's rage constants, the fight simulator and Unbridled Wrath's proc rate.
clusters <- read_csv("data/derived/swing_clusters.csv")
swings   <- read_csv("data/derived/swings.csv")
energize <- read_csv("data/derived/energize.csv")
procs    <- read_csv("data/derived/procs.csv")
ubw_hand <- read_csv("data/derived/ubw_by_hand.csv")
ubw5     <- filter(procs, ubw_rank == 5)
ubw_rate <- sum(ubw5$ubw_procs) / sum(ubw5$landed_white)   # Unbridled Wrath proc rate at 5/5
meta     <- yaml::read_yaml("data/logs/metadata.yaml")

conv <- function(lvl) 0.0091107836 * lvl^2 + 3.225598133 * lvl + 4.2652911
# Classic (1.12) rage per point of damage, divided by C. Kalgan's blue post (2006), ClassicSim and WarriorSim
# all use 7.5. The Classic compendium used 15, which gave Classic twice its real rage.
classic_k <- 7.5
source("data/fight_sim.R")  # the talent profiles (`forever_talents`) and the fight simulator, shared with the later chapters

# Speed and hand for each swing: the posted weapon speed nearest to the measured swing interval,
# and main vs off hand from the rate (off-hand rates are about half the main-hand ones).
weapons <- map_dfr(meta, ~ tibble(file = .x$file, speed = map_dbl(.x$equipped_weapons, "speed"),
                                  weapon = map_chr(.x$equipped_weapons, "name")))
cl <- clusters %>%
  mutate(speed = map2_dbl(file, swing_interval_median,
                          ~ { s <- weapons$speed[weapons$file == .x]; s[which.min(abs(s - .y))] }),
         rate  = mean_gain / speed,
         hand  = case_when(setup == "two_hand" ~ "Two-hand", rate > 2.5 ~ "Main hand", TRUE ~ "Off hand"))

obs <- swings %>% filter(!capped) %>%
  mutate(gain = gain / 10) %>%
  left_join(cl %>% select(file, lo = mean_gain, speed, hand), by = "file", relationship = "many-to-many") %>%
  filter(abs(gain - lo) <= 0.2) %>%
  left_join(weapons, by = c("file", "speed")) %>%
  mutate(classic = classic_k * damage / conv(level),
         group   = paste0(character, ", ", hand, " ", speed))

fmt_p <- function(p) format.pval(p, digits = 2, eps = 1e-10)

# The measured Forever rates, used by the later chapters: rage per second of weapon speed for each hand.
forever_mh <- with(filter(obs, hand == "Main hand"), mean(gain / speed))
forever_oh <- with(filter(obs, hand == "Off hand"),  mean(gain / speed))
forever_dw <- forever_mh + forever_oh          # no talents
# Rage per second of weapon speed for every logged swing, which the simulations draw from
forever_draws <- list(MH = with(filter(obs, hand == "Main hand"), gain / speed),
                      OH = with(filter(obs, hand == "Off hand"),  gain / speed))

# Unbridled Wrath at each talent rank: landed white hits and procs (Rage Generation, Known Bugs)
ubw <- procs %>% filter(!is.na(ubw_rank)) %>%
  group_by(rank = ubw_rank) %>%
  summarise(n = sum(landed_white), k = sum(ubw_procs), .groups = "drop")

# Best estimate of the chance per talent point, assuming each point adds the same chance
# (maximum likelihood over all ranks together).
per_point <- optimize(function(q) -sum(dbinom(ubw$k, ubw$n, pmin(q * ubw$rank, 1), log = TRUE)),
                      c(0.01, 0.2))$minimum
