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

retire_handlers <- function(page, ctx) {
  for (record in ctx$handlers) {
    record$live <- FALSE
  }
  keys <- vapply(ctx$handlers, function(record) record$key, "")
  page$retired <- c(page$retired, keys)
}

find_handler <- function(page, key, seq) {
  records <- if (is_string(key)) page$handlers[[key]]
  seen <- Filter(function(record) record$from <= seq, records)
  if (length(seen)) seen[[length(seen)]]
}

# How the message of Rust starts when a value or a scope is gone.
disposed_message <- "This value was disposed of"

run_handler <- function(page, record, event) {
  on_failure <- function(cnd) {
    # Work that ends after the page closed finds its signals gone.
    is_late <- !page$live && startsWith(conditionMessage(cnd), disposed_message)
    if (!is_late) {
      log_error(cnd, sprintf("`on_%s`", event$type))
    }
  }
  tryCatch(
    {
      value <- run_in(page$scope, function() {
        untrack(batch({
          value <- NULL
          for (fn in record$fns) {
            value <- if (length(formals(args(fn)))) fn(event) else fn()
          }
          value
        }))
      })
      if (promises::is.promising(value)) {
        promises::catch(promises::as.promise(value), on_failure)
      }
    },
    error = on_failure
  )
  invisible()
}
