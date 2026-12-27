library(htmltools)

# A server and an HTTP client share one R process, so requests run while
# later handles events.
local_server <- function(router, env = parent.frame()) {
  server <- doorbell::serve(router, port = 0, block = FALSE)
  withr::defer(server$stop(), envir = env)
  server$url()
}

fetch <- function(url) {
  out <- NULL
  promises::then(
    promises::promise(function(resolve, reject) {
      curl::curl_fetch_multi(url, done = resolve, fail = reject)
    }),
    function(value) out <<- value
  )
  run_until(function() {
    curl::multi_run(timeout = 0, poll = TRUE)
    !is.null(out)
  })
  out$text <- rawToChar(out$content)
  Encoding(out$text) <- "UTF-8"
  out
}

# Speaks the protocol of inst/www/chime.js.
open_client <- function(url, page, origin = NULL, env = parent.frame()) {
  headers <- if (!is.null(origin)) list(Origin = origin)
  client <- new.env()
  client$messages <- list()
  client$closed <- FALSE
  client$socket <- websocket::WebSocket$new(
    paste0(sub("^http", "ws", url), "/_chime/socket"),
    headers = headers
  )
  client$socket$onMessage(function(event) {
    client$messages[[length(client$messages) + 1L]] <- event$data
  })
  client$socket$onClose(function(event) client$closed <- TRUE)
  client$socket$onError(function(event) client$closed <- TRUE)
  client$send <- function(...) {
    client$socket$send(yyjsonr::write_json_str(list(...), auto_unbox = TRUE))
  }
  client$wait <- function(n) run_until(function() length(client$messages) >= n)
  opened <- FALSE
  client$socket$onOpen(function(event) {
    opened <<- TRUE
    client$send(type = "hello", page = page, seq = 0)
  })
  # The server may be closing it already.
  withr::defer(try(client$socket$close(), silent = TRUE), envir = env)
  run_until(function() opened || client$closed)
  client
}

page_token <- function(html) {
  sub("^.*data-chime-page=\"([0-9a-f]+)\".*$", "\\1", html)
}

skip_if_no_client <- function() {
  skip_if_not_installed("websocket")
  skip_if_not_installed("curl")
  skip_on_cran()
}

counter <- function(start = "0") {
  count <- signal(as.numeric(start))
  view(
    tags$button(on_click = \() set(count, count() + 1), "Add"),
    tags$p(count)
  )
}

test_that("a click travels to R and its patch travels back", {
  skip_if_no_client()
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get("/health", "ok") |>
      doorbell::route_get("/", \() {
        tagList(tags$head(tags$title("Count <1>")), counter())
      })
  )

  expect_identical(fetch(paste0(url, "/health"))$text, "ok")
  page <- fetch(url)
  expect_identical(page$status_code, 200L)
  expect_match(page$text, "<title>Count &lt;1&gt;</title>", fixed = TRUE)
  expect_match(page$text, "<p><!--c:2-->0<!--/c:2--></p>", fixed = TRUE)
  expect_match(fetch(paste0(url, "/_chime/chime.js"))$text, "use strict")

  token <- page_token(page$text)
  client <- open_client(url, token)
  client$send(
    type = "event",
    seq = 0,
    handler = "1:click",
    event = list(type = "click")
  )
  expect_true(client$wait(1))
  expect_identical(client$messages[[1]], "[1.0,[[\"h\",\"2\",\"1\"]],0.0]")

  # A second tab has its own signals.
  other <- page_token(fetch(url)$text)
  expect_false(identical(other, token))
  expect_no_match(render_html(the$pages[[other]]$id), token)
})

test_that("a browser that reconnects receives what it missed", {
  skip_if_no_client()
  shared <- signal("a")
  url <- local_server(doorbell::route_get(doorbell::router(), "/", \() {
    tags$p(shared)
  }))
  token <- page_token(fetch(url)$text)

  first <- open_client(url, token)
  expect_true(run_until(\() !is.null(the$pages[[token]]$socket)))
  first$socket$close()
  expect_true(run_until(\() is.null(the$pages[[token]]$socket)))
  set(shared, "b")

  second <- open_client(url, token)
  expect_true(second$wait(1))
  expect_match(second$messages[[1]], "\"b\"")
})

