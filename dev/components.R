# A runnable version of dev/components.md, on top of the installed chime.
# Usage: Rscript dev/components.R
library(chime)
library(htmltools)
# rlang and testthat have functions that mask chime's, such as `signal()`.
library(
  rlang,
  include.only = c(
    "arg_match",
    "as_label",
    "caller_arg",
    "caller_env",
    "check_bool",
    "check_required",
    "check_string",
    "format_error_call",
    "frame_call"
  )
)

# Changes to chime ------------------------------------------------------------
#
# Replaces functions of the loaded namespace, for this process only.

ns <- asNamespace("chime")
the <- ns$the
the$body <- FALSE

replace_function <- function(name, wrap) {
  original <- get(name, ns)
  fn <- wrap(original)
  places <- list(ns)
  if (name %in% getNamespaceExports("chime")) {
    places <- list(ns, as.environment("package:chime"))
  }
  for (place in places) {
    unlockBinding(name, place)
    assign(name, fn, place)
    lockBinding(name, place)
  }
}

# `TRUE` while the body of a page's component runs.
mark_body <- function(value, fn) {
  outer <- the$body
  on.exit(the$body <- outer)
  the$body <- value
  fn()
}

stop_body_read <- function() {
  cli::cli_abort(
    c(
      "A component read a reactive value outside a slot.",
      x = "The page would never follow it.",
      i = "Wrap the read in a function, such as {.code \\() count()}.",
      i = "Use {.fn peek} to read it once."
    ),
    class = "chime_body_read",
    call = NULL
  )
}

for (name in c("signal_read", "memo_read")) {
  replace_function(name, \(original) {
    \(node) {
      if (the$body) {
        stop_body_read()
      }
      original(node)
    }
  })
}
for (name in c("effect_run", "memo_peek", "untrack_run")) {
  replace_function(name, \(original) {
    \(x) mark_body(FALSE, \() original(x))
  })
}
replace_function("flush_effects", \(original) {
  \() mark_body(FALSE, original)
})
replace_function("open_page", \(original) {
  \(page, content) original(page, \() mark_body(TRUE, content))
})
replace_function("render_html", \(original) {
  \(x) {
    original(\() {
      if (is.function(x) && !ns$is_reactive(x)) mark_body(TRUE, x) else x
    })
  }
})

# Two handlers of one event both receive it, and two styles stay valid CSS.
replace_function("combine_attributes", \(original) {
  \(attribs) {
    apart <- grepl("^(on|bind)_", names(attribs))
    styled <- names(attribs) == "style"
    attribs[styled] <- lapply(attribs[styled], end_style)
    c(original(attribs[!apart]), attribs[apart])
  }
})

end_style <- function(x) {
  if (is.function(x)) {
    return(\() end_style(x()))
  }
  if (length(x)) paste0(x, ";")
}

replace_function("log_error", \(original) {
  \(cnd, where) {
    if (inherits(cnd, "rlang_error") && !is.null(cnd$call)) {
      where <- paste0(where, ", ", format_error_call(conditionCall(cnd)))
    }
    original(cnd, where)
  }
})

S7::method(peek, S7::class_function) <- \(x) untrack(x())

check_signal <- ns$check_signal
check_function <- ns$check_function

# as_reactive() ---------------------------------------------------------------

as_reactive <- function(
  x,
  check = NULL,
  arg = caller_arg(x),
  call = caller_env()
) {
  check_required(x, arg = arg, call = call)
  if (the$body) {
    tryCatch(x, chime_body_read = \(cnd) abort_body_read(arg, call))
  }
  if (is.function(x) && !ns$is_reactive(x) && length(formals(args(x)))) {
    cli::cli_abort(
      c(
        "{.arg {arg}} must be a value or a function without arguments.",
        x = "This function has the argument {.arg {names(formals(args(x)))[[1]]}}."
      ),
      call = call
    )
  }

  if (!is.function(x)) {
    if (!is.null(check)) {
      check_prop(x, check, arg, call)
    }
    return(\() {
      if (the$body) {
        stop_body_read()
      }
      x
    })
  }
  if (is.null(check)) {
    return(x)
  }

  # The frame of the component is gone when a signal changes.
  component <- frame_call(call)
  read <- \() {
    value <- x()
    check_prop(value, check, arg, component)
    value
  }
  if (ns$is_reactive(x)) {
    attributes(read) <- attributes(x)
  }
  read
}

