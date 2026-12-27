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
  page$id <- if (live) {
    paste(format(openssl::rand_bytes(24)), collapse = "")
  } else {
    "static"
  }
  page$live <- live
  page$base <- base
  # Runs the layers of the page's route for a later request.
  page$check <- NULL
  page$request <- NULL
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
  page$title <- NULL
  page$dependencies <- list()
  page$started <- FALSE
  page
}

push_op <- function(page, op) {
  if (page$live) {
    page$ops[[length(page$ops) + 1L]] <- op
    the$outgoing[[page$id]] <- page
  }
}

# Run the waiting effects, then send each page its patches.
settle <- function() {
  # An interrupt can stop one effect. The ones behind it, and the patches, then
  # wait until R is idle. A tryCatch() would make each write 25% slower.
  stopped <- TRUE
  on.exit(
    if (stopped) {
      later::later(function() {
        tryCatch(settle(), error = function(cnd) log_error(cnd, "an effect"))
      })
    }
  )
  failure <- flush_effects()
  stopped <- FALSE
  if (length(the$outgoing) == 0L || !is_settled()) {
    raise(failure)
    return(invisible())
  }
  over <- list()
  # An interrupt in here would lose the patches of these pages for good.
  suspendInterrupts({
    pages <- the$outgoing
    the$outgoing <- list()
    for (page in pages) {
      ops <- page$ops
      page$ops <- list()
      swaps <- page$swaps
      if (length(swaps)) {
        page$swaps <- list()
        changed <- !vapply(
          names(swaps),
          function(id) identical(swaps[[id]], page$shown[[id]]),
          NA
        )
        swaps <- swaps[changed]
        page$shown[names(swaps)] <- swaps
        ops <- c(
          ops,
          unname(Map(
            function(id, part) list("w", id, part),
            names(swaps),
            swaps
          ))
        )
      }

      if (length(ops)) {
        page$seq <- page$seq + 1
        text <- to_json(list(page$seq, ops, page$edit))
        page$sent[[as.character(page$seq)]] <- text
        # The largest message does not count, so one patch can have any size. chime
        # counts unconfirmed messages, not `ws$buffered()`, because it stores them
        # until the browser confirms them.
        limit <- getOption("chime.max_backlog_bytes", 1e6)
        if (!is.null(page$socket)) {
          limit <- 10 * limit
        }
        sizes <- nchar(unlist(page$sent), "bytes")
        if (sum(sizes) - max(sizes) > limit) {
          # The browser loads the page again if it returns.
          cli::cli_inform(c(
            "!" = "Closed a page because its browser did not confirm its patches.",
            i = "The option {.code chime.max_backlog_bytes} sets the limit."
          ))
          over[[length(over) + 1L]] <- page
          next
        }
        if (!is.null(page$socket)) {
          page$socket$send(text)
        }
      }

      # Drop the handler records no event can reach any more.
      keys <- unique(page$retired)
      page$retired <- character()
      for (key in keys) {
        records <- page$handlers[[key]]
        live <- vapply(records, function(record) record$live, NA)
        # Nothing replaces the records after the last live one.
        n <- max(0L, which(live))
        records <- records[seq_len(n)]
        waiting <- vapply(
          seq_along(records),
          function(i) i < n && records[[i + 1L]]$from > page$acked,
          NA
        )
        records <- records[live[seq_len(n)] | waiting]
        if (length(records)) {
          page$handlers[[key]] <- utils::tail(records, 5L)
          # A replaced record waits for the browser's next message.
          if (length(records) > 1L) page$retired <- c(page$retired, key)
        } else {
          utils::remhash(page$handlers, key)
        }
      }
    }
  })
  # The user's cleanup runs here.
  for (page in over) {
    close_page(page)
  }
  raise(failure)
  invisible()
}

to_json <- function(x) {
  text <- yyjsonr::write_json_str(x, json_options)
  # Text from an old file may not be UTF-8. It must not stop the other pages.
  if (!validUTF8(text)) {
    text <- iconv(text, "UTF-8", "UTF-8", sub = "\ufffd")
  }
  text
}

json_options <- yyjsonr::opts_write_json(
  auto_unbox = TRUE,
  yyjson_write_flag = yyjsonr::yyjson_write_flag$YYJSON_WRITE_ALLOW_INVALID_UNICODE
)

# How long a new socket can take to name its page.
hello_seconds <- 5
silent_seconds <- function() getOption("chime.silent_seconds", 600)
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

# Close the page unless a socket connects in time.
expire_page <- function(page) {
  cancel_expiry(page)
  page$expiry <- later::later(
    function() close_page(page),
    getOption("chime.grace_seconds", 30)
  )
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
  # Also after an interrupt in this function.
  on.exit(scope_dispose(page$scope))
  utils::remhash(the$pages, page$id)
  the$outgoing[[page$id]] <- NULL
  page$live <- FALSE
  cancel_expiry(page)
  if (!is.null(page$socket)) {
    socket <- page$socket
    page$socket <- NULL
    socket$close()
  }
  invisible()
}

#' Reload open pages
#'
#' Closes the pages that `when` returns `TRUE` for, in every tab and window. Each
#' browser then loads its page again, and gets what the visitor can see now.
#'
#' @param when Function. It names values that the handler of the page gave to
#'   [provide_context()], or that come from [doorbell::add_state()].
#' @return The number of pages, invisibly.
#' @details
#' chime skips a page without a value that `when` names.
#'
#' The pages stop at once, and their browsers reload half a second later. By then
#' a browser has the new cookie of the response that signs its user out.
#' @export
#' @examples
#' sign_out <- function(req) {
#'   id <- req$session$user_id
#'   reload_pages(\(user) identical(user$id, id))
#'   doorbell::redirect("/sign-in") |> doorbell::clear_session()
#' }
reload_pages <- function(when) {
  check_function(when)
  names <- setdiff(names2(formals(args(when))), "...")
  absent <- new.env()
  pages <- Filter(
    function(page) {
      values <- run_in(page$scope, function() {
        lapply(set_names(names), use_context, default = absent)
      })
      found <- !vapply(values, identical, NA, absent)
      all(found) && isTRUE(inject(when(!!!values)))
    },
    list_pages()
  )
  lapply(pages, function(page) {
    socket <- page$socket
    page$socket <- NULL
    close_page(page)
    if (!is.null(socket)) {
      later::later(
        function() {
          socket$send("{\"gone\":true}")
          socket$close(1000L, "Page closed")
        },
        0.5
      )
    }
  })
  invisible(length(pages))
}

# The socket ------------------------------------------------------------------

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

is_scalar_number <- function(x) {
  is.numeric(x) && length(x) == 1L && is.finite(x)
}

find_page <- function(message) {
  if (is_string(message$page) && nzchar(message$page)) {
    the$pages[[message$page]]
  }
}

# Runs the layers of the page's route again, because the user can sign out while
# a tab is offline.
check_visitor <- function(message, req, then) {
  page <- find_page(message)
  refusal <- if (!is.null(page$check)) page$check(req, page$request)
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