test_that("a page ends when its browser stays away", {
  skip_if_no_client()
  withr::local_options(chime.grace_seconds = 0.1)
  ended <- FALSE
  url <- local_server(doorbell::route_get(doorbell::router(), "/", \() {
    on_cleanup(\() ended <<- TRUE)
    view("hi")
  }))
  token <- page_token(fetch(url)$text)
  expect_true(run_until(\() ended))
  expect_null(the$pages[[token]])

  client <- open_client(url, token)
  expect_true(client$wait(1))
  expect_identical(client$messages[[1]], "{\"gone\":true}")
})

test_that("the socket rejects other origins, bad ids and bad messages", {
  skip_if_no_client()
  url <- local_server(doorbell::route_get(doorbell::router(), "/", counter))
  token <- page_token(fetch(url)$text)

  evil <- open_client(url, token, origin = "https://evil.example")
  expect_true(run_until(\() evil$closed))
  expect_null(the$pages[[token]]$socket)

  same <- open_client(url, token, origin = url)
  expect_true(run_until(\() !is.null(the$pages[[token]]$socket)))
  same$socket$send("{not json")
  expect_true(run_until(\() same$closed))

  withr::local_options(chime.max_message_bytes = 2000)
  long <- sprintf('{"type":"ping","seq":0,"x":"%s"}', strrep("a", 2000))
  for (message in list(long, as.raw(1:3), '{"type":"ping"}')) {
    client <- open_client(url, token)
    expect_true(run_until(\() !is.null(the$pages[[token]]$socket)))
    client$socket$send(message)
    expect_true(run_until(\() client$closed))
    expect_true(run_until(\() is.null(the$pages[[token]]$socket)))
  }
})

test_that("an app receives path parameters and works below another router", {
  skip_if_no_client()
  user <- \(req) view(tags$p("user ", req$params$id, req$query$tab))
  inner <- doorbell::route_get(doorbell::router(), "/users/{id}", user)
  url <- local_server(
    doorbell::router() |> doorbell::nest_router("/admin", inner)
  )
  page <- fetch(paste0(url, "/admin/users/7?tab=x"))
  expect_match(page$text, "<p>user 7x</p>", fixed = TRUE)
  expect_match(page$text, "src=\"../../_chime/chime.js", fixed = TRUE)
})

test_that("a visitor over the limit gets a 503", {
  skip_if_no_client()
  withr::local_options(chime.max_pages = 0)
  url <- local_server(doorbell::route_get(doorbell::router(), "/", counter))
  expect_identical(fetch(url)$status_code, 503L)
})

test_that("chime serves HTML dependencies and nothing beside them", {
  skip_if_no_client()
  dir <- withr::local_tempdir()
  dir.create(file.path(dir, "lib"))
  writeLines("body{}", file.path(dir, "lib", "a.css"))
  writeLines("secret", file.path(dir, "secret.txt"))
  dependency <- htmlDependency(
    "demo",
    "1.0",
    file.path(dir, "lib"),
    stylesheet = "a.css",
    all_files = FALSE
  )
  url <- local_server(doorbell::route_get(doorbell::router(), "/", \() {
    view(attachDependencies(tags$p("x"), dependency))
  }))

  expect_match(fetch(url)$text, "_chime/lib/demo-1.0/a.css")
  expect_match(fetch(paste0(url, "/_chime/lib/demo-1.0/a.css"))$text, "body")
  bad <- fetch(paste0(url, "/_chime/lib/demo-1.0/%2e%2e%2fsecret.txt"))
  expect_no_match(bad$text, "secret")
  expect_identical(bad$status_code, 404L)
  other <- fetch(paste0(url, "/_chime/lib/other/a.css"))
  expect_identical(other$status_code, 404L)
})

test_that("a new dependency loads in an open page", {
  dependency <- htmlDependency(
    "late",
    "1.0",
    c(href = "https://example.com"),
    script = "a.js"
  )
  on <- signal(FALSE)
  t <- new_test_page(\() {
    show(on, \() attachDependencies(tags$p("x"), dependency))
  })
  set(on, TRUE)
  ops <- t$patches()
  expect_identical(vapply(ops, `[[`, "", 1), c("d", "h"))
})

test_that("origins compare without case or scheme", {
  expect_true(is_allowed_origin(NULL, "a.com", character()))
  expect_true(is_allowed_origin("https://A.com", "a.com", character()))
  expect_false(is_allowed_origin(
    "https://a.com.evil.com",
    "a.com",
    character()
  ))
  expect_false(is_allowed_origin("null", "a.com", character()))
  expect_true(is_allowed_origin("https://b.com", "a.com", "https://b.com"))
})