# `check` fails when it raises an error or returns `FALSE`.
check_prop <- function(value, check, arg, call) {
  named <- "arg" %in% names(formals(args(check)))
  tryCatch(
    {
      passed <- if (named) check(value, arg = arg) else check(value)
      if (isFALSE(passed)) {
        cli::cli_abort("{.arg {arg}} cannot be {.obj_type_friendly {value}}.")
      }
    },
    error = \(cnd) {
      cnd$call <- if (is.environment(call)) frame_call(call) else call
      stop(cnd)
    }
  )
}

abort_body_read <- function(arg, call) {
  passed <- eval(call("substitute", as.name(arg)), call)
  is_read <- is.call(passed) && length(passed) == 1 && is.name(passed[[1]])
  fixed <- if (is_read) {
    as_label(passed[[1]])
  } else {
    paste("\\()", as_label(passed))
  }
  cli::cli_abort(
    c(
      "{.arg {arg}} would never change.",
      x = "{.code {as_label(passed)}} reads a reactive value once.",
      i = "Pass {.code {arg} = {fixed}}."
    ),
    call = call
  )
}

# Components ------------------------------------------------------------------

tones <- c("neutral", "good", "bad")

badge <- function(label, tone = "neutral", ...) {
  tone <- as_reactive(tone, \(tone) arg_match(tone, tones))
  tags$span(class = \() paste0("badge badge-", tone()), ..., label)
}

button <- function(..., type = "button") {
  tags$button(class = "button", type = type, ...)
}

confirm_button <- function(label, on_confirm, ...) {
  check_function(on_confirm)
  asking <- signal(FALSE)
  click <- function() {
    if (asking()) {
      on_confirm()
    }
    update(asking, \(x) !x)
  }
  button(on_click = click, ..., show(asking, "Are you sure?", fallback = label))
}

text_field <- function(
  label,
  bind_value = signal(""),
  problem = NULL,
  ...,
  type = "text"
) {
  check_signal(bind_value)
  problem <- as_reactive(problem, \(problem) {
    check_string(problem, allow_null = TRUE)
  })
  is_wrong <- \() !is.null(problem())

  tags$label(
    label,
    tags$input(
      type = type,
      bind_value = bind_value,
      `aria-invalid` = is_wrong,
      ...
    ),
    show(is_wrong, \() tags$small(problem()))
  )
}

card <- function(..., header = NULL, footer = NULL) {
  tags$section(
    class = "card",
    if (!is.null(header)) tags$header(header),
    ...,
    if (!is.null(footer)) tags$footer(footer)
  )
}

user_card <- function(user, ...) {
  user <- as_reactive(user, is.list)
  card(
    header = \() user()$name,
    tags$p(\() user()$email),
    badge(\() user()$role, tone = \() {
      if (user()$role == "admin") "good" else "neutral"
    }),
    ...
  )
}

data_table <- function(
  rows,
  key = NULL,
  format = base::format,
  on_select = NULL,
  ...
) {
  rows <- as_reactive(rows, is.data.frame)
  check_function(format)
  check_function(on_select, allow_null = TRUE)

  tags$table(
    ...,
    tags$caption(\() paste(nrow(rows()), "rows")),
    tags$thead(tags$tr(each(\() names(rows()), \(name) tags$th(name)))),
    tags$tbody(each(rows, key = key, \(row) {
      tags$tr(
        on_click = if (!is.null(on_select)) \() on_select(row),
        lapply(unname(row), \(cell) tags$td(format(cell)))
      )
    }))
  )
}

# basecoat --------------------------------------------------------------------

coat_badge <- function(..., variant = "default") {
  variant <- as_reactive(variant)
  view(\() basecoat::bc_badge(..., variant = variant()))
}

coat_field <- function(
  label,
  id,
  bind_value = signal(""),
  problem = NULL,
  disabled = FALSE,
  ...
) {
  check_signal(bind_value)
  problem <- as_reactive(problem)
  disabled <- as_reactive(disabled, check_bool)

  view(
    \() {
      basecoat::bc_input(
        label = label,
        id = id,
        bind_value = bind_value,
        disabled = disabled(),
        invalid = !is.null(problem()),
        ...
      )
    },
    show(\() !is.null(problem()), tags$p(role = "alert", problem))
  )
}

coat_card <- function(..., header = NULL, footer = NULL) {
  body <- tags$section(...)
  basecoat::bc_card(
    !!!body$attribs,
    if (!is.null(header)) basecoat::bc_card_header(header),
    basecoat::bc_card_body(body$children),
    if (!is.null(footer)) basecoat::bc_card_footer(footer)
  )
}

# Checks ----------------------------------------------------------------------

library(testthat)

