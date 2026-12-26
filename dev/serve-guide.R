# Runs one block of code from a guide on a free port, for dev/browser.mjs.
# Usage: Rscript dev/serve-guide.R state 1
args <- commandArgs(TRUE)
lines <- readLines(file.path("vignettes/articles", paste0(args[[1]], ".Rmd")))
from <- which(lines == "```r")[[as.integer(args[[2]])]]
ends <- which(lines == "```")
code <- lines[seq(from + 1, min(ends[ends > from]) - 1)]

library(chime)
run <- function(server) {
  cat("URL:", server$url(), "\n")
  while (TRUE) {
    later::run_now(1)
  }
}
run_app <- function(...) run(chime::run_app(..., port = 0, block = FALSE))
serve_guide <- function(app) run(doorbell::serve(app, port = 0, block = FALSE))
# The code attaches doorbell, which would hide a serve() from here.
eval(parse(text = sub("^  serve\\(\\)$", "  serve_guide()", code)))
