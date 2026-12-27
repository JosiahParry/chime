library(htmltools)

test_that("a click runs its handler in one batch", {
  a <- signal(0)
  b <- signal(0)
  t <- new_test_page(\() {
    tags$div(
      tags$button(on_click = \() {
        set(a, a() + 1)
        set(b, b() + 1)
      }),
      \() paste(a(), b())
    )
  })
  t$act("1")
  expect_identical(t$patches(), list(list("h", "2", "1 1")))
})

test_that("the browser learns which event a binding uses", {
  x <- signal("")
  t <- new_test_page(\() {
    tags$div(
      tags$input(bind_value = x, on_input = \() NULL, on_blur = \() NULL),
      tags$input(type = "checkbox", bind_checked = signal(TRUE)),
      tags$input(on_input = \() NULL)
    )
  })
  expect_match(t$body, "data-ch-on=\"input:b blur\"", fixed = TRUE)
  expect_match(t$body, "data-ch-on=\"change:b\"", fixed = TRUE)
  expect_match(t$body, "data-ch-on=\"input\"", fixed = TRUE)
})

test_that("only registered handlers run", {
  ran <- 0
  t <- new_test_page(\() tags$button(on_click = \() ran <<- ran + 1))
  t$act("9")
  t$act("1", type = "keydown")
  t$act("fns")
  receive_message(
    t$page,
    list(type = "event", seq = 0, handler = 1, event = list(type = "click"))
  )
  receive_message(
    t$page,
    list(type = "event", seq = 0, handler = "1:click", event = "x")
  )
  expect_identical(ran, 0)
  t$act("1")
  expect_identical(ran, 1)
})

test_that("an event runs the handler the user saw", {
  step <- signal("one")
  log <- character()
  t <- new_test_page(\() {
    tags$div(\() {
      now <- step()
      tags$button(on_click = \() log <<- c(log, now), now)
    })
  })
  set(step, "two")
  t$act("1.1", seq = 0)
  t$act("1.1", seq = 1)
  expect_identical(log, c("one", "two"))
  # The browser confirmed the second version, so the first is gone.
  the$outgoing <- list(t$page)
  settle()
  expect_length(t$page$handlers[["1.1:click"]], 1)
})

test_that("a handler replaced without a patch runs at once", {
  n <- signal(1)
  got <- NULL
  t <- new_test_page(\() {
    tags$div(\() {
      now <- n()
      tags$button(on_click = \() got <<- now, "Go")
    })
  })
  set(n, 2)
  expect_null(t$patches())
  t$act("1.1", seq = 0)
  expect_identical(got, 2)
})

test_that("a removed element no longer runs its handler", {
  on <- signal(TRUE)
  ran <- 0
  t <- new_test_page(\() {
    show(on, \() tags$button(on_click = \() ran <<- ran + 1))
  })
  set(on, FALSE)
  t$act("1.1", seq = 0)
  expect_identical(ran, 0)
  expect_length(t$page$handlers, 0)
})

test_that("a failing handler leaves the page working", {
  n <- signal(0)
  t <- new_test_page(\() {
    tags$div(
      tags$button(on_click = \() stop("broken")),
      tags$button(on_click = \() update(n, \(x) x + 1)),
      n
    )
  })
  expect_snapshot(t$act("1"))
  t$act("2")
  expect_identical(t$patches(), list(list("h", "3", "1")))
})

test_that("handler options reach the browser", {
  html <- new_test_page(\() {
    tags$form(
      on_submit = \(e) NULL,
      on_click = stop_propagation(prevent_default(\() NULL)),
      on_input = debounce(\() NULL, 100)
    )
  })$body
  expect_match(
    html,
    "data-ch-on=\"submit:p click:p:s input:d100\"",
    fixed = TRUE
  )
})

test_that("handlers for the same event all run, with their options", {
  ran <- character()
  t <- new_test_page(\() {
    tags$a(
      on_click = prevent_default(\() ran <<- c(ran, "a")),
      on_click = \() ran <<- c(ran, "b")
    )
  })
  expect_match(t$body, "data-ch-on=\"click:p\"", fixed = TRUE)
  t$act("1")
  expect_identical(ran, c("a", "b"))
})

test_that("a binding needs a signal", {
  for (value in list("a", \() "a")) {
    expect_error(
      render_html(tags$input(bind_value = value)),
      "`bind_value` must be a signal"
    )
  }
})

test_that("bind_value updates in both directions without an echo", {
  name <- signal("Ada")
  t <- new_test_page(\() tags$input(type = "text", bind_value = name))
  expect_match(t$body, "value=\"Ada\"")
  t$act("1", type = "input", value = "Grace")
  expect_identical(name(), "Grace")
  expect_null(t$patches())
  set(name, "")
  expect_identical(t$patches(), list(list("p", "1", "value", "")))
})

test_that("a signal that changes the input answers the browser", {
  name <- signal("")
  t <- new_test_page(\() {
    effect(\() set(name, toupper(name())))
    tags$input(bind_value = name)
  })
  t$act("1", type = "input", value = "abc")
  expect_identical(t$patches(), list(list("p", "1", "value", "ABC")))
})