test_that("a page that falls too far behind closes", {
  withr::local_options(chime.max_backlog_bytes = 50)
  x <- signal("a")
  t <- new_test_page(\() tags$p(x))
  # One patch of any size is fine, even before the socket connects.
  set(x, strrep("b", 100))
  expect_identical(the$pages[[t$page$id]], t$page)
  expect_snapshot(set(x, strrep("c", 100)))
  expect_null(the$pages[[t$page$id]])
})

test_that("a connected browser that confirms nothing loses its page", {
  withr::local_options(chime.max_backlog_bytes = 50)
  x <- signal("a")
  t <- new_test_page(\() tags$p(x))
  sent <- 0
  t$page$socket <- list(
    send = function(text) sent <<- sent + 1,
    close = function(...) NULL
  )
  # One large patch is fine.
  set(x, strrep("b", 5000))
  expect_equal(sent, 1)
  expect_identical(the$pages[[t$page$id]], t$page)

  expect_message(set(x, strrep("c", 5000)), "did not confirm")
  expect_null(the$pages[[t$page$id]])
})

test_that("a page ends when its connected browser goes silent", {
  withr::local_options(chime.silent_seconds = 0.2)
  t <- new_test_page(\() "hi")
  t$page$socket <- list(send = \(text) NULL, close = \(...) NULL)
  t$page$heard <- now()
  watch_page(t$page)
  later::later(\() receive_message(t$page, list(type = "ping", seq = 0)), 0.1)

  started <- now()
  expect_true(run_until(\() is.null(the$pages[[t$page$id]])))
  expect_gte(now() - started, 0.28)
})

test_that("a resource read in the component body gives a 500", {
  skip_if_no_client()
  app <- \() {
    data <- resource(\() new_deferred()$promise)
    tags$p(data())
  }
  router <- doorbell::router() |>
    doorbell::route_get("/health", "ok") |>
    doorbell::route_get("/", app)
  url <- local_server(router)
  pages <- length(the$pages)
  expect_message(page <- fetch(url), "still loading")
  expect_identical(page$status_code, 500L)
  expect_length(the$pages, pages)
  expect_identical(fetch(paste0(url, "/health"))$text, "ok")
})

test_that("deep JSON never reaches the parser", {
  skip_if_no_client()
  url <- local_server(doorbell::route_get(doorbell::router(), "/", counter))
  client <- open_client(url, page_token(fetch(url)$text))
  ping <- "{\"type\":\"ping\",\"seq\":0,\"x\":%s}"
  # Brackets in a string are text.
  text <- paste0("\"\\\"", strrep("[", 1000), "\"")
  client$socket$send(sprintf(ping, text))
  expect_true(client$wait(1))
  expect_identical(client$messages[[1]], "{\"pong\":true}")

  deep <- paste0(strrep("[", 4e5), strrep("]", 4e5))
  client$socket$send(sprintf(ping, deep))
  expect_true(run_until(\() client$closed))
})

test_that("a socket must say hello first, and soon", {
  skip_if_no_client()
  local_mocked_bindings(hello_seconds = 0.3)
  url <- local_server(doorbell::route_get(doorbell::router(), "/", counter))
  token <- page_token(fetch(url)$text)

  connect <- function(first = NULL) {
    out <- new.env()
    out$closed <- FALSE
    socket <- websocket::WebSocket$new(
      paste0(sub("^http", "ws", url), "/_chime/socket")
    )
    socket$onOpen(\(event) if (!is.null(first)) socket$send(first))
    socket$onClose(\(event) out$closed <- TRUE)
    out
  }
  silent <- connect()
  long <- connect(strrep(" ", 2000))
  good <- open_client(url, token)
  expect_true(run_until(\() silent$closed && long$closed))
  expect_false(good$closed)
})

test_that("a new visitor replaces the oldest page without a browser", {
  withr::defer(lapply(list_pages(), close_page))
  lapply(list_pages(), close_page)
  withr::local_options(chime.max_pages = 2)
  first <- new_test_page(\() "a")$page
  second <- new_test_page(\() "b")$page
  first$connected <- TRUE
  third <- new_test_page(\() "c")$page
  third$connected <- TRUE
  expect_null(the$pages[[second$id]])
  expect_length(the$pages, 2)
  # Every page has a browser now.
  refused <- finish_visit(view("d"), NULL, NULL, NULL)
  expect_identical(refused$status, 503L)
  expect_length(the$pages, 2)
})

