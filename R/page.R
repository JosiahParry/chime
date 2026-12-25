# One page per open browser tab.
#
# A message to the browser is `[seq, ops, edit]`, where `edit` is the last edit
# of an input that chime received. An op is an array:
#   ["h", slot, html]                 replace the content of a slot
#   ["a", element, name, value]       set an attribute, or remove it for null
#   ["p", element, property, value]   set `value` or `checked`
#   ["w", boundary, part]             show "content" or "fallback"
#   ["d", html]                       add tags to the <head>
#
# chime stores each message until the browser confirms it, so a tab that
# reconnects misses nothing.

new_page <- function(live = TRUE, base = "") {
  page <- new.env(parent = emptyenv())
  page$id <- if (live) new_token() else "static"
  page$live <- live
  page$base <- base
  page$context <- NULL
  page$check <- NULL
  page$scope <- NULL
  page$socket <- NULL
  page$expiry <- NULL
  page$heard <- 0
  page$connected <- FALSE
  page$edit <- 0
  # The value of the static <select> that chime renders.
  page$selected <- NULL

  page$ops <- list()
  page$swaps <- list()
  page$shown <- list()
  page$seq <- 0
  page$acked <- 0
  page$sent <- list()

  page$handlers <- utils::hashtab()
  page$fresh <- list()
  page$retired <- character()
  page$rendering <- FALSE

  page$head <- character()
  page$dependencies <- list()
  page$started <- FALSE
  page
}

new_token <- function() {
  paste(format(openssl::rand_bytes(24)), collapse = "")
}

push_op <- function(page, op) {
  if (page$live) {
    page$ops[[length(page$ops) + 1L]] <- op
    the$outgoing[[page$id]] <- page
  }
}

# Forget the boundaries of a row that is gone. Its ids never come back.
forget_shown <- function(page, id) {
  if (length(page$shown)) {
    page$shown <- page$shown[!startsWith(names(page$shown), paste0(id, "."))]
  }
}

# A boundary can change more than once in a flush. Only the last state counts.
swap_boundary <- function(ctx, id, part) {
  forget_html(ctx)
  page <- ctx$page
  if (page$live) {
    page$swaps[[id]] <- part
    the$outgoing[[page$id]] <- page
  }
}

send_pages <- function() {
  if (length(the$outgoing) == 0L || !is_settled()) {
    return(invisible())
  }
  pages <- the$outgoing
  the$outgoing <- list()
  for (page in pages) {
    send_page(page)
  }
}

send_page <- function(page) {
  swaps <- page$swaps
  changed <- !vapply(
    names(swaps),
    function(id) identical(swaps[[id]], page$shown[[id]]),
    NA
  )
  swaps <- swaps[changed]
  page$shown[names(swaps)] <- swaps
  ops <- c(
    page$ops,
    unname(Map(function(id, part) list("w", id, part), names(swaps), swaps))
  )
  page$ops <- list()
  page$swaps <- list()

  if (length(ops)) {
    page$seq <- page$seq + 1
    text <- to_json(list(page$seq, ops, page$edit))
    page$sent[[as.character(page$seq)]] <- text
    if (is_behind(page)) {
      # The browser loads the page again if it returns.
      cli::cli_inform(c(
        "!" = "Closed a page because its browser did not confirm its patches.",
        i = "The option {.code chime.max_backlog_bytes} sets the limit."
      ))
      close_page(page)
      return()
    }
    if (!is.null(page$socket)) {
      page$socket$send(text)
    }
  }
  prune_handlers(page)
}

# The largest message does not count, so one patch can have any size. chime
# counts unconfirmed messages, not `ws$buffered()`, because it stores them until
# the browser confirms them.
is_behind <- function(page) {
  limit <- max_backlog()
  if (!is.null(page$socket)) {
    limit <- 10 * limit
  }
  sizes <- nchar(unlist(page$sent), "bytes")
  sum(sizes) - max(sizes) > limit
}

to_json <- function(x) yyjsonr::write_json_str(x, auto_unbox = TRUE)

max_backlog <- function() getOption("chime.max_backlog_bytes", 1e6)
max_message <- function() getOption("chime.max_message_bytes", 1e6)
max_pages <- function() getOption("chime.max_pages", 1000)
hello_seconds <- function() 5
grace_seconds <- function() getOption("chime.grace_seconds", 30)
silent_seconds <- function() getOption("chime.silent_seconds", 600)