test_that("bind_value keeps the type of the signal", {
  n <- signal(1)
  t <- new_test_page(\() tags$input(type = "number", bind_value = n))
  t$act("1", type = "input", value = "2.50")
  expect_identical(n(), 2.5)
  expect_null(t$patches())
  t$act("1", type = "input", value = "abc")
  expect_identical(n(), NA_real_)
})

test_that("checkboxes, radios, selects and textareas bind", {
  on <- signal(FALSE)
  size <- signal("m")
  many <- signal(c("a", "b"))
  note <- signal("<hi>")
  t <- new_test_page(\() {
    tags$div(
      tags$input(type = "checkbox", bind_checked = on),
      tags$input(type = "radio", value = "s", bind_value = size),
      tags$input(type = "radio", value = "m", bind_value = size),
      tags$select(
        multiple = NA,
        bind_value = many,
        tags$option("a"),
        tags$option("b")
      ),
      tags$textarea(bind_value = note)
    )
  })
  expect_match(t$body, "value=\"m\" checked", fixed = TRUE)
  expect_match(t$body, "[&quot;a&quot;,&quot;b&quot;]", fixed = TRUE)
  expect_match(t$body, "\n&lt;hi&gt;</textarea>", fixed = TRUE)

  t$act("1", type = "change", checked = TRUE)
  expect_true(on())
  t$act("2", type = "change", value = "s", checked = TRUE)
  expect_identical(size(), "s")
  expect_identical(t$patches(), list(list("p", "3", "checked", FALSE)))
  t$act("4", type = "change", value = list())
  expect_identical(many(), character())
})

test_that("a binding needs a signal", {
  expect_snapshot(error = TRUE, {
    render_html(tags$input(bind_value = \() 1))
    render_html(tags$input(bind_text = signal(1)))
    render_html(tags$button(on_click = "alert(1)"))
  })
})

test_that("other handlers read the value that a binding just set", {
  q <- signal("")
  got <- NULL
  t <- new_test_page(\() {
    tags$div(
      tags$input(bind_value = q, on_input = \() got <<- q()),
      tags$input(bind_value = q, on_input = \(e) set(q, toupper(e$value)))
    )
  })
  t$act("1", type = "input", value = "a")
  expect_identical(got, "a")
  t$act("2", type = "input", value = "ab")
  expect_identical(q(), "AB")
})

test_that("a button that rendered twice and then left keeps no handler", {
  on <- signal(TRUE)
  n <- signal(0)
  ran <- 0
  t <- new_test_page(\() {
    tags$div(\() {
      if (on()) tags$button(on_click = \() ran <<- ran + 1, n())
    })
  })
  set(n, 1)
  set(on, FALSE)
  for (seq in 0:2) {
    t$act("1.1", seq = seq)
  }
  expect_identical(ran, 0)
  expect_length(t$page$handlers, 0)
})

test_that("a failed render keeps the handler the browser shows", {
  n <- signal(0)
  ran <- 0
  t <- new_test_page(\() {
    data <- resource(\() new_deferred()$promise)
    tags$div(\() {
      list(tags$button(on_click = \() ran <<- ran + 1), if (n() > 0) data())
    })
  })
  set(n, 1)
  t$act("1.1", seq = 0)
  expect_identical(ran, 1)
})

test_that("a patch names the last edit that R received", {
  name <- signal("")
  t <- new_test_page(\() tags$input(bind_value = name))
  receive_message(
    t$page,
    list(
      type = "event",
      seq = 0,
      edit = 3,
      handler = "1:input",
      event = list(type = "input", value = "a")
    )
  )
  set(name, "A")
  expect_match(t$page$sent[["1"]], ",3.0]", fixed = TRUE)
})

test_that("a whole number too large for an integer stays a number", {
  n <- signal(1L)
  t <- new_test_page(\() tags$input(type = "number", bind_value = n))
  t$act("1", type = "input", value = "3")
  expect_identical(n(), 3L)
  t$act("1", type = "input", value = "3000000000")
  expect_identical(n(), 3e9)
})

test_that("a slot sends an input again after the user or R changed it", {
  name <- signal("")
  step <- signal(0)
  t <- new_test_page(\() {
    \() {
      step()
      tags$div(tags$input(bind_value = name))
    }
  })
  reset <- list(
    fns = list(\() {
      set(name, "")
      set(step, peek(step) + 1)
    })
  )
  t$act("1.1", type = "input", value = "typed")
  run_handler(t$page, reset, list(type = "click"))
  expect_identical(vapply(t$patches(), `[[`, "", 1), "h")

  set(name, "from R")
  t$patches()
  run_handler(t$page, reset, list(type = "click"))
  expect_identical(vapply(t$patches(), `[[`, "", 1), "h")
})

test_that("work that ends after its page closed stays quiet", {
  log <- local_log()
  work <- new_deferred()
  open <- function(after) {
    t <- new_test_page(\() {
      count <- signal(0)
      tags$button(on_click = \() {
        promises::then(work$promise, \(x) after(count))
      })
    })
    t$act("1")
    close_page(t$page)
  }
  open(\(count) set(count, 1))
  open(\(count) stop("The disk is full"))
  work$resolve(1)
  settle_promises()
  expect_identical(log$text, "The disk is full")
})
