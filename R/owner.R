#' @include effect.R
NULL

#' Own reactive objects
#'
#' `create_root()` runs a function and becomes the owner of every signal, memo
#' and effect it creates. Disposing of the root disposes of all of them.
#'
#' @param fn Function without arguments.
#' @return A root. Its `value` property is what `fn` returned.
#' @details
#' A page, a slot, and an effect are owners too, so use `create_root()` for
#' reactive code that runs outside a page, such as a test.
#' @export
#' @examples
#' count <- signal(0)
#'
#' root <- create_root(\() {
#'   effect(\() cat("count is", count(), "\n"))
#'   memo(\() count() * 2)
#' })
#'
#' set(count, 4)
#' root@value()
#'
#' dispose(root)
create_root <- function(fn) {
  check_function(fn)
  open_visit()
  scope <- scope_create()
  done <- FALSE
  on.exit(if (!done) scope_dispose(scope))
  value <- run_in(scope, function() untrack(fn()))
  done <- TRUE
  Root(value = value, scope = scope)
}

method(dispose, Root) <- function(x) {
  scope_dispose(x@scope)
  invisible()
}

#' Run code when the owner ends
#'
#' Registers a function that chime calls once, before the current effect or slot
#' runs again, or when the page or the [create_root()] call ends.
#'
#' @param fn Function without arguments.
#' @return `NULL`, invisibly.
#' @details
#' An error in `fn` becomes a message, so that the other cleanups still run.
#' @export
#' @examples
#' path <- signal("a.csv")
#'
#' watcher <- effect(\() {
#'   current <- path()
#'   cat("open", current, "\n")
#'   on_cleanup(\() cat("close", current, "\n"))
#' })
#'
#' set(path, "b.csv")
#' dispose(watcher)
on_cleanup <- function(fn) {
  check_function(fn)
  open_visit()
  cleanup_add(function() {
    tryCatch(fn(), error = function(cnd) log_error(cnd, "on_cleanup()"))
    NULL
  })
  invisible()
}

#' Context
#'
#' `provide_context()` makes a value available to the code that runs after it in
#' the same page, slot, or effect. `use_context()` finds the nearest value, and
#' then looks in those from [doorbell::add_state()].
#'
#' @param key String. The name of the value.
#' @param value Any R object, often a [signal()].
#' @param default Any R object. Returned when no component provides `key`.
#' @return `provide_context()` returns `value`, invisibly. `use_context()`
#'   returns the value or `default`.
#' @details
#' Call both functions in the body of a component. Provide a value before you
#' create the components that use it.
#'
#' A component is a plain function call, so it does not limit a value to the
#' components it creates. In `view(a(), b())`, `b()` also finds what `a()`
#' provides. Pass `\() a()` to keep the value inside a slot.
#'
#' R runs a component you pass as an argument when the function first uses that
#' argument, which can be before the function provides a value. Pass a function,
#' such as `\() toolbar()`, when the component needs a context from there.
#'
#' `provide_context()` is an error outside a page, such as in a layer or in the
#' callback of a promise, because every visitor would find the value. See
#' [chime][chime-package] for handlers that wait.
#' @export
#' @examples
#' toolbar <- function() {
#'   theme <- use_context("theme", default = signal("light"))
#'   view(htmltools::tags$nav(class = theme))
#' }
#'
#' app <- function() {
#'   provide_context("theme", signal("dark"))
#'   toolbar()
#' }
#'
#' render_html(app)
provide_context <- function(key, value) {
  check_string(key, allow_empty = FALSE)
  open_visit()
  if (is_at_root()) {
    cli::cli_abort(c(
      "{.fn provide_context} must run while a page renders.",
      i = "In a promise, call it inside {.code view(\\() ...)}."
    ))
  }
  # A list keeps a `NULL` value apart from a missing key.
  context_provide(key, list(value))
  invisible(value)
}

#' @rdname provide_context
#' @export
use_context <- function(key, default = NULL) {
  check_string(key, allow_empty = FALSE)
  open_visit()
  found <- context_use(key)
  if (!is.null(found)) {
    return(found[[1L]])
  }
  state <- context_use("chime_router_state")[[1L]]
  if (key %in% names(state)) state[[key]] else default
}

log_error <- function(cnd, where) {
  cli::cli_inform(c(
    x = "Error in {where}.",
    " " = "{conditionMessage(cnd)}"
  ))
}
