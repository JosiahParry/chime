Handler <- new_class(
  "Handler",
  properties = list(
    fn = class_function,
    debounce = class_any,
    prevent = class_any,
    stop = class_any
  )
)

#' Event handlers
#'
#' Give a tag an attribute named `on_` and an event, such as `on_click`, with a
#' function as its value. These functions change how the browser treats the
#' event.
#'
#' * `prevent_default()` stops the browser's own reaction, such as following a
#'   link.
#' * `stop_propagation()` stops handlers on the elements around this one.
#' * `debounce()` waits until the user pauses. It accepts a signal too, for
#'   `bind_value`.
#'
#' @param fn Function, or another of these handlers.
#' @param ms Number. Milliseconds without a new event before chime sends the
#'   last one.
#' @return An event handler.
#' @details
#' chime calls the function with a list that describes the event, or without
#' arguments if it has none. The list has these elements:
#'
#' * `type`: the event, such as `"click"`
#' * `value` and `checked`: the state of the input
#' * `key`: the key of a keyboard event, such as `"Enter"`
#' * `alt`, `ctrl`, `meta`, and `shift`: whether the user held that key
#' * `form`: for `on_submit`, a list with the value of each named field
#' * `data`: the `data-` attributes of the element
#'
#' Browsers do not send every event to the elements around its target. For
#' example, `on_focus` and `on_mouseenter` ignore the elements inside this one,
#' and `on_focusin` and `on_mouseover` do not.
#'
#' A click, a change, a submit, a lost focus, or the Enter key sends other
#' delayed events first, so its handler reads the current values.
#'
#' The browser sends all of these, so check them like any other request.
#'
#' Slots wait until a handler ends, then run once. An error in a handler goes to
#' the R console, and the page keeps working. `on_submit` always prevents the default, because the
#' browser would leave the page.
#' @export
#' @examples
#' library(htmltools)
#'
#' query <- signal("")
#'
#' view(
#'   tags$input(type = "search", bind_value = debounce(query, 300)),
#'   tags$a(href = "/help", on_click = prevent_default(\() set(query, "help"))),
#'   tags$input(on_keydown = \(event) if (event$key == "Enter") set(query, event$value))
#' )
prevent_default <- function(fn) {
  handler <- as_handler(fn)
  handler@prevent <- TRUE
  handler
}

#' @rdname prevent_default
#' @export
stop_propagation <- function(fn) {
  handler <- as_handler(fn)
  handler@stop <- TRUE
  handler
}

#' @rdname prevent_default
#' @export
debounce <- function(fn, ms = 250) {
  check_number_whole(ms, min = 0)
  handler <- as_handler(fn)
  handler@debounce <- ms
  handler
}

as_handler <- function(x, arg = caller_arg(x), call = caller_env()) {
  if (inherits(x, "chime::Handler")) {
    return(x)
  }
  if (!is.function(x)) {
    stop_input_type(x, "a function", arg = arg, call = call)
  }
  Handler(fn = x, debounce = NULL, prevent = FALSE, stop = FALSE)
}

# The browser names an element and an event type. Only a handler in the page's
# table can run.
#
# A slot that renders again reuses its ids, and the user may click before the
# new HTML arrives. Each record therefore stores the first message after which
# the browser shows it, and an event runs the handler the user saw.
#
# `bound` is the type of event that a binding uses. The browser takes the state
# of such an input from new HTML, even when its attributes stay the same.
write_events <- function(id, events, ctx, bound = NULL) {
  if (length(events) == 0L) {
    return("")
  }
  types <- unique(names(events))
  if ("upload" %in% types) {
    add_dependency(ctx$page, script_part("upload"))
  }
  specs <- vapply(
    types,
    function(type) {
      handlers <- unname(events[names(events) == type])
      add_handler(
        ctx,
        paste0(id, ":", type),
        lapply(handlers, function(x) x@fn)
      )
      delay <- unlist(lapply(handlers, function(x) x@debounce))
      flags <- c(
        if (
          type == "submit" || any(vapply(handlers, function(x) x@prevent, NA))
        ) {
          "p"
        },
        if (any(vapply(handlers, function(x) x@stop, NA))) "s",
        if (length(delay)) paste0("d", max(delay)),
        if (type %in% bound) "b"
      )
      paste(c(type, flags), collapse = ":")
    },
    ""
  )
  write_attribute("data-ch-on", paste(specs, collapse = " "))
}

add_handler <- function(ctx, key, fns) {
  page <- ctx$page
  record <- new.env(parent = emptyenv())
  record$key <- key
  record$fns <- fns
  record$from <- 0
  record$live <- TRUE
  ctx$handlers[[length(ctx$handlers) + 1L]] <- record
  page$fresh[[length(page$fresh) + 1L]] <- record
  page$handlers[[key]] <- c(page$handlers[[key]], record)
}

# `expr` returns whether the browser needs a patch to see the new handlers.
with_handlers <- function(page, expr) {
  if (page$rendering) {
    return(expr)
  }
  page$rendering <- TRUE
  page$fresh <- list()
  on.exit(page$rendering <- FALSE)
  from <- if (isTRUE(expr)) page$seq + 1 else 0
  for (record in page$fresh) {
    record$from <- from
  }
  page$fresh <- list()
}