# What a browser makes of a relative URL.
resolve_path <- function(path, relative) {
  folder <- sub("[^/]*$", "", path)
  while (startsWith(relative, "../")) {
    relative <- sub("^../", "", relative)
    folder <- sub("[^/]+/$", "", folder)
  }
  paste0(folder, relative)
}

test_that("a page finds its script from any path", {
  skip_if_no_client()
  url <- local_server(
    doorbell::route_get(
      doorbell::router(),
      "/f/{*rest}",
      \(req, n = 1, ...) {
        view(paste(req$params$rest, n))
      }
    )
  )
  for (path in c("/f/a", "/f/a/b/c", "/f/a%2Fb/c")) {
    text <- fetch(paste0(url, path))$text
    script <- sub(".*src=\"([^\"?]+chime.js).*", "\\1", text)
    expect_identical(
      resolve_path(path, script),
      "/_chime/chime.js"
    )
  }
})

test_that("state and context values reach the app and any component", {
  skip_if_no_client()
  name <- function(suffix = "") {
    tags$p(
      use_context("user")$name,
      use_context("theme", "light"),
      use_context("plan"),
      is.null(use_context("nothing", "default")),
      suffix
    )
  }
  app <- function(req, state, other = "default") {
    user <- provide_context("user", list(name = req$query$as))
    view(name(), \() name("!"), tags$b(user$name, state$plan, other))
  }
  url <- local_server(
    doorbell::router() |>
      doorbell::add_state(
        plan = "team",
        user = list(name = "state"),
        nothing = NULL
      ) |>
      doorbell::route_get("/", app)
  )
  text <- fetch(paste0(url, "?as=Ann"))$text
  expect_match(text, "<p>AnnlightteamTRUE</p>", fixed = TRUE)
  expect_match(text, "<p>AnnlightteamTRUE!</p>", fixed = TRUE)
  expect_match(text, "<b>Annteamdefault</b>", fixed = TRUE)
  expect_null(use_context("user"))
  expect_null(use_context("plan"))
})

test_that("provide_context() never reaches another visitor", {
  skip_if_no_client()
  greeting <- function() tags$p("I am ", use_context("user", "nobody"))
  find_user <- function() {
    promises::promise(\(resolve, reject) {
      later::later(\() resolve("ann"), 0.05)
    })
  }
  provide <- function() {
    provide_context("user", "ann")
    NULL
  }
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get("/", \() view(greeting())) |>
      doorbell::route_get("/promise", \() {
        promises::then(find_user(), \(user) {
          provide_context("user", user)
          view(greeting())
        })
      }) |>
      doorbell::route_get("/view", \() {
        promises::then(find_user(), \(user) {
          view(\() {
            provide_context("user", user)
            greeting()
          })
        })
      }) |>
      doorbell::route_get(
        "/layer",
        \() view(greeting()),
        layers = list(provide)
      )
  )
  for (path in c("/promise", "/layer")) {
    expect_message(
      page <- fetch(paste0(url, path)),
      "must run while a page renders"
    )
    expect_identical(page$status_code, 500L)
  }
  expect_match(
    fetch(paste0(url, "/view"))$text,
    "<p>I am ann</p>",
    fixed = TRUE
  )
  expect_match(fetch(url)$text, "<p>I am nobody</p>", fixed = TRUE)
  expect_error(provide(), "must run while a page renders")
  expect_identical(use_context("user", "nobody"), "nobody")
})

test_that("a layer guards a page and its socket", {
  skip_if_no_client()
  allowed <- TRUE
  guard <- \() if (!allowed) doorbell::response("No", status = 403L)
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get("/", counter, layers = list(guard))
  )
  page <- fetch(url)
  expect_identical(page$status_code, 200L)
  token <- page_token(page$text)
  allowed <- FALSE
  expect_identical(fetch(url)$status_code, 403L)
  client <- open_client(url, token)
  expect_true(client$wait(1))
  expect_identical(client$messages[[1]], "{\"gone\":true}")
  expect_true(run_until(\() client$closed))
  expect_null(the$pages[[token]]$socket)
  allowed <- TRUE
  client <- open_client(url, token)
  expect_true(run_until(\() !is.null(the$pages[[token]]$socket)))
})

