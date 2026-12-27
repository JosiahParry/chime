library(htmltools)

test_that("events set a shared signal, and every page follows", {
  orders <- signal(character())
  shop <- doorbell::event_channel()
  listener <- listen(shop, \(event) {
    update(orders, \(x) c(x, event$data$item))
  })
  page <- \() tags$p(\() paste(orders(), collapse = ","))
  a <- new_test_page(page)
  b <- new_test_page(page)

  shop$publish(list(item = "tea"))
  expect_true(run_until(\() length(orders()) == 1))
  patch <- list(list("h", "1", "tea"))
  expect_identical(a$patches(), patch)
  expect_identical(b$patches(), patch)

  dispose(listener)
  expect_identical(shop$subscribers(), 0L)
  shop$publish(list(item = "milk"))
  run_all()
  expect_identical(orders(), "tea")
})

test_that("a burst renders once", {
  news <- doorbell::event_channel()
  runs <- 0
  t <- new_test_page(\() {
    seen <- signal(0)
    listen(news, \() update(seen, \(n) n + 1))
    tags$p(\() {
      runs <<- runs + 1
      seen()
    })
  })
  for (i in 1:200) {
    news$publish("x")
  }
  expect_true(run_until(\() length(t$page$sent) > 0))
  expect_identical(runs, 2)
  expect_identical(t$patches(), list(list("h", "1", "200")))
})

test_that("a listener in a component stops with its page", {
  news <- doorbell::event_channel()
  seen <- 0
  pages <- lapply(1:20, \(i) {
    new_test_page(
      \() {
        listen(news, \() seen <<- seen + 1)
        "x"
      },
      env = parent.frame(2)
    )
  })
  expect_identical(news$subscribers(), 20L)
  news$publish("a")
  expect_true(run_until(\() seen == 20))
  for (t in pages) {
    close_page(t$page)
  }
  expect_identical(news$subscribers(), 0L)

  # A slot that runs again replaces its listener.
  step <- signal(0)
  t <- new_test_page(\() {
    \() {
      listen(news, \() NULL)
      step()
    }
  })
  set(step, 1)
  expect_identical(news$subscribers(), 1L)
  # A view without a browser listens only while it renders.
  render_html(\() {
    listen(news, \() NULL)
    "x"
  })
  expect_identical(news$subscribers(), 1L)
})

test_that("on_event finds the context of its component", {
  news <- doorbell::event_channel()
  user <- NULL
  t <- new_test_page(\() {
    provide_context("user", "ann")
    listen(news, \() user <<- use_context("user"))
    "x"
  })
  news$publish("a")
  expect_true(run_until(\() !is.null(user)))
  expect_identical(user, "ann")
})

test_that("an error in on_event is logged, and the next event arrives", {
  log <- local_log()
  news <- doorbell::event_channel()
  seen <- signal(character())
  waiting <- resource(\() new_deferred()$promise)
  listener <- listen(news, \(event) {
    switch(
      event$data,
      stop = stop("no"),
      reject = promises::promise_reject("rejected"),
      wait = waiting(),
      update(seen, \(x) c(x, event$data))
    )
  })
  for (text in c("a", "stop", "b", "reject", "c", "wait", "d")) {
    news$publish(text)
  }
  expect_true(run_until(\() length(seen()) == 4))
  expect_identical(seen(), c("a", "b", "c", "d"))
  expect_length(log$text, 3)
  expect_match(log$text[[1]], "no")
  expect_match(log$text[[2]], "rejected")
  expect_match(log$text[[3]], "still loading")
  dispose(listener)
})

test_that("an async on_event takes one event at a time", {
  log <- local_log()
  news <- doorbell::event_channel()
  steps <- character()
  work <- list(a = new_deferred(), b = new_deferred())
  t <- new_test_page(\() {
    last <- signal("")
    listen(
      news,
      coro::async(function(event) {
        steps <<- c(steps, paste("start", event$data))
        coro::await(work[[event$data]]$promise)
        steps <<- c(steps, paste("end", event$data))
        set(last, event$data)
      })
    )
    tags$p(last)
  })
  news$publish("a")
  news$publish("b")
  expect_true(run_until(\() length(steps) == 1))
  run_until(\() FALSE, 0.05)
  expect_identical(steps, "start a")
  work$a$resolve(1)
  expect_true(run_until(\() length(steps) == 3))
  expect_identical(steps, c("start a", "end a", "start b"))
  expect_identical(t$patches(), list(list("h", "1", "a")))

  # The signal is gone when this work ends.
  close_page(t$page)
  work$b$resolve(1)
  expect_true(run_until(\() length(steps) == 4))
  settle_promises()
  expect_identical(log$text, character())
})

test_that("an error in a slot leaves the listener running", {
  news <- doorbell::event_channel()
  log <- local_log()
  t <- new_test_page(\() {
    text <- signal("a")
    listen(news, \(event) set(text, event$data))
    tags$p(\() if (text() == "bad") stop("broken") else text())
  })
  news$publish("bad")
  expect_true(run_until(\() length(log$text) == 1))
  news$publish("good")
  expect_true(run_until(\() length(t$page$sent) == 2))
  expect_match(t$page$sent[[2]], "good")
})

test_that("a listener can stop itself", {
  log <- local_log()
  news <- doorbell::event_channel()
  seen <- 0
  listener <- listen(news, \() {
    seen <<- seen + 1
    if (seen == 2) dispose(listener)
  })
  for (i in 1:5) {
    news$publish("x")
  }
  expect_true(run_until(\() seen == 2))
  run_until(\() FALSE, 0.05)
  expect_equal(seen, 2)
  expect_identical(news$subscribers(), 0L)
  expect_identical(log$text, character())
})

test_that("listen() reads a URL, with headers", {
  skip_on_cran()
  key <- NULL
  news <- doorbell::event_channel()
  server <- doorbell::serve(
    doorbell::router() |>
      doorbell::route_get(
        "/events",
        news,
        layers = list(\(req) {
          key <<- req$header("x-key")
          NULL
        })
      ),
    port = 0,
    block = FALSE
  )
  withr::defer(server$stop())
  got <- NULL
  url <- sub("/?$", "/events", server$url())
  listener <- listen(url, \(event) got <<- event, list(`X-Key` = "secret"))
  expect_true(run_until(\() news$subscribers() == 1L))
  news$publish(list(n = 1L), event = "order", id = "7")
  expect_true(run_until(\() !is.null(got)))
  expect_identical(got, list(type = "order", data = list(n = 1L), id = "7"))
  expect_identical(key, "secret")
  dispose(listener)
  expect_true(run_until(\() news$subscribers() == 0L))
})

test_that("listen() checks its arguments", {
  expect_error(listen("https://a.b", 1), "must be a function")
  expect_error(listen("a.b", print), "http")
})
