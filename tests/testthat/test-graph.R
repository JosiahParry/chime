test_that("a signal stores and changes its value", {
  x <- signal(1)
  expect_identical(x(), 1)
  expect_identical(set(x, 2), x)
  expect_identical(x(), 2)
  update(x, \(n) n * 10)
  expect_identical(peek(x), 20)
  set(x, NULL)
  expect_null(x())
})

test_that("a diamond never shows a mix of old and new values", {
  x <- signal(1)
  a <- memo(\() x() + 1)
  b <- memo(\() x() * 10)
  seen <- list()
  root <- run_in_scope(\() effect(\() seen[[length(seen) + 1]] <<- c(a(), b())))
  set(x, 2)
  expect_identical(seen, list(c(2, 10), c(3, 20)))
  root$end()
})

test_that("a batch never evaluates a memo between two writes", {
  items <- signal(c("a", "b"))
  index <- signal(2)
  runs <- list()
  current <- memo(\() {
    runs[[length(runs) + 1]] <<- list(items(), index())
    items()[[index()]]
  })
  log <- effect(\() current())
  batch({
    set(items, "z")
    set(index, 1)
  })
  expect_identical(runs, list(list(c("a", "b"), 2), list("z", 1)))
  dispose(log)
})

test_that("a memo is lazy and stores its value", {
  runs <- 0
  x <- signal(1)
  y <- memo(\() {
    runs <<- runs + 1
    x() + 1
  })
  expect_identical(runs, 0)
  y()
  y()
  expect_identical(runs, 1)
  set(x, 5)
  expect_identical(runs, 1)
  expect_identical(y(), 6)
})

test_that("an equal value stops the change", {
  runs <- 0
  x <- signal(1)
  odd <- memo(\() x() %% 2 == 1)
  log <- effect(\() {
    odd()
    runs <<- runs + 1
  })
  set(x, 3)
  expect_identical(runs, 1)
  set(x, 4)
  expect_identical(runs, 2)
  set(x, 4)
  expect_identical(runs, 2)
  dispose(log)
})

test_that("`equal` replaces identical()", {
  x <- signal(1, equal = \(old, new) abs(old - new) < 1)
  set(x, 1.5)
  expect_identical(x(), 1)
  set(x, 3)
  expect_identical(x(), 3)

  source <- signal(1)
  runs <- 0
  rough <- memo(\() source(), equal = \(old, new) round(old) == round(new))
  log <- effect(\() {
    rough()
    runs <<- runs + 1
  })
  set(source, 1.1)
  expect_identical(runs, 1)
  set(source, 9)
  expect_identical(runs, 2)
  dispose(log)
})

test_that("an effect follows only what its last run read", {
  on <- signal(TRUE)
  x <- signal(0)
  runs <- 0
  log <- effect(\() {
    runs <<- runs + 1
    if (on()) x()
  })
  set(on, FALSE)
  set(x, 1)
  expect_identical(runs, 2)
  dispose(log)
})

test_that("peek() and untrack() do not follow", {
  x <- signal(0)
  runs <- 0
  log <- effect(\() {
    runs <<- runs + 1
    peek(x)
    untrack(x() + 1)
  })
  set(x, 1)
  expect_identical(runs, 1)
  dispose(log)
})

test_that("cleanups run before each run and at the end", {
  x <- signal(1)
  log <- character()
  root <- run_in_scope(\() {
    effect(\() {
      now <- x()
      log <<- c(log, paste("open", now))
      on_cleanup(\() log <<- c(log, paste("close", now)))
    })
  })
  set(x, 2)
  root$end()
  set(x, 3)
  expect_identical(log, c("open 1", "close 1", "open 2", "close 2"))
})

test_that("an effect disposes of the effects it created", {
  outer <- signal(1)
  inner <- signal(1)
  runs <- 0
  root <- run_in_scope(\() {
    effect(\() {
      outer()
      effect(\() {
        inner()
        runs <<- runs + 1
      })
    })
  })
  set(outer, 2)
  expect_identical(runs, 2)
  set(inner, 2)
  expect_identical(runs, 3)
  root$end()
})

test_that("errors keep their class and message", {
  x <- signal(0)
  fails <- memo(\() if (x() > 0) abort("Too big", class = "too_big") else x())
  expect_identical(fails(), 0)
  set(x, 1)
  expect_error(fails(), "Too big", class = "too_big")
  set(x, 0)
  expect_identical(fails(), 0)
})