test_that("reload_pages() tells every tab of a user", {
  skip_if_no_client()
  url <- local_server(
    doorbell::router() |>
      doorbell::add_state(user = "ann") |>
      doorbell::route_get("/", \(state) view(state$user))
  )
  tokens <- vapply(1:4, \(i) page_token(fetch(url)$text), "")
  test <- environment()
  clients <- lapply(tokens, \(token) open_client(url, token, env = test))
  expect_true(run_until(\() {
    all(vapply(tokens, \(token) !is.null(the$pages[[token]]$socket), NA))
  }))
  expect_identical(reload_pages(\(user) user == "ann"), 4L)
  expect_true(run_until(\() all(vapply(clients, \(x) x$closed, NA))))
  for (client in clients) {
    expect_identical(client$messages, list("{\"gone\":true}"))
  }
})

test_that("reload_pages() closes the pages it matches", {
  skip_if_no_client()
  clicks <- character()
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get("/", \(req) {
        user <- provide_context("user", req$query$as)
        tags$button(on_click = \() clicks <<- c(clicks, user))
      })
  )
  tokens <- vapply(c("ann", "bo"), "", FUN = \(who) {
    page_token(fetch(paste0(url, "?as=", who))$text)
  })
  test <- environment()
  clients <- lapply(tokens, \(token) open_client(url, token, env = test))
  expect_true(run_until(\() {
    all(vapply(tokens, \(token) !is.null(the$pages[[token]]$socket), NA))
  }))
  expect_identical(reload_pages(\(user) user == "ann"), 1L)
  expect_identical(reload_pages(\(team) TRUE), 0L)
  for (client in clients) {
    client$send(
      type = "event",
      seq = 0,
      handler = "1:click",
      event = list(type = "click")
    )
  }
  expect_true(clients$ann$wait(1))
  expect_identical(clients$ann$messages[[1]], "{\"gone\":true}")
  expect_true(run_until(\() clients$ann$closed))
  expect_identical(clicks, "bo")
  expect_false(clients$bo$closed)
  expect_gte(reload_pages(\() TRUE), 1L)
  expect_null(the$pages[[tokens[["bo"]]]])
})

test_that("only pages with something live connect to R", {
  skip_if_no_client()
  closed <- 0
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get("/tags", \() {
        on_cleanup(\() closed <<- closed + 1)
        tags$p("Hello")
      }) |>
      doorbell::route_get("/json", \() list(a = 1)) |>
      doorbell::route_get("/text", \() "hi") |>
      doorbell::route_get("/click", \() {
        tags$div(tags$p(tags$button(on_click = \() 1)))
      }) |>
      doorbell::route_get("/later", \() {
        promises::promise_resolve(tags$p(\() "x"))
      }) |>
      doorbell::route_get("/lang", \() {
        tags$html(lang = "nb", tags$head(tags$title("Hjem")), tags$p(\() "x"))
      })
  )
  get <- \(path) fetch(paste0(url, path))$text
  static <- get("/tags")
  expect_match(static, "<p>Hello</p>")
  expect_no_match(static, "chime")
  expect_identical(closed, 1)
  expect_identical(get("/json"), "{\"a\":1.0}")
  expect_identical(get("/text"), "hi")
  expect_match(get("/click"), "data-chime-page")
  expect_match(get("/later"), "data-chime-page")
  expect_match(get("/lang"), "<html lang=\"nb\">", fixed = TRUE)
  expect_match(get("/lang"), "<title>Hjem</title>", fixed = TRUE)
})

test_that("a check that takes time keeps what the browser sent meanwhile", {
  skip_if_no_client()
  clicks <- 0
  slow <- FALSE
  wait <- \() {
    if (slow) {
      promises::promise(\(resolve, reject) {
        later::later(\() resolve(NULL), 0.1)
      })
    }
  }
  page <- \() tags$button(on_click = \() clicks <<- clicks + 1)
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get("/", page, layers = list(wait))
  )
  token <- page_token(fetch(url)$text)
  slow <- TRUE
  client <- open_client(url, token)
  client$send(
    type = "event",
    seq = 0,
    handler = "1:click",
    event = list(type = "click")
  )
  expect_true(run_until(\() clicks == 1))
})

