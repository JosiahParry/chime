# The HTML of a tag, a view, or a component.
render_html <- function(x) {
  scope <- run_in_scope(\() {
    as.tags(view(if (is.function(x) && !is_reactive(x)) x() else x))
  })
  scope$end()
  scope$value
}

# Owns what `fn` creates, like a page does, until `end()`.
run_in_scope <- function(fn) {
  scope <- scope_create()
  list(
    value = run_in(scope, \() untrack(fn())),
    end = \() scope_dispose(scope)
  )
}

# A page without a browser. `act()` sends an event, and `patches()` returns the
# ops sent since the last call.
new_test_page <- function(content, env = parent.frame()) {
  scope <- scope_create_top()
  value <- run_in(scope, \() {
    provide_context("chime_error", log_view_error)
    untrack(content())
  })
  response <- finish_visit(
    view(value),
    scope,
    req = list(path = \() "/"),
    route = list()
  )
  id <- sub("^.*data-chime-page=\"([0-9a-f]+)\".*$", "\\1", response$body)
  page <- the$pages[[id]]
  body <- sub("^.*</head>\n<body>(.*)</body>\n</html>\n$", "\\1", response$body)
  read <- 0
  withr::defer(close_page(page), envir = env)
  list(
    page = page,
    body = body,
    act = function(handler, ..., type = "click", seq = page$seq) {
      receive_message(
        page,
        list(
          type = "event",
          seq = seq,
          handler = paste0(handler, ":", type),
          event = list(type = type, ...)
        )
      )
    },
    patches = function() {
      new <- page$sent[as.numeric(names(page$sent)) > read]
      read <<- page$seq
      unlist(
        lapply(new, function(text) {
          ops <- yyjsonr::read_json_str(text, arr_of_arrs_to_matrix = FALSE)[[
            2L
          ]]
          lapply(ops, as.list)
        }),
        recursive = FALSE,
        use.names = FALSE
      )
    }
  )
}

run_until <- function(done, timeout = 5) {
  end <- Sys.time() + timeout
  while (!done() && Sys.time() < end) {
    later::run_now(0.02)
  }
  done()
}

run_all <- function() {
  while (!later::loop_empty()) {
    later::run_now(1)
  }
}

# A promise the test resolves by hand.
new_deferred <- function() {
  out <- new.env()
  out$promise <- promises::promise(function(resolve, reject) {
    out$resolve <- resolve
    out$reject <- reject
  })
  out
}

settle_promises <- function() {
  for (i in 1:5) {
    later::run_now()
  }
}

# Rust hides messages from testthat, so collect what chime logs instead.
local_log <- function(env = parent.frame()) {
  out <- new.env()
  out$text <- character()
  testthat::local_mocked_bindings(
    log_error = function(cnd, where) {
      out$text <- c(out$text, conditionMessage(cnd))
    },
    .env = env
  )
  out
}