helper <- new.env(parent = ns)
source(
  file.path(
    dirname(sub(
      "--file=",
      "",
      grep("--file=", commandArgs(), value = TRUE)[1]
    )),
    "../tests/testthat/helper-page.R"
  ),
  local = helper
)
open_test_page <- helper$new_test_page
last_html <- function(page) {
  ops <- page$patches()
  ops[[length(ops)]][[3]]
}

test_that("a prop can be a value, a signal, a memo or a function", {
  tone <- signal("good")
  for (x in list("good", tone, memo(\() tone()), \() tone())) {
    expect_match(render_html(\() badge("New", tone = x)), "badge badge-good")
  }
  page <- open_test_page(\() badge("New", tone = tone))
  set(tone, "bad")
  expect_equal(page$patches(), list(list("a", "1", "class", "badge badge-bad")))
})

test_that("checks name the component and the prop", {
  expect_badge_error <- function(expr, pattern) {
    cnd <- expect_error(expr, pattern)
    expect_equal(as_label(conditionCall(cnd)[[1]]), "badge")
  }
  expect_badge_error(badge("New", tone = "loud"), "`tone` must be one of")
  expect_badge_error(badge("New", tone = toupper), "has the argument `x`")

  tone <- signal("good")
  page <- open_test_page(\() badge("New", tone = tone))
  logged <- NULL
  replace_function("log_error", \(original) {
    \(cnd, where) {
      logged <<- capture.output(original(cnd, where), type = "message")
    }
  })
  set(tone, "loud")
  expect_match(logged[[1]], "badge()", fixed = TRUE)
  expect_match(logged[[2]], "`tone` must be one of")
  expect_error(data_table(1), "`rows` cannot be a number")
  expect_error(user_card(), "`user` is absent")
})

test_that("a read outside a slot is an error that shows the fix", {
  user <- signal(list(name = "Ada", email = "ada@example.com", role = "admin"))
  expect_error(render_html(\() user_card(user())), "Pass `user = user`.")
  expect_error(render_html(\() badge(user()$name)), "outside a slot")
  expect_error(
    render_html(\() badge("New", tone = user()$role)),
    "Pass `tone = \\() user()$role`.",
    fixed = TRUE
  )
  expect_error(render_html(\() tags$p(paste(user()$name))), "outside a slot")
  expect_match(render_html(\() tags$p(peek(user)$name)), "Ada")
  expect_match(render_html(\() view(\() user_card(user()))), "Ada")

  early <- function(label) {
    label <- as_reactive(label)
    tags$p(if (nzchar(label())) "Has a label")
  }
  expect_error(render_html(\() early("New")), "outside a slot")
})

test_that("the body can start effects, memos and handlers that read", {
  seen <- NULL
  page <- open_test_page(\() {
    count <- signal(1)
    double <- memo(\() count() * 2)
    effect(\() seen <<- double())
    set(count, 2)
    start <- signal(peek(double))
    button(on_click = \() set(start, start() + 1), start)
  })
  expect_equal(seen, 4)
  page$act("1")
  expect_equal(last_html(page), "5")
})

test_that("a callback runs when the component calls it", {
  deleted <- 0
  page <- open_test_page(\() {
    confirm_button("Delete", \() deleted <<- deleted + 1)
  })
  page$act("1")
  expect_equal(last_html(page), "Are you sure?")
  expect_equal(deleted, 0)
  page$act("1")
  expect_equal(deleted, 1)
})

test_that("a component and its caller can handle the same event", {
  heard <- character()
  page <- open_test_page(\() {
    button(
      on_click = \(event) heard <<- c(heard, event$type),
      on_click = prevent_default(\() heard <<- c(heard, "second")),
      "Save"
    )
  })
  page$act("1")
  expect_equal(heard, c("click", "second"))
})

test_that("a two-way prop writes to the caller's signal", {
  name <- signal("Ada")
  problem <- \() if (!nzchar(name())) "Enter a name."
  page <- open_test_page(\() {
    text_field("Name", name, problem, placeholder = "Ada")
  })
  expect_match(page$body, "placeholder=\"Ada\"")
  page$act("1", value = "", type = "input")
  expect_equal(name(), "")
  expect_equal(last_html(page), "<small>Enter a name.</small>")

  expect_error(
    text_field("Name", memo(\() "Ada")),
    "`bind_value` must be a signal"
  )
  expect_error(text_field("Name", "Ada"), "`bind_value` must be a signal")
  expect_match(render_html(text_field("Name")), "value=\"\"")
})

test_that("the caller's attributes reach the root and its children the body", {
  html <- render_html(card(id = "me", class = "wide", "Hello", header = "Hi"))
  expect_match(
    html,
    "<section class=\"card wide\" id=\"me\"><header>Hi</header>Hello"
  )
  html <- render_html(tags$p(style = "color: red", style = \() "margin: 0"))
  expect_match(html, "color: red; margin: 0;")
})