test_that("a handler that fails leaves nothing behind", {
  skip_if_no_client()
  closed <- 0
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get("/", \() {
        count <- signal(0)
        on_cleanup(\() closed <<- closed + 1)
        stop("broken")
      }) |>
      doorbell::route_get("/page", \() tags$p(signal(1)))
  )
  expect_message(page <- fetch(url), "broken")
  expect_identical(page$status_code, 500L)
  expect_equal(closed, 1)
  expect_true(is_at_root())
  expect_match(fetch(paste0(url, "/page"))$text, "data-chime-page")
  expect_true(is_at_root())
})

test_that("only a page with an htmlwidget loads widgets.js", {
  skip_if_no_client()
  widgets <- htmltools::htmlDependency("htmlwidgets", "1.0", c(href = "/lib"))
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get("/", \() tags$p(signal(1))) |>
      doorbell::route_get("/widget", \() view(widgets))
  )
  expect_no_match(fetch(url)$text, "widgets.js", fixed = TRUE)
  text <- fetch(paste0(url, "/widget"))$text
  src <- sub("^.*src=\"([^\"]+/widgets[.]js)\".*$", "\\1", text)
  expect_match(fetch(paste0(url, "/", src))$text, "staticRender")
})

# Sends files the way inst/www/upload.js does.
send_file <- function(
  url,
  page,
  path,
  element = "1",
  headers = list(),
  query = paste0("?name=", curl::curl_escape(basename(path)))
) {
  handle <- curl::new_handle()
  bytes <- readBin(path, "raw", file.size(path))
  curl::handle_setopt(
    handle,
    post = TRUE,
    postfieldsize = length(bytes),
    postfields = bytes
  )
  headers <- c(list(`Content-Type` = "text/csv"), headers)
  curl::handle_setheaders(handle, .list = headers)
  out <- NULL
  curl::curl_fetch_multi(
    paste0(url, "/_chime/upload/", page, "/", element, query),
    done = function(value) out <<- value,
    handle = handle
  )
  run_until(function() {
    curl::multi_run(timeout = 0, poll = TRUE)
    !is.null(out)
  })
  out$status_code
}

local_csv <- function(text = "x\n1\n2", env = parent.frame()) {
  withr::local_tempfile(lines = text, fileext = ".csv", .local_envir = env)
}

upload_token <- function(url) page_token(fetch(url)$text)

test_that("on_upload gets the file and its path", {
  skip_if_no_client()
  event <- NULL
  rows <- signal(0)
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get("/", \() {
        view(
          tags$input(
            type = "file",
            on_upload = \(e) {
              event <<- e
              set(rows, nrow(read.csv(e$file$path)))
            }
          ),
          tags$p(rows)
        )
      })
  )
  page <- upload_token(url)
  client <- open_client(url, page)
  csv <- local_csv()
  expect_identical(send_file(url, page, csv), 204L)
  expect_true(client$wait(1))
  expect_match(client$messages[[1]], "2", fixed = TRUE)

  expect_identical(event$type, "upload")
  expect_named(event$file, c("name", "type", "size", "path"))
  expect_identical(event$file$name, basename(csv))
  expect_identical(event$file$type, "text/csv")
  expect_equal(event$file$size, file.size(csv))
  expect_match(event$file$path, "[.]csv$")
  expect_identical(readLines(event$file$path), readLines(csv))
})

test_that("on_upload_progress runs once per percent, before on_upload", {
  skip_if_no_client()
  events <- list()
  record <- \(e) events[[length(events) + 1]] <<- e
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get("/", \() {
        tags$input(
          type = "file",
          on_upload = record,
          on_upload_progress = record
        )
      })
  )
  page <- upload_token(url)
  big <- withr::local_tempfile()
  writeBin(as.raw(sample(0:255, 5e6, TRUE)), big)
  expect_identical(send_file(url, page, big), 204L)
  last <- events[[length(events)]]
  expect_identical(last$type, "upload")
  expect_identical(tools::md5sum(last$file$path)[[1]], tools::md5sum(big)[[1]])
  percents <- vapply(events[-length(events)], \(e) e$percent, 0)
  expect_gt(length(percents), 1)
  expect_true(all(diff(percents) > 0))
  expect_equal(percents[[length(percents)]], 100)

  # An empty file has no progress.
  events <- list()
  empty <- withr::local_tempfile(lines = character())
  expect_identical(send_file(url, page, empty), 204L)
  expect_length(events, 1)
  expect_equal(events[[1]]$file$size, 0)
  expect_true(file.exists(events[[1]]$file$path))
})