retire_handlers <- function(page, ctx) {
  for (record in ctx$handlers) {
    record$live <- FALSE
  }
  keys <- vapply(ctx$handlers, function(record) record$key, "")
  page$retired <- c(page$retired, keys)
}

# Drop the records no event can reach any more.
prune_handlers <- function(page) {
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

find_handler <- function(page, key, seq) {
  records <- if (is_string(key)) page$handlers[[key]]
  seen <- Filter(function(record) record$from <= seq, records)
  if (length(seen)) seen[[length(seen)]]
}

run_handler <- function(page, record, event) {
  on_failure <- function(cnd) log_error(cnd, sprintf("`on_%s`", event$type))
  tryCatch(
    {
      value <- run_in(page$scope, function() {
        untrack(batch(call_all(record$fns, event)))
      })
      if (promises::is.promising(value)) {
        promises::catch(promises::as.promise(value), on_failure)
      }
    },
    error = on_failure
  )
  invisible()
}

call_all <- function(fns, event) {
  value <- NULL
  for (fn in fns) {
    value <- if (length(formals(args(fn)))) fn(event) else fn()
  }
  value
}

fits_integer <- function(x) x %% 1 == 0 & abs(x) <= .Machine$integer.max

# Two-way binding -------------------------------------------------------------

bind_input <- function(id, tag, bound, ctx) {
  if (length(bound) > 1L) {
    cli::cli_abort("An input can have one binding, not {length(bound)}.")
  }
  name <- names(bound)
  if (!is.function(bound[[1L]]) && !inherits(bound[[1L]], "chime::Handler")) {
    check_signal(bound[[1L]], arg = name)
  }
  handler <- as_handler(bound[[1L]], arg = name)
  target <- handler@fn
  check_signal(target, arg = name)

  if (name == "bind_checked") {
    return(bind_checked(
      id,
      handler,
      target,
      ctx,
      peek_as = isTRUE,
      read = function(event) {
        isTRUE(event$checked)
      }
    ))
  }
  if (name != "bind_value") {
    cli::cli_abort(
      "Use {.arg bind_value} or {.arg bind_checked}, not {.arg {name}}."
    )
  }
  if (identical(tag$attribs$type, "radio")) {
    own <- as_text(tag$attribs$value %||% "on")
    return(bind_checked(
      id,
      handler,
      target,
      ctx,
      peek_as = function(value) identical(as_text(value), own),
      read = function(event) convert_input(own, peek(target))
    ))
  }
  bind_value(id, tag, handler, target, ctx)
}

bind_checked <- function(id, handler, target, ctx, peek_as, read) {
  shown <- NULL
  first <- TRUE
  follow(ctx, function() {
    checked <- peek_as(target())
    if (!first && !identical(checked, shown)) {
      push_op(ctx$page, list("p", id, "checked", checked))
    }
    shown <<- checked
    first <<- FALSE
  })
  handler@fn <- function(event) {
    shown <<- isTRUE(event$checked)
    set(target, read(event))
  }
  list(
    html = write_attribute("checked", if (isTRUE(shown)) TRUE),
    events = list(change = handler)
  )
}

bind_value <- function(id, tag, handler, target, ctx) {
  # The value the browser already shows. chime does not send it back, so the
  # cursor stays where it is.
  shown <- NULL
  first <- TRUE
  is_select <- tag$name == "select"
  write <- function(value) {
    text <- as_text(value)
    text[is.na(text)] <- ""
    if (is_select) I(text) else paste(text, collapse = " ")
  }

  follow(ctx, function() {
    value <- target()
    if (!first && !identical(value, shown)) {
      push_op(ctx$page, list("p", id, "value", write(value)))
    }
    shown <<- value
    first <<- FALSE
  })
  handler@fn <- function(event) {
    value <- convert_input(event$value, peek(target))
    shown <<- value
    set(target, value)
  }

  text <- write(shown)
  events <- list(handler)
  names(events) <- if (is_select) "change" else "input"
  if (is_select) {
    if (!ctx$page$live) {
      return(list(html = "", events = events, selected = text))
    }
    json <- yyjsonr::write_json_str(as.list(text), auto_unbox = TRUE)
    return(list(html = write_attribute("data-ch-value", json), events = events))
  }
  if (tag$name == "textarea") {
    # HTML drops the first newline of a textarea.
    return(list(html = "", text = paste0("\n", escape(text)), events = events))
  }
  list(html = write_attribute("value", text), events = events)
}

# A static page has no script to choose the option of a bound <select>.
is_selected <- function(option, html, page) {
  if (is.null(page$selected) || "selected" %in% names(option$attribs)) {
    return(FALSE)
  }
  value <- option$attribs$value
  if (is.function(value)) {
    value <- value()
  }
  own <- if (is.null(value)) trimws(html) else escape(paste(as_text(value)))
  own %in% vapply(page$selected, escape, "")
}

# The browser sends text. Give it the type of the signal's current value.
convert_input <- function(text, like) {
  text <- as.character(unlist(text))
  if (is.numeric(like)) {
    number <- suppressWarnings(as.numeric(text))
    if (length(number) == 0L) {
      number <- NA_real_
    }
    return(
      if (is.integer(like) && all(fits_integer(number), na.rm = TRUE)) {
        as.integer(number)
      } else {
        number
      }
    )
  }
  text
}