test_that("a memo stores an error until a source changes", {
  runs <- 0
  fails <- memo(\() {
    runs <<- runs + 1
    stop("no")
  })
  expect_error(fails(), "no")
  expect_error(fails(), "no")
  expect_identical(runs, 1)
})

test_that("a failing effect does not stop the others", {
  x <- signal(0)
  seen <- NULL
  a <- effect(\() if (x() == 1) stop("first"))
  b <- effect(\() seen <<- x())
  expect_error(set(x, 1), "first")
  expect_identical(seen, 1)
  set(x, 2)
  expect_identical(seen, 2)
  dispose(a)
  dispose(b)
})

test_that("a cycle is an error, and the graph still works afterwards", {
  x <- signal(0)
  expect_snapshot(error = TRUE, effect(\() set(x, x() + 1)))
  y <- signal(1)
  z <- memo(\() y() + 1)
  set(y, 2)
  expect_identical(z(), 3)
})

test_that("an effect can write to another signal", {
  x <- signal(1)
  double <- signal(NULL)
  log <- effect(\() set(double, x() * 2))
  set(x, 5)
  expect_identical(double(), 10)
  dispose(log)
})

test_that("reading a disposed value is an error", {
  root <- run_in_scope(\() signal(1))
  x <- root$value
  root$end()
  expect_snapshot(error = TRUE, x())
  expect_snapshot(error = TRUE, set(x, 2))
})

test_that("a batch that fails keeps its changes and later ones run", {
  x <- signal(0)
  seen <- NULL
  log <- effect(\() seen <<- x())
  expect_error(
    batch({
      set(x, 1)
      stop("oops")
    }),
    "oops"
  )
  expect_identical(seen, 1)
  set(x, 2)
  expect_identical(seen, 2)
  dispose(log)
})

test_that("context reaches children and shadows its parent", {
  root <- run_in_scope(\() {
    provide_context("a", 1)
    inner <- run_in_scope(\() {
      before <- use_context("a")
      provide_context("a", NULL)
      list(before, use_context("a", "default"))
    })
    list(inner$value, use_context("a"), use_context("b", "none"))
  })
  expect_identical(root$value, list(list(1, NULL), 1, "none"))
  root$end()
})

test_that("a scope that ends frees the closures it owned", {
  freed <- 0
  make <- function() {
    x <- signal(1)
    big <- new.env()
    reg.finalizer(big, function(e) freed <<- freed + 1)
    double <- memo(\() {
      big
      x() * 2
    })
    double()
  }
  root <- run_in_scope(\() {
    for (i in 1:20) {
      make()
    }
  })
  gc()
  root$end()
  gc()
  gc()
  expect_identical(freed, 20)
})

test_that("a wide and a deep graph give the right answer", {
  x <- signal(1)
  wide <- lapply(1:1000, \(i) memo(\() x() + i))
  total <- 0
  log <- effect(\() total <<- sum(vapply(wide, \(m) m(), 0)))
  set(x, 2)
  expect_identical(total, sum(1:1000) + 2000)
  dispose(log)

  last <- x
  for (i in 1:75) {
    last <- local({
      previous <- last
      memo(\() previous() + 1)
    })
  }
  expect_identical(last(), 77)
})

test_that("functions check their input", {
  expect_snapshot(error = TRUE, {
    memo(1)
    effect("a")
    update(signal(1), 2)
    use_context(1)
  })
})

test_that("a reused scope starts without the old contexts and cleanups", {
  log <- character()
  first <- run_in_scope(\() {
    provide_context("reused", 1)
    on_cleanup(\() log <<- c(log, "first"))
  })
  first$end()
  first$end()
  second <- run_in_scope(\() use_context("reused", "none"))
  expect_identical(second$value, "none")
  second$end()
  expect_identical(log, "first")
})

test_that("two scopes never share a shell", {
  a <- run_in_scope(\() signal(1))
  a$end()
  b <- run_in_scope(\() signal(2))
  a$end()
  c <- run_in_scope(\() signal(3))
  expect_identical(b$value(), 2)
  b$end()
  expect_identical(c$value(), 3)
  c$end()
})