test_that("an upload stops when its page closes", {
  skip_if_no_client()
  ran <- FALSE
  page <- NULL
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get("/", \() {
        tags$input(
          type = "file",
          on_upload = \() ran <<- TRUE,
          on_upload_progress = \() close_page(the$pages[[page]])
        )
      })
  )
  page <- upload_token(url)
  expect_identical(send_file(url, page, local_csv()), 404L)
  expect_false(ran)
})

test_that("the files of a page go away with it", {
  skip_if_no_client()
  path <- NULL
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get("/", \() {
        tags$input(type = "file", on_upload = \(e) path <<- e$file$path)
      })
  )
  page <- upload_token(url)
  send_file(url, page, local_csv())
  expect_true(file.exists(path))
  close_page(the$pages[[page]])
  expect_false(file.exists(path))
})

test_that("an upload needs an open page and an on_upload", {
  skip_if_no_client()
  ran <- 0
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get("/", \() {
        view(
          tags$input(type = "file", on_upload = \() ran <<- ran + 1),
          tags$button(on_click = \() ran <<- ran + 100)
        )
      })
  )
  page <- upload_token(url)
  csv <- local_csv()
  expect_identical(send_file(url, "none", csv), 404L)
  expect_identical(send_file(url, page, csv, element = "2"), 404L)
  other <- list(Origin = "https://example.com")
  expect_identical(send_file(url, page, csv, headers = other), 403L)
  expect_equal(ran, 0)
  expect_identical(send_file(url, page, csv), 204L)
  expect_equal(ran, 1)
  expect_identical(send_file(url, page, csv, query = ""), 400L)
  expect_equal(ran, 1)
})

test_that("an upload repeats the check of its route", {
  skip_if_no_client()
  allowed <- TRUE
  later <- FALSE
  ran <- 0
  check <- function(req) {
    refusal <- if (!allowed) doorbell::response("No", status = 403L)
    if (later) promises::promise_resolve(refusal) else refusal
  }
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get(
        "/",
        \() tags$input(type = "file", on_upload = \() ran <<- ran + 1),
        layers = list(check)
      )
  )
  page <- upload_token(url)
  csv <- local_csv()
  for (later in c(FALSE, TRUE)) {
    allowed <- TRUE
    expect_identical(send_file(url, page, csv), 204L)
    allowed <- FALSE
    expect_identical(send_file(url, page, csv), 403L)
  }
  expect_equal(ran, 2)
})

test_that("an error in on_upload leaves the page open", {
  skip_if_no_client()
  log <- local_log()
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get("/", \() {
        tags$input(type = "file", on_upload = \() stop("broken file"))
      })
  )
  page <- upload_token(url)
  expect_identical(send_file(url, page, local_csv()), 204L)
  expect_match(log$text, "broken file")
  expect_false(is.null(the$pages[[page]]))
})

test_that("only a page with an on_upload loads upload.js", {
  page <- new_test_page(\() tags$button(on_click = \() NULL))$page
  expect_null(page$dependencies[["chime-upload"]])

  shown <- signal(FALSE)
  test <- new_test_page(\() {
    \() if (shown()) tags$input(type = "file", on_upload = \() NULL)
  })
  expect_null(test$page$dependencies[["chime-upload"]])
  set(shown, TRUE)
  ops <- test$patches()
  expect_true(any(vapply(ops, \(op) grepl("upload.js", op[[2]]), NA)))
})

test_that("an open page keeps nothing of the content it rendered", {
  skip_if_no_client()
  kept <- NULL
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get("/", \(req) {
        x <- signal("a")
        content <- tags$p("Large")
        marker <- new.env()
        attr(content, "marker") <- marker
        kept <<- rlang::new_weakref(marker)
        rm(marker)
        out <- view(tags$main(
          class = \() x(),
          content,
          tags$button(on_click = \() x())
        ))
        rm(content)
        on.exit(rm(out))
        out
      })
  )
  token <- page_token(fetch(url)$text)
  expect_false(is.null(the$pages[[token]]))
  gc()
  expect_null(rlang::wref_key(kept))
})

