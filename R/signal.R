#' Signals
#'
#' `signal()` creates a value that views, memos, and effects can follow.
#' Call the signal to read it, and use `set()` or `update()` to change it.
#'
#' @param value Any R object. The first value.
#' @param equal Function or `NULL`. Takes the old and the new value, and returns
#'   `TRUE` when chime should ignore the change. `NULL` compares with
#'   [identical()].
#' @return `signal()` returns a function without arguments that returns the
#'   current value.
#' @details
#' A memo, an effect, or a slot follows every signal it reads while it runs.
#' Setting a signal to an equal value does nothing.
#'
#' An environment or R6 object that you change in place stays identical to
#' itself, so chime ignores the change. Create the signal with
#' `equal = \(old, new) FALSE` to notify its readers on every write.
#'
#' A signal belongs to the component or slot that created it, and chime disposes of both together.
#' A signal created at the top level of a script belongs to the R process, so
#' every page can read and change it.
#' @export
#' @examples
#' count <- signal(0)
#' count()
#'
#' set(count, 5)
#' update(count, \(n) n + 1)
#' count()
signal <- function(value = NULL, equal = NULL) {
  check_function(equal, allow_null = TRUE)
  open_visit()
  new_node <- signal_create(value)

  x <- function() signal_read(new_node)
  attrs <- signal_attributes
  attrs$node <- new_node
  attrs["equal"] <- list(equal)
  attributes(x) <- attrs
  x
}

#' Change a signal
#'
#' `set(x, value)` replaces the value of a signal. `update(x, fn)` calls `fn`
#' with the current value and stores what it returns.
#'
#' @param x A [signal()], or a [resource()] to replace its value until
#'   the next fetch.
#' @param value Any R object. The new value.
#' @return `x`, invisibly.
#' @aliases update
#' @details
#' `update()` is a method for the generic in the stats package.
#'
#' Effects and slots that read the signal run before `set()` returns. In an
#' event handler, they wait until the handler ends.
#' @export
#' @examples
#' todos <- signal(c("wash", "dry"))
#'
#' set(todos, "wash")
#' update(todos, \(x) c(x, "fold"))
#' todos()
set <- new_generic("set", "x", function(x, value) S7_dispatch())

method(set, Signal) <- function(x, value) {
  equal <- attr(x, "equal", exact = TRUE) %||% identical
  if (!isTRUE(equal(signal_peek(node(x)), value))) {
    signal_write(node(x), value)
    settle()
  }
  invisible(x)
}

method(set, Memo) <- function(x, value) abort_read_only("a memo")

method(update, Memo) <- function(object, fn, ...) abort_read_only("a memo")

abort_read_only <- function(type, call = caller_env()) {
  hint <- if (type == "a memo") {
    "Change a signal that it reads instead."
  } else {
    "Call {.fn dispatch} to run it instead."
  }
  cli::cli_abort(
    c("You can read {type}, but not set it.", i = hint),
    call = call
  )
}

method(update, Signal) <- function(object, fn, ...) {
  check_function(fn)
  set(object, fn(peek(object)))
}

#' Read without following
#'
#' `peek()` returns the current value of a signal, memo, resource, or action.
#'
#' @param x A [signal()], [memo()], [resource()] or [action()].
#' @return The value of `x`.
#' @details
#' `peek()` returns `NULL` for a resource that is still loading.
#' @export
#' @examples
#' count <- signal(1)
#' step <- signal(10)
#'
#' # Runs again when `count` changes, not when `step` does.
#' total <- memo(\() count() * peek(step))
#' total()
peek <- new_generic("peek", "x", function(x) S7_dispatch())

method(peek, Signal) <- function(x) signal_peek(node(x))

method(peek, Memo) <- function(x) raise(memo_peek(node(x)))

# Reads in `expr` follow nothing.
untrack <- function(expr) {
  raise(untrack_run(capture(function() expr)))
}

# Effects and slots wait until `expr` ends, then run once. If it fails, chime keeps
# the changes it made and raises the error.
batch <- function(expr) {
  # Also after an interrupt. A tryCatch() is slower.
  stopped <- TRUE
  on.exit(if (stopped) settle())
  value <- batch_run(capture(function() expr))
  stopped <- FALSE
  settle()
  raise(value)
}
