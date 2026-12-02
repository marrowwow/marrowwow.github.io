# Render one chapter on its own, for a quick look. Run from eternal/:
#
#   Rscript data/preview_chapter.R 05b          (a chapter by the start of its file name: 05b-stat-weights.Rmd)
#   Rscript data/preview_chapter.R rotation     (or by any part of it)
#
# The chapter is rendered with the preamble (index.Rmd) into _preview/<chapter>/, with the book's layout and theme.
# Each chapter sources what it shares with the others (data/book_setup.R), so it renders the same as in the whole book;
# links to other chapters don't resolve. Runs no new wowsims sims for the Stat Weights and raid runs
# (options(wowsims.cached_only = TRUE)): anything not cached yet is left blank.
args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 1) stop("usage: Rscript data/preview_chapter.R <chapter>, e.g. 05b or rotation", call. = FALSE)
files <- yaml::read_yaml("_bookdown.yml")$rmd_files
hit <- files[startsWith(files, args[[1]])]
if (!length(hit)) hit <- files[grepl(args[[1]], files, fixed = TRUE)]
if (length(hit) != 1) stop("'", args[[1]], "' matches ", length(hit), " chapters: ", paste(hit, collapse = ", "), call. = FALSE)
name <- sub("\\.Rmd$", "", hit)

options(wowsims.cached_only = TRUE)
config <- sprintf("_preview_%s.yml", name)   # *.yml files are ignored by git
writeLines(c(sprintf('book_filename: "preview_%s"', name), sprintf('rmd_files: ["index.Rmd", "%s"]', hit),
             sprintf('output_dir: "_preview/%s"', name), "delete_merged_file: true"), config)
on.exit(unlink(config))
t0 <- Sys.time()
out <- bookdown::render_book("index.Rmd", "bookdown::bs4_book", config_file = config, quiet = TRUE)
message(sprintf("Rendered %s in %.0f s: %s", hit, as.numeric(difftime(Sys.time(), t0, units = "secs")), normalizePath(out)))