test_that("a cycle only stops the effect that causes it", {
  shared <- signal(0)
  seen <- NULL
  own <- signal(0)
  caught <- NULL
  root <- run_in_scope(\() {
    provide_context("chime_error", \(cnd) caught <<- cnd)
    effect(\() if (shared() > 0) set(own, own() + 1))
    effect(\() seen <<- shared())
  })
  expect_no_error(set(shared, 1))
  expect_identical(seen, 1)
  expect_match(conditionMessage(caught), "keeps changing")
  root$end()
})

test_that("a cycle in one page leaves the other pages current", {
  log <- local_log()
  shared <- signal(0)
  own <- signal(0)
  a <- new_test_page(\() {
    htmltools::tags$p(\() {
      if (shared() > 0) {
        set(own, own() + 1)
      }
      "a"
    })
  })
  b <- new_test_page(\() htmltools::tags$p(shared))
  set(shared, 1)
  expect_match(log$text, "keeps changing")
  expect_identical(b$patches(), list(list("h", "1", "1")))
  ops <- a$patches()
  expect_match(ops[[1]][[3]], "Something went wrong")
})

test_that("an interrupted effect runs again after a change", {
  x <- signal(0)
  stop_now <- FALSE
  seen <- NULL
  log <- effect(\() {
    if (stop_now) {
      interrupt()
    }
    seen <<- x()
  })
  stop_now <- TRUE
  try(set(x, 1), silent = TRUE)
  stop_now <- FALSE
  set(x, 2)
  expect_identical(seen, 2)
  dispose(log)
})

test_that("an effect that fails at first does not stay active", {
  x <- signal(0)
  expect_error(effect(\() {
    x()
    stop("boom")
  }))
  expect_no_error(set(x, 1))
  expect_error(effect(\() set(x, x() + 1)), "keeps changing")
  expect_no_error(set(x, 1))
})

test_that("only signals can be set", {
  total <- memo(\() 1)
  save <- action(\() 1)
  expect_snapshot(error = TRUE, {
    set(total, 2)
    update(total, \(x) x)
    set(save, 2)
  })
})

test_that("`equal` can report a change made in place", {
  item <- new.env()
  item$n <- 1
  x <- signal(item, equal = \(old, new) FALSE)
  seen <- NULL
  log <- effect(\() seen <<- x()$n)
  update(x, \(item) {
    item$n <- 2
    item
  })
  expect_identical(seen, 2)
  dispose(log)
})

test_that("dispose() frees what an effect captured", {
  freed <- 0
  root <- run_in_scope(\() {
    for (i in 1:20) {
      local({
        token <- new.env()
        reg.finalizer(token, \(e) freed <<- freed + 1)
        dispose(effect(\() token))
      })
    }
  })
  gc()
  expect_gte(freed, 19)
  root$end()
})

test_that("a page shows what a handler did before an interrupt", {
  local_log()
  x <- signal("old")
  page <- new_test_page(\() {
    htmltools::tagList(
      htmltools::tags$button(on_click = \() {
        set(x, "new")
        interrupt()
      }),
      htmltools::tags$p(x)
    )
  })
  page$act("1")
  expect_identical(page$patches(), list(list("h", "2", "new")))
})

test_that("effects that wait behind an interrupted one still run", {
  x <- signal(0)
  stop_now <- FALSE
  first <- effect(\() if (x() == 1) interrupt())
  page <- new_test_page(\() htmltools::tags$p(x))
  try(set(x, 1), silent = TRUE)
  expect_true(run_until(\() page$page$seq == 1, 1))
  expect_identical(page$patches(), list(list("h", "1", "1")))
  dispose(first)
})

test_that("an interrupt while chime sends patches loses none", {
  x <- signal(0)
  here <- environment()
  pages <- lapply(1:3, \(i) new_test_page(\() htmltools::tags$p(x), here))
  write <- to_json
  calls <- 0
  local_mocked_bindings(to_json = function(message) {
    calls <<- calls + 1
    if (calls == 2) {
      interrupt()
    }
    write(message)
  })
  tryCatch(
    {
      set(x, 1)
      # R notices the interrupt here at the latest.
      Sys.sleep(0.01)
    },
    interrupt = \(cnd) NULL
  )
  for (page in pages) {
    expect_identical(page$patches(), list(list("h", "1", "1")))
  }
})
