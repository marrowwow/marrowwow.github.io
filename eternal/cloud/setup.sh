#!/usr/bin/env bash
# Set up a Linux cloud session (Claude Code on the web) to run the Eternal book's sims. See cloud/README.md.
#
#   bash eternal/cloud/setup.sh        (from the repository root; safe to run again, it skips what is there)
#
# Installs Go (the version wowsims asks for), protoc and protoc-gen-go, R with the packages the book uses (binary
# packages from Posit Package Manager, so no compiling) and pandoc. Lays out the folders the book expects next to it:
#
#   $WOW_ROOT/wowsims-forever   a full clone of wowsims forever (the book builds its locked commit from it)
#   $WOW_ROOT/wowsims-pinned    the book's builds, one folder per commit
#
# with WOW_ROOT=$HOME/wow, written to eternal/.Renviron (gitignored) so every R session started from eternal/ finds
# them. Then builds the commit in eternal/data/wowsims.lock and prints it as the last line.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"     # eternal/
export WOW_ROOT="${WOW_ROOT:-$HOME/wow}"
WOWSIMS_REPO="$WOW_ROOT/wowsims-forever"
SUDO=""; [ "$(id -u)" = 0 ] || SUDO="sudo"
say() { echo "cloud/setup: $*"; }

# --- System packages ---------------------------------------------------------------------------------------------------
need=()
for p in r-base-core pandoc unzip curl git build-essential libcurl4-openssl-dev libssl-dev libxml2-dev; do
  dpkg -s "$p" >/dev/null 2>&1 || need+=("$p")
done
if [ ${#need[@]} -gt 0 ]; then
  say "apt install ${need[*]}"
  $SUDO apt-get update -qq && DEBIAN_FRONTEND=noninteractive $SUDO apt-get install -y -qq "${need[@]}" >/dev/null
fi

# --- wowsims clone (a full clone: the locked commit must be in it; its go.mod says which Go to install) --------------
mkdir -p "$WOW_ROOT"
if [ ! -d "$WOWSIMS_REPO/.git" ]; then
  say "cloning wowsims forever into $WOWSIMS_REPO"
  git clone --quiet https://github.com/wowsims/forever.git "$WOWSIMS_REPO"
else
  git -C "$WOWSIMS_REPO" fetch --quiet origin
fi
lock="$(sed -n 's/^commit: //p' "$here/data/wowsims.lock")"
git -C "$WOWSIMS_REPO" cat-file -e "$lock^{commit}" || { echo "cloud/setup: the clone doesn't have the locked commit $lock" >&2; exit 1; }

# --- Go (the version the locked commit asks for) -------------------------------------------------------------------------
gomod="$(git -C "$WOWSIMS_REPO" show "$lock:go.mod")"
gover="$(sed -n 's/^toolchain go//p' <<<"$gomod")"; [ -n "$gover" ] || gover="$(sed -n 's/^go //p' <<<"$gomod")"
export PATH="/usr/local/go/bin:$HOME/go/bin:$PATH"
if ! go version 2>/dev/null | grep -q "go$gover"; then
  say "installing Go $gover"
  curl -fsSL "https://go.dev/dl/go$gover.linux-amd64.tar.gz" -o /tmp/go.tgz
  $SUDO rm -rf /usr/local/go && $SUDO tar -C /usr/local -xzf /tmp/go.tgz && rm /tmp/go.tgz
fi

# --- protoc and protoc-gen-go ------------------------------------------------------------------------------------------
PROTOC_VERSION="${PROTOC_VERSION:-36.2}"   # what the home PC uses (libprotoc 36.2)
if ! protoc --version 2>/dev/null | grep -q "$PROTOC_VERSION"; then
  say "installing protoc $PROTOC_VERSION"
  curl -fsSL "https://github.com/protocolbuffers/protobuf/releases/download/v$PROTOC_VERSION/protoc-$PROTOC_VERSION-linux-x86_64.zip" -o /tmp/protoc.zip
  $SUDO unzip -o -q /tmp/protoc.zip -d /usr/local bin/protoc 'include/*' && rm /tmp/protoc.zip
fi
pgg="$(sed -n 's/^[[:space:]]*google.golang.org\/protobuf \(v[0-9.]*\).*/\1/p' <<<"$gomod" | head -1)"
command -v protoc-gen-go >/dev/null || { say "installing protoc-gen-go $pgg"; go install "google.golang.org/protobuf/cmd/protoc-gen-go@$pgg"; }

# --- R packages --------------------------------------------------------------------------------------------------------
say "R packages"
Rscript - <<'EOF'
codename <- system("bash -c '. /etc/os-release; echo $VERSION_CODENAME'", intern = TRUE)
options(repos = c(CRAN = sprintf("https://packagemanager.posit.co/cran/__linux__/%s/latest", codename)),
        HTTPUserAgent = sprintf("R/%s R (%s)", getRversion(),
                                paste(getRversion(), R.version$platform, R.version$arch, R.version$os)),
        Ncpus = parallel::detectCores())
lib <- Sys.getenv("R_LIBS_USER"); dir.create(lib, recursive = TRUE, showWarnings = FALSE); .libPaths(c(lib, .libPaths()))
pkgs <- c("bookdown", "rmarkdown", "knitr", "bslib", "downlit", "xml2", "tidyverse", "plotly", "scales", "ggrepel",
          "jsonlite", "rlang", "purrr", "tibble", "yaml", "htmlwidgets")
miss <- setdiff(pkgs, rownames(installed.packages()))
if (length(miss)) install.packages(miss, lib = lib)
stopifnot(all(vapply(pkgs, requireNamespace, TRUE, quietly = TRUE)))
EOF

# --- Point R at the folders, then build the locked commit --------------------------------------------------------------
printf 'WOW_ROOT=%s\nPATH=%s\n' "$WOW_ROOT" "$PATH" > "$here/.Renviron"
cd "$here"
Rscript -e 'source("data/wowsims.R"); v <- wowsims_ensure(); cat("wowsims", v$short, v$date, "\n")'
say "ready. $(nproc) cores. Run R from eternal/ (it reads eternal/.Renviron)."
