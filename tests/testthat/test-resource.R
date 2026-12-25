library(htmltools)

test_that("a resource loads, reloads and ignores old results", {
  tasks <- list()
  id <- signal(1)
  user <- resource(\() {
    id()
    task <- new_deferred()
    tasks[[length(tasks) + 1]] <<- task
    task$promise
  })
  expect_true(is_pending(user))
  expect_null(peek(user))

  set(id, 2)
  tasks[[2]]$resolve("two")
  tasks[[1]]$resolve("one")
  settle_promises()
  expect_false(is_pending(user))
  expect_identical(user(), "two")

  refetch(user)
  expect_length(tasks, 3)
  expect_true(is_pending(user))
  expect_identical(user(), "two")
  dispose(user)
})

test_that("a plain value needs no promise, and an error reaches the reader", {
  x <- signal(1)
  double <- resource(\() if (x() > 1) stop("bad") else x() * 2)
  expect_identical(double(), 2)
  set(x, 2)
  expect_error(double(), "bad")
  expect_identical(conditionMessage(get_error(double)), "bad")
  set(double, 5)
  expect_identical(double(), 5)
  expect_null(get_error(double))
})

test_that("a reader waits, then runs when the value arrives", {
  task <- new_deferred()
  data <- resource(\() task$promise)
  size <- memo(\() length(data()))
  seen <- NULL
  log <- effect(\() seen <<- size())
  expect_null(seen)
  task$resolve(1:3)
  settle_promises()
  expect_identical(seen, 3L)
  dispose(log)
})

test_that("a resource can wait for another one", {
  first <- new_deferred()
  a <- resource(\() first$promise)
  b <- resource(\() a() + 1)
  expect_true(is_pending(b))
  first$resolve(1)
  settle_promises()
  expect_identical(b(), 2)
})

test_that("suspense() shows the fallback for every load", {
  tasks <- list()
  data <- resource(\() {
    task <- new_deferred()
    tasks[[length(tasks) + 1]] <<- task
    task$promise
  })
  t <- new_test_page(\() suspense(\() tags$p(data()), fallback = "Loading"))
  expect_match(t$body, "^<!--c:1-->Loading<!--/c:1--><template")

  tasks[[1]]$resolve("one")
  settle_promises()
  expect_identical(
    t$patches(),
    list(list("h", "1.c1", "<p>one</p>"), list("w", "1", "content"))
  )

  refetch(data)
  expect_identical(t$patches(), list(list("w", "1", "fallback")))
  # The value did not change, so there is only the swap.
  tasks[[2]]$resolve("one")
  settle_promises()
  expect_identical(t$patches(), list(list("w", "1", "content")))
})

test_that("transition() keeps the old content", {
  tasks <- list()
  busy <- signal(FALSE)
  data <- resource(\() {
    task <- new_deferred()
    tasks[[length(tasks) + 1]] <<- task
    task$promise
  })
  t <- new_test_page(\() {
    transition(\() data(), fallback = "Loading", pending = busy)
  })
  expect_true(busy())
  expect_match(t$body, "Loading")
  tasks[[1]]$resolve("one")
  settle_promises()
  t$patches()
  expect_false(busy())

  refetch(data)
  expect_true(busy())
  expect_null(t$patches())
  tasks[[2]]$resolve("two")
  settle_promises()
  expect_identical(t$patches(), list(list("h", "1.c1", "two")))
})

test_that("a transition keeps the content while a slot switches resource", {
  tab <- signal("a")
  b_task <- new_deferred()
  a <- resource(\() "A")
  b <- resource(\() b_task$promise)
  t <- new_test_page(\() transition(\() if (tab() == "a") a() else b()))
  expect_match(t$body, ">A<")
  set(tab, "b")
  expect_null(t$patches())
  b_task$resolve("B")
  settle_promises()
  expect_identical(t$patches(), list(list("h", "1.c1", "B")))
})

test_that("a failed resource reaches the error boundary", {
  task <- new_deferred()
  data <- resource(\() task$promise)
  t <- new_test_page(\() {
    error_boundary(
      suspense(\() data(), fallback = "Loading"),
      fallback = \(error) paste("Failed:", conditionMessage(error))
    )
  })
  task$reject("offline")
  settle_promises()
  last <- t$patches()
  expect_identical(last[[length(last)]], list("h", "1", "Failed: offline"))
})