# Render a new page. Returns the HTML of its body.
open_page <- function(page, content) {
  page$scope <- page$scope %||% scope_create()
  the$pages[[page$id]] <- page
  on.exit(if (!page$started) close_page(page))
  body <- batch(run_in(page$scope, function() {
    provide_context("chime_error", log_view_error)
    if (!is.null(page$context)) {
      provide_context("chime_router_context", page$context)
    }
    page$rendering <- TRUE
    html <- untrack(render(content(), new_context(page)))
    page$rendering <- FALSE
    page$fresh <- list()
    html
  }))
  page$started <- TRUE
  the$opened <- (the$opened %||% 0) + 1
  page$opened <- the$opened
  expire_page(page)
  body
}

log_view_error <- function(cnd) {
  log_error(cnd, "a view")
  NULL
}

list_pages <- function() {
  pages <- list()
  utils::maphash(the$pages, function(id, page) {
    pages[[length(pages) + 1L]] <<- page
  })
  pages
}

# Report whether another page can open. The oldest page whose browser never
# connected makes room for it.
make_room <- function() {
  if (length(the$pages) >= max_pages()) {
    waiting <- Filter(function(page) !page$connected, list_pages())
    if (length(waiting)) {
      opened <- vapply(waiting, function(page) page$opened, 0)
      close_page(waiting[[which.min(opened)]])
    }
  }
  length(the$pages) < max_pages()
}

# Close the page unless a socket connects in time.
expire_page <- function(page) {
  cancel_expiry(page)
  page$expiry <- later::later(function() close_page(page), grace_seconds())
}

# A browser can disappear without closing its socket. An open tab sends a ping
# every 20 seconds, or every minute when it is in the background.
watch_page <- function(page, wait = silent_seconds()) {
  cancel_expiry(page)
  page$expiry <- later::later(
    function() {
      left <- page$heard + silent_seconds() - now()
      if (left > 0) watch_page(page, left) else close_page(page)
    },
    wait
  )
}

now <- function() as.numeric(Sys.time())

cancel_expiry <- function(page) {
  if (is.function(page$expiry)) {
    page$expiry()
  }
  page$expiry <- NULL
}

close_page <- function(page) {
  if (is.null(the$pages[[page$id]])) {
    return(invisible())
  }
  utils::remhash(the$pages, page$id)
  the$outgoing[[page$id]] <- NULL
  page$live <- FALSE
  cancel_expiry(page)
  if (!is.null(page$socket)) {
    socket <- page$socket
    page$socket <- NULL
    socket$close()
  }
  scope_dispose(page$scope)
  invisible()
}

#' Reload open pages
#'
#' Closes the pages that `when` returns `TRUE` for, in every tab and window. Each
#' browser then loads its page again, and gets what the visitor can see now.
#'
#' @param when Function. It names values from [doorbell::add_context()], and receives
#'   those that the page loaded with.
#' @return The number of pages, invisibly.
#' @details
#' chime skips a page whose router does not provide a value that `when` names.
#'
#' The pages stop at once, and their browsers reload half a second later. By then
#' a browser has the new cookie of the response that signs its user out.
#' @export
#' @examples
#' sign_out <- function(user) {
#'   id <- user$id
#'   reload_pages(\(user) identical(user$id, id))
#'   doorbell::redirect("/sign-in") |> doorbell::clear_session()
#' }
reload_pages <- function(when) {
  check_function(when)
  pages <- Filter(function(page) matches_page(page, when), list_pages())
  for (page in pages) {
    socket <- page$socket
    page$socket <- NULL
    close_page(page)
    if (!is.null(socket)) {
      send_away(socket)
    }
  }
  invisible(length(pages))
}

matches_page <- function(page, when) {
  names <- setdiff(names2(formals(args(when))), "...")
  absent <- new.env()
  find <- page$context %||% function(name, default) default
  values <- lapply(set_names(names), find, default = absent)
  if (some(values, identical, absent)) {
    return(FALSE)
  }
  isTRUE(inject(when(!!!values)))
}

some <- function(x, f, ...) any(vapply(x, f, NA, ...))

send_away <- function(socket) {
  force(socket)
  later::later(
    function() {
      socket$send("{\"gone\":true}")
      socket$close(1000L, "Page closed")
    },
    0.5
  )
}

# The socket ------------------------------------------------------------------

