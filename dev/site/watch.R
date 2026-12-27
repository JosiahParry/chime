# Build the website, serve it, and build it again after each change:
# Rscript dev/site/watch.R
#
# Refresh the browser to see a change. Until a build ends, and when it fails, the
# server keeps the last site. Changes in R/ show after `just document`.

sources <- c(
  "DESCRIPTION",
  "NEWS.md",
  "README.md",
  "_pkgdown.yml",
  "dev/site",
  "inst/examples",
  "man",
  "vignettes"
)
read_times <- function() {
  files <- list.files(sources, full.names = TRUE, recursive = TRUE)
  file.mtime(sort(c(files, sources)))
}

server <- NULL
seen <- NULL
repeat {
  times <- read_times()
  if (!identical(times, seen)) {
    seen <- times
    message("Building the site...")
    args <- c("dev/site/build.R", "_site_next")
    build <- processx::process$new("Rscript", args, stdout = "", stderr = "")
    # The server answers while the build runs.
    while (build$is_alive()) {
      later::run_now(0.1)
    }
    if (build$get_exit_status() == 0) {
      unlink("_site", recursive = TRUE)
      file.rename("_site_next", "_site")
    }
    if (is.null(server) && dir.exists("_site")) {
      server <- doorbell::runStaticServer(
        "_site",
        port = 8090,
        background = TRUE,
        browse = FALSE
      )
      message("Open http://127.0.0.1:8090")
    }
  }
  later::run_now(0.5)
}