test_that("an action reports its state", {
  task <- new_deferred()
  save <- action(\(x) task$promise)
  expect_null(save())
  dispatch(save, 1)
  expect_true(is_pending(save))
  task$resolve("done")
  settle_promises()
  expect_false(is_pending(save))
  expect_identical(save(), "done")

  fails <- action(\() stop("full"))
  # The log also reaches apps that never read get_error().
  expect_message(dispatch(fails), "full")
  expect_null(fails())
  expect_identical(conditionMessage(get_error(fails)), "full")
})

test_that("closing a page stops its resources", {
  task <- new_deferred()
  t <- new_test_page(\() {
    data <- resource(\() task$promise)
    suspense(\() data())
  })
  close_page(t$page)
  task$resolve(1)
  expect_no_error(settle_promises())
})

test_that("on_cleanup() in a fetch stops the older work", {
  stopped <- character()
  id <- signal("a")
  data <- resource(\() {
    current <- id()
    on_cleanup(\() stopped <<- c(stopped, current))
    new_deferred()$promise
  })
  set(id, "b")
  expect_identical(stopped, "a")
  dispose(data)
  expect_identical(stopped, c("a", "b"))
})

test_that("a pending read where nothing can wait is an error", {
  data <- resource(\() new_deferred()$promise)
  expect_snapshot(error = TRUE, data())
  expect_error(render_html(\() tags$p(data())), "still loading")
  expect_error(create_root(\() data()), "still loading")

  pages <- length(the$pages)
  expect_error(new_test_page(\() tags$p(data())), "still loading")
  expect_length(the$pages, pages)

  # Inside a slot, try() still lets the slot wait.
  t <- new_test_page(\() tags$p(\() try(data())))
  expect_match(t$body, "<p><!--c:1--><!--/c:1--></p>", fixed = TRUE)
})

test_that("reads outside a slot are not stored", {
  data <- resource(\() 1)
  t <- new_test_page(\() tags$button(on_click = \() data()))
  t$act("1")
  data()
  expect_null(the$reads)
})

test_that("suspense() and transition() follow a resource behind memos", {
  tasks <- list()
  data <- resource(\() {
    task <- new_deferred()
    tasks[[length(tasks) + 1]] <<- task
    task$promise
  })
  busy <- signal(FALSE)
  inner <- memo(\() data())
  outer <- memo(\() inner() + 1)
  outer_first <- effect(\() outer())
  t <- new_test_page(\() {
    tags$div(
      suspense(\() outer(), fallback = "Loading"),
      transition(\() outer(), pending = busy)
    )
  })
  tasks[[1]]$resolve(1)
  settle_promises()
  t$patches()
  expect_false(busy())

  refetch(data)
  expect_identical(t$patches(), list(list("w", "1", "fallback")))
  expect_true(busy())
  tasks[[2]]$resolve(1)
  settle_promises()
  expect_identical(t$patches(), list(list("w", "1", "content")))
  expect_false(busy())
  dispose(outer_first)
})

test_that("an action cannot wait for a resource", {
  data <- resource(\() new_deferred()$promise)
  save <- action(\() data())
  expect_message(dispatch(save), "still loading")
  expect_match(conditionMessage(get_error(save)), "still loading")
})

test_that("dispose() ends a resource, and its sources still work", {
  id <- signal(1)
  fetches <- 0
  user <- resource(\() {
    fetches <<- fetches + 1
    id()
  })
  save <- action(identity)
  dispose(user)
  dispose(user)
  dispose(save)

  set(id, 2)
  expect_identical(fetches, 1)
  expect_error(user(), "disposed of")
})

test_that("dispose() frees what a resource and an action captured", {
  freed <- 0
  root <- create_root(\() {
    for (i in 1:20) {
      local({
        token <- new.env()
        reg.finalizer(token, \(e) freed <<- freed + 1)
        dispose(resource(\() token))
        dispose(action(\() token))
      })
    }
  })
  gc()
  expect_gte(freed, 19)
  dispose(root)
})

test_that("a page forgets the boundaries of removed rows", {
  items <- signal(1:3)
  t <- new_test_page(\() {
    each(items, \(i) suspense(\() i, "wait"), key = identity)
  })
  for (i in 1:10) {
    set(items, i + 0:2)
  }
  expect_length(t$page$shown, 3)
})
