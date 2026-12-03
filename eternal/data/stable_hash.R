# stable_hash(x): a hash of an R object that is the same on every machine, so a sim cached in one place (a cloud
# session on Linux) is found by a render in another (the home PC on Windows), whatever their versions of R and its
# packages. Every cache key in the book goes through it (data/sim_cache.R, data/wowsims.R, data/wowsims_cache.R).
#
# rlang::hash(x) on its own isn't enough: it hashes R's binary serialization of x, and deparse(f), which the keys used
# for code, is formatted differently by different versions of R. stable_hash writes x out in its own text form first
# and hashes that text's UTF-8 bytes:
#   - code (functions, calls, the braces given to cached_sim) as its parse tree: the same source gives the same tree in
#     every version of R, however R would print it. A function is its arguments and body, not its environment; source
#     references (srcref) are left out.
#   - numbers (doubles) to 12 significant digits, with -0 as 0: arithmetic can differ in the last bits between
#     machines, and those bits never reach a sim's result. Integers, logicals and strings exactly (strings as UTF-8).
#   - attributes sorted by name, without automatic row names (1..n), so two equal tables hash the same however they
#     were built.
# An environment, external pointer or S4 object stops with an error: it has no text form that would be the same
# everywhere, so it can't be part of a key.

stable_repr <- function(x) {
  out <- character(0)
  add <- function(...) out[[length(out) + 1L]] <<- paste0(...)
  str <- function(s) {   # length-prefixed, so no string can run into the next token
    s <- enc2utf8(as.character(s))
    ifelse(is.na(s), "NA", paste0(nchar(s, type = "bytes"), ":", s))
  }
  num <- function(v) {
    v <- signif(v, 12); v[!is.na(v) & v == 0] <- 0
    ifelse(is.na(v), ifelse(is.nan(v), "NaN", "NA"), sprintf("%.11e", v))
  }
  attrs <- function(x, skip = character(0)) {
    a <- attributes(x)
    a <- a[setdiff(names(a), c(skip, "srcref", "srcfile", "wholeSrcref"))]
    rn <- a[["row.names"]]
    if (!is.null(rn) && is.numeric(rn) && (identical(as.integer(rn), seq_len(length(rn))) || (length(rn) == 2 && is.na(rn[1]))))
      a[["row.names"]] <- NULL
    if (length(a)) { add("@", length(a)); for (n in sort(names(a), method = "radix")) { add("a", str(n)); walk(a[[n]]) } }
  }
  walk <- function(x) {
    switch(typeof(x),
      "NULL"      = add("N"),
      symbol      = add("s", str(as.character(x))),
      logical     = { add("L", length(x), "[", paste(ifelse(is.na(x), "NA", ifelse(x, "T", "F")), collapse = ","), "]"); attrs(x) },
      integer     = { add("I", length(x), "[", paste(ifelse(is.na(x), "NA", as.character(x)), collapse = ","), "]"); attrs(x) },
      double      = { add("D", length(x), "[", paste(num(x), collapse = ","), "]"); attrs(x) },
      complex     = { add("C", length(x), "[", paste(num(Re(x)), num(Im(x)), sep = "i", collapse = ","), "]"); attrs(x) },
      character   = { add("S", length(x), "[", paste(str(x), collapse = ","), "]"); attrs(x) },
      raw         = { add("R", length(x), "[", paste(as.character(x), collapse = ""), "]"); attrs(x) },
      list        = , expression = {
        add(if (is.expression(x)) "E" else "V", length(x), "[")
        for (el in as.list(x)) walk(el)   # as.list keeps NULL elements
        add("]"); attrs(x)
      },
      pairlist    = {
        add("P", length(x), "[")
        nm <- names(x); if (is.null(nm)) nm <- rep("", length(x))
        for (i in seq_along(x)) {
          add("n", str(nm[i]))
          # A formal argument without a default is the empty symbol (tested in place: it can't be put in a variable)
          if (is.symbol(x[[i]]) && !nzchar(as.character(x[[i]]))) add("s0:") else walk(x[[i]])
        }
        add("]")
      },
      language    = {
        parts <- as.list(x)
        # function(...) in code carries its source reference as a 4th element
        if (identical(parts[[1]], as.name("function"))) parts <- parts[1:3]
        nm <- names(parts); if (is.null(nm)) nm <- rep("", length(parts))
        add("c", length(parts), "[")
        for (i in seq_along(parts)) {
          add("n", str(nm[i]))
          # an empty argument, as in x[, 1]
          if (is.symbol(parts[[i]]) && !nzchar(as.character(parts[[i]]))) add("s0:") else walk(parts[[i]])
        }
        add("]")
      },
      closure     = { add("F["); walk(formals(x)); walk(body(x)); add("]") },
      builtin     = , special = add("B", str(deparse(x)[1])),
      stop("stable_hash: can't hash a ", typeof(x), " (it would differ between machines); leave it out of the key",
           call. = FALSE))
  }
  walk(x)
  out
}

# options(stable_hash.dump = "some/folder") also writes each key's text to <folder>/<hash>.txt. When a key differs
# between two machines, dump on both and diff the files to see which part of the key differs.
stable_hash <- function(x) {
  text <- paste(stable_repr(x), collapse = "\n")
  h <- rlang::hash(charToRaw(text))
  dump <- getOption("stable_hash.dump")
  if (!is.null(dump)) { dir.create(dump, recursive = TRUE, showWarnings = FALSE); writeLines(text, file.path(dump, paste0(h, ".txt")), useBytes = TRUE) }
  h
}