test_that("a dependency with any version can load twice", {
  dependency <- function(version) {
    htmlDependency("d", version, c(href = "https://a.com"), script = "a.js")
  }
  twice <- function(...) {
    versions <- c(...)
    page <- new_test_page(\() {
      tagList(lapply(versions, dependency), \() "x")
    })$page
    page$dependencies$d$html
  }
  html <- "<script src=\"https://a.com/a.js\"></script>\n"
  expect_identical(twice("1", "1"), html)
  expect_identical(twice("1.0-beta", "1.0-beta"), html)
  page <- new_test_page(\() {
    tagList(dependency("1"), dependency("2"), dependency("1.5"), \() "x")
  })$page
  expect_identical(as.character(page$dependencies$d$version), "2")
})

test_that("a dependency can have no files", {
  dependency <- htmlDependency("d", "1", "", head = "<meta name=\"a\">")
  page <- new_test_page(\() tagList(dependency, \() "x"))$page
  expect_identical(page$dependencies$d$html, "<meta name=\"a\">\n")
})

test_that("a socket that closes during a check leaves its page to expire", {
  skip_if_no_client()
  withr::local_options(chime.grace_seconds = 0.6)
  slow <- FALSE
  wait <- \() {
    if (slow) {
      promises::promise(\(resolve, reject) {
        later::later(\() resolve(NULL), 0.3)
      })
    }
  }
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get("/", counter, layers = list(wait))
  )
  token <- page_token(fetch(url)$text)
  slow <- TRUE
  client <- open_client(url, token)
  run_until(\() FALSE, 0.05)
  client$socket$close()
  expect_true(run_until(\() is.null(the$pages[[token]]), 2))
})

test_that("a file that arrives in part goes away", {
  skip_if_no_client()
  ran <- FALSE
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get("/", \() {
        tags$input(type = "file", on_upload = \() ran <<- TRUE)
      })
  )
  page <- upload_token(url)
  uploads <- function() list.files(tempdir(), "^upload-.*[.]part$")
  port <- as.integer(sub("^.*:([0-9]+).*$", "\\1", url))
  connection <- socketConnection("127.0.0.1", port, open = "r+b")
  writeBin(
    charToRaw(paste0(
      "POST /_chime/upload/",
      page,
      "/1?name=a.part HTTP/1.1\r\n",
      "Host: 127.0.0.1\r\nContent-Length: 1000\r\n\r\nonly this"
    )),
    connection
  )
  expect_true(run_until(\() length(uploads()) == 1))
  close(connection)
  expect_true(run_until(\() length(uploads()) == 0))
  expect_false(ran)
  expect_false(is.null(the$pages[[page]]))
})

test_that("an interrupt while a page starts or closes ends what it created", {
  ended <- 0
  content <- \() {
    on_cleanup(\() ended <<- ended + 1)
    tags$p(\() "x")
  }
  page <- new_test_page(content)$page
  stop_now <- TRUE
  stop_once <- function(...) {
    if (stop_now) {
      stop_now <<- FALSE
      interrupt()
    }
  }
  local({
    local_mocked_bindings(cancel_expiry = stop_once)
    tryCatch(close_page(page), interrupt = \(cnd) NULL)
  })
  expect_identical(ended, 1)
  expect_null(the$pages[[page$id]])

  stop_now <- TRUE
  local({
    local_mocked_bindings(new_page = stop_once)
    tryCatch(new_test_page(content), interrupt = \(cnd) NULL)
  })
  expect_identical(ended, 2)
})

test_that("a browser connects again after an interrupt in a layer", {
  skip_if_no_client()
  stop_now <- FALSE
  layer <- \() {
    if (stop_now) {
      stop_now <<- FALSE
      interrupt()
    }
  }
  url <- local_server(
    doorbell::router() |>
      doorbell::route_get("/", counter, layers = list(layer))
  )
  token <- page_token(fetch(url)$text)
  first <- new.env()
  stop_now <- TRUE
  # The interrupt can arrive in either call.
  catch <- \(expr) tryCatch(expr, interrupt = \(cnd) NULL)
  catch(open_client(url, token, env = first))
  catch(run_until(\() FALSE, 0.2))
  expect_false(stop_now)
  expect_null(the$pages[[token]]$socket)
  expect_true(run_until(\() length(doorbell:::.doorbell$ws) == 0, 2))
  open_client(url, token)
  expect_true(run_until(\() !is.null(the$pages[[token]]$socket), 2))
})
