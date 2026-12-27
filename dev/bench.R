# Compares the installed chime with a graph in plain R (dev/graph.R), and
# measures rendering.
# Usage: Rscript dev/bench.R
library(chime)
library(htmltools)
source("dev/graph.R")
for (name in setdiff(ls(), "g")) {
  assign(name, compiler::cmpfun(get(name)))
}
source(
  "tests/testthat/helper-page.R",
  local = helper <- new.env(parent = asNamespace("chime"))
)

# No browser confirms the patches, and a page past the limit closes.
options(chime.max_backlog_bytes = Inf)

apis <- list(
  chime = list(signal = signal, set = set, memo = memo, effect = effect),
  plain_r = list(signal = r_sig, set = r_set, memo = r_memo, effect = r_effect)
)

n <- 0
tick <- function() {
  n <<- n + 1
  n
}

add_chain <- function(api, source, length) {
  last <- source
  for (i in seq_len(length)) {
    last <- local({
      previous <- last
      api$memo(\() previous() + 1)
    })
  }
  last
}

# One signal, `width` memos, one effect that reads them all.
diamond <- function(api, width) {
  source <- api$signal(0)
  memos <- lapply(seq_len(width), \(i) api$memo(\() source() + i))
  effect <- api$effect(\() {
    total <- 0
    for (memo in memos) {
      total <- total + memo()
    }
    total
  })
  list(set = \(x) api$set(source, x), keep = effect)
}

measure <- function(api) {
  read <- api$signal(1)
  clean <- api$memo(\() read() + 1)
  clean()
  written <- api$signal(0)
  small <- diamond(api, 1)
  wide <- diamond(api, 1000)

  chained <- api$signal(0)
  end <- add_chain(api, chained, 100)
  keep_chain <- api$effect(\() end())

  shared <- api$signal(0)
  keep_fan <- lapply(seq_len(1000), \(i) api$effect(\() shared() + i))

  bench::mark(
    "read a signal" = read(),
    "read a clean memo" = clean(),
    "write a signal" = api$set(written, tick()),
    "write, 1 memo, 1 effect" = small$set(tick()),
    "write, 1000 memos, 1 effect" = wide$set(tick()),
    "write, chain of 100 memos" = api$set(chained, tick()),
    "write, 1000 effects" = api$set(shared, tick()),
    check = FALSE,
    min_time = 0.5
  )
}

micros <- function(marks) round(as.numeric(marks$median) * 1e6, 2)

results <- lapply(apis, measure)
print(
  data.frame(
    graph = as.character(results$chime$expression),
    chime_us = micros(results$chime),
    plain_r_us = micros(results$plain_r)
  ),
  row.names = FALSE
)

# Rendering, from the write to the patch on its way to the socket.
count <- signal(0)
counter <- helper$new_test_page(\() tags$p("Count: ", count), env = new.env())

rows <- lapply(1:1000, \(i) list(id = i, text = paste("Item", i), n = 0))
items <- signal(rows)
list_page <- helper$new_test_page(
  \() {
    tags$ul(\() lapply(items(), \(item) tags$li(item$text, item$n)))
  },
  env = new.env()
)

table_view <- function(size) {
  tags$table(lapply(seq_len(size), \(i) {
    tags$tr(tags$td(i), tags$td("text"), tags$td(i * 2))
  }))
}
small_component <- function() {
  x <- signal(0)
  view(tags$button(on_click = \() set(x, x() + 1), "Add"), tags$p("Count: ", x))
}

rendering <- bench::mark(
  "update one text slot" = set(count, tick()),
  "change 1 of 1000 rows" = update(items, \(x) {
    x[[500]]$n <- tick()
    x
  }),
  "reverse 1000 rows" = update(items, rev),
  "render a counter component" = format(view(small_component)),
  "render a table of 1000 rows" = format(view(table_view(1000))),
  "the same table in htmltools" = as.character(table_view(1000)),
  check = FALSE,
  min_time = 1
)
print(
  data.frame(
    render = as.character(rendering$expression),
    median_us = micros(rendering)
  ),
  row.names = FALSE
)

# Memory and time per open page.
before <- sum(gc()[, 2])
time <- system.time(
  pages <- lapply(1:500, \(i) {
    helper$new_test_page(small_component, env = new.env())
  })
)
after <- sum(gc()[, 2])
cat(sprintf(
  "\nper open counter page: %.0f kB in R, %.2f ms\n",
  (after - before) / 500 * 1024,
  time[["elapsed"]] / 500 * 1000
))