test_that("a component does not know that its data is still loading", {
  ada <- list(name = "Ada", email = "ada@example.com", role = "admin")
  answer <- helper$new_deferred()
  user <- NULL
  page <- open_test_page(\() {
    user <<- resource(\() answer$promise)
    suspense(user_card(user), fallback = "Loading...")
  })
  expect_match(page$body, "^<!--c:1-->Loading")
  answer$resolve(ada)
  helper$settle_promises()
  ops <- page$patches()
  expect_true(any(vapply(
    ops,
    \(op) identical(op[1:3], list("w", "1", "content")),
    NA
  )))
  expect_true(any(vapply(ops, \(op) identical(op[[3]], "Ada"), NA)))
  expect_match(render_html(user_card(ada)), "badge badge-good")

  expect_match(
    render_html(\() {
      user <- resource(\() stop("No connection"))
      error_boundary(user_card(user), fallback = \(error) {
        conditionMessage(error)
      })
    }),
    "No connection"
  )
  expect_false(is_pending(as_reactive(user, is.list)))
})

test_that("a table takes a data frame or a signal", {
  people <- data.frame(name = c("Ada", "Grace"), born = c(1815, 1906))
  rows <- signal(people)
  chosen <- NULL
  page <- open_test_page(\() {
    data_table(rows, key = \(row) row$name, on_select = \(row) {
      chosen <<- row$name
    })
  })
  expect_equal(
    render_html(data_table(rows, key = \(row) row$name)),
    render_html(data_table(people))
  )
  set(rows, people[2, ])
  ops <- vapply(page$patches(), `[[`, "", 1)
  expect_setequal(ops, c("h", "l"))
  handler <- regmatches(page$body, gregexpr("data-ch=\"[^\"]+", page$body))[[1]]
  page$act(sub("data-ch=\"", "", handler[[2]]))
  expect_equal(chosen, "Grace")
  expect_match(
    render_html(data_table(people, format = \(x) paste0("*", x))),
    "*1815",
    fixed = TRUE
  )
})

test_that("basecoat components take reactive props", {
  variant <- signal("default")
  page <- open_test_page(\() coat_badge("New", variant = variant))
  set(variant, "destructive")
  html <- last_html(page)
  expect_match(html, "data-variant=\"destructive\"")

  name <- signal("Ada")
  problem <- \() if (!nzchar(name())) "Enter a name."
  page <- open_test_page(\() coat_field("Name", "name", name, problem))
  id <- sub(".*<input[^>]* data-ch=\"([^\"]+)\".*", "\\1", page$body)
  page$act(id, value = "", type = "input")
  html <- paste(unlist(page$patches()), collapse = "")
  expect_match(html, "aria-invalid=\"true\"")
  expect_match(html, "Enter a name.")

  html <- render_html(coat_card(id = "me", "Hello", header = "Hi"))
  expect_match(
    html,
    "<div class=\"card\" id=\"me\"><header>Hi</header><section>Hello"
  )
})

test_that("a plain prop adds no graph nodes", {
  created <- 0
  for (name in c("signal_create", "memo_create", "effect_create")) {
    replace_function(name, \(original) {
      \(...) {
        created <<- created + 1
        original(...)
      }
    })
  }
  props <- lapply(1:1000, \(i) as_reactive(i, is.numeric))
  expect_equal(created, 0)
})

# Cost ------------------------------------------------------------------------

median_ms <- function(expr, times = 5) {
  expr <- substitute(expr)
  env <- parent.frame()
  median(replicate(times, system.time(eval(expr, env))[["elapsed"]])) * 1000
}

plain_badge <- function(label, tone = "neutral") {
  tags$span(class = paste0("badge badge-", tone), label)
}
show_rows <- function(row) {
  page <- ns$new_page(base = "_chime/")
  ns$open_page(page, \() tags$ul(each(1:1000, row)))
  ns$close_page(page)
}
unchecked <- median_ms(
  for (i in 1:1e4) {
    as_reactive(i)
  }
) /
  10
checked <- median_ms(
  for (i in 1:1e4) {
    as_reactive("a", check_string)
  }
) /
  10
cat(sprintf("as_reactive()               %.1f us\n", unchecked))
cat(sprintf("as_reactive(check_string)   %.1f us\n", checked))
cat(sprintf(
  "1000 rows, plain R badge    %.0f ms\n",
  median_ms(show_rows(\(i) plain_badge(i)))
))
cat(sprintf(
  "1000 rows, badge            %.0f ms\n",
  median_ms(show_rows(\(i) badge(i)))
))