accept_socket <- function(ws, req, origins) {
  if (!is_allowed_origin(req$header("origin"), req$header("host"), origins)) {
    ws$close(1008L, "Origin not allowed")
    return(invisible())
  }
  page <- NULL
  early <- list()
  checking <- FALSE
  stop_waiting <- later::later(
    function() ws$close(1008L, "No hello"),
    hello_seconds()
  )

  ws$onMessage(function(binary, message) {
    limit <- if (is.null(page)) 1000 else max_message()
    message <- read_message(binary, message, limit)
    if (is.null(message)) {
      return(ws$close(1008L, "Invalid message"))
    }
    if (checking) {
      # The browser sends what it stored right after its hello.
      early[[length(early) + 1L]] <<- message
    } else if (message$type == "hello" && is.null(page)) {
      stop_waiting()
      checking <<- TRUE
      check_visitor(message, req, function(allowed) {
        checking <<- FALSE
        page <<- connect_page(ws, message, allowed)
        for (message in early) {
          if (!is.null(page) && identical(page$socket, ws)) {
            receive_message(page, message)
          }
        }
        early <<- list()
      })
    } else if (!is.null(page) && identical(page$socket, ws)) {
      receive_message(page, message)
    }
  })

  ws$onClose(function() {
    stop_waiting()
    # A newer socket may have replaced this one.
    if (!is.null(page) && identical(page$socket, ws)) {
      page$socket <- NULL
      expire_page(page)
    }
  })
}

is_allowed_origin <- function(origin, host, origins) {
  # Browsers always send an origin, so its absence means another client. That
  # client still needs a page id.
  if (is.null(origin)) {
    return(TRUE)
  }
  origin <- tolower(origin)
  same <- !is.null(host) &&
    identical(sub("^https?://", "", origin), tolower(host))
  same || origin %in% tolower(origins)
}

read_message <- function(binary, message, limit = max_message()) {
  if (binary || nchar(message, "bytes") > limit || is_deep(message)) {
    return(NULL)
  }
  message <- tryCatch(yyjsonr::read_json_str(message), error = function(cnd) {
    NULL
  })
  valid <- is.list(message) &&
    is_string(message$type) &&
    is_scalar_number(message$seq)
  if (valid) message
}

# yyjsonr recurses once per level, and deep JSON exhausts the C stack. No error
# handler can catch that, so count the brackets outside strings first.
is_deep <- function(json, limit = 32L) {
  brackets <- gsub(
    "\"(?:[^\"\\\\]++|\\\\.)*+\"|[^][{}\"]++",
    "",
    json,
    perl = TRUE,
    useBytes = TRUE
  )
  brackets <- charToRaw(brackets)
  step <- (brackets %in% charToRaw("[{")) - (brackets %in% charToRaw("]}"))
  any(cumsum(step) > limit)
}

is_scalar_number <- function(x) {
  is.numeric(x) && length(x) == 1L && is.finite(x)
}

find_page <- function(message) {
  if (is_string(message$page) && nzchar(message$page)) {
    the$pages[[message$page]]
  }
}

# Runs the `on_request()` functions of the page's route again, because the user
# can sign out while a tab is offline.
check_visitor <- function(message, req, then) {
  check <- find_page(message)$check
  refusal <- if (!is.null(check)) check(req)
  if (promises::is.promising(refusal)) {
    promises::then(
      refusal,
      function(refusal) then(is.null(refusal)),
      function(error) then(FALSE)
    )
  } else {
    then(is.null(refusal))
  }
}

connect_page <- function(ws, message, allowed = TRUE) {
  page <- if (allowed) find_page(message)
  if (is.null(page)) {
    ws$send("{\"gone\":true}")
    ws$close(1000L, "Page closed")
    return(NULL)
  }
  old <- page$socket
  page$socket <- ws
  page$connected <- TRUE
  page$heard <- now()
  watch_page(page)
  if (!is.null(old)) {
    old$close(1000L, "Replaced")
  }
  confirm_messages(page, message$seq)
  for (text in page$sent) {
    ws$send(text)
  }
  page
}

confirm_messages <- function(page, seq) {
  page$acked <- max(page$acked, min(seq, page$seq))
  if (length(page$sent)) {
    page$sent <- page$sent[as.numeric(names(page$sent)) > page$acked]
  }
}

receive_message <- function(page, message) {
  page$heard <- now()
  if (is_scalar_number(message$edit)) {
    page$edit <- max(page$edit, message$edit)
  }
  confirm_messages(page, message$seq)
  if (message$type == "ping") {
    return(page$socket$send("{\"pong\":true}"))
  }
  event <- message$event
  if (message$type != "event" || !is.list(event) || !is_string(event$type)) {
    return()
  }
  record <- find_handler(page, message$handler, message$seq)
  if (!is.null(record)) {
    event$form <- as.list(event$form)
    event$data <- as.list(event$data)
    run_handler(page, record, event)
  }
}
