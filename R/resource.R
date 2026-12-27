#' @include aaa-classes.R signal.R effect.R
NULL

Resource <- new_class(
  "Resource",
  parent = Reactive,
  properties = list(state = class_any)
)
Action <- new_class(
  "Action",
  parent = Reactive,
  properties = list(state = class_any)
)

state <- function(x) attr(x, "state", exact = TRUE)

#' Load data without blocking R
#'
#' Calls `fetch` now, and again when a reactive value it read changes.
#'
#' @param fetch Function without arguments. Returns a promise or a
#'   plain value.
#' @param x A resource.
#' @return `resource()` returns a function without arguments that returns the
#'   loaded value. `refetch()` returns `x`, invisibly.
#' @details
#' Read a resource like a signal. A slot, memo, or effect that reads a resource
#' without a value stops there, and chime runs it when the value arrives. A read
#' anywhere else, such as in the body of a component, is an error. Put a
#' [suspense()] around the slots to show something in the meantime. If `fetch`
#' fails, reading the resource raises the error for the nearest
#' [error_boundary()].
#'
#' The promise must come from work that does not block R, such as an
#' asynchronous HTTP request. chime runs `fetch` in the R process that serves
#' the pages, so slow R code in it stops every visitor.
#'
#' chime follows only the reactive values `fetch` reads before it returns, so
#' read them before the first `promises::then()`.
#'
#' When a source changes during a fetch, chime ignores the older result. To stop
#' the older work as well, call [on_cleanup()] in `fetch`. Readers do not run
#' when the new value is [identical()] to the old one.
#'
#' Create a resource in the body of a component. A slot that creates a resource
#' starts a new fetch on every run.
#' @export
#' @examples
#' library(promises)
#'
#' id <- signal(1)
#' user <- resource(\() {
#'   current <- id()
#'   promise_resolve(paste("user", current))
#' })
#'
#' is_pending(user)
#' while (!later::loop_empty()) later::run_now()
#' user()
resource <- function(fetch) {
  check_function(fetch)

  opened <- open_scope(function() {
    this <- new_state()
    this$loading <- signal(TRUE)
    tick <- signal(0L)
    this$refetch <- function() set(tick, peek(tick) + 1L)

    start_effect(function() {
      tick()
      out <- tryCatch(
        list(value = fetch()),
        chime_pending = function(cnd) NULL,
        error = function(cnd) list(error = cnd)
      )
      start_task(this, out)
      NULL
    })
    cleanup_add(function() ignore_task(this))
    settle()
    this
  })
  this <- opened$value
  this$scope <- opened$scope

  x <- function() {
    note_reads(this$self)
    result <- this$result()
    if (is.null(result)) {
      # This is not an error, so `try()` lets it pass.
      throw(structure(
        class = c("chime_pending", "condition"),
        list(
          message = "A resource is still loading.",
          call = NULL,
          source = this
        )
      ))
    }
    open_result(result)
  }
  attributes(x) <- resource_attributes
  attr(x, "state") <- this
  x
}

resource_attributes <- attributes(Resource(function() NULL, state = NULL))
action_attributes <- attributes(Action(function() NULL, state = NULL))

new_state <- function() {
  this <- new.env(parent = emptyenv())
  the$keys <- (the$keys %||% 0L) + 1L
  key <- paste0("r", the$keys)
  # What a slot stores to say that it read this resource.
  this$self <- set_names(list(this), key)
  # `NULL`, `list(value = )` or `list(error = )`.
  this$result <- signal(NULL)
  this$version <- 0L
  this
}

open_result <- function(result) {
  if (!is.null(result$error)) {
    stop(result$error)
  }
  result$value
}

# Older promises see another version and do nothing.
ignore_task <- function(this) {
  this$version <- this$version + 1L
}

# `out` is a result whose value may be a promise, or `NULL` to keep waiting.
start_task <- function(this, out) {
  ignore_task(this)
  if (is.null(out)) {
    return(set(this$loading, TRUE))
  }
  if (is.null(out$value) || !promises::is.promising(out$value)) {
    return(finish_task(this, out))
  }

  version <- this$version
  set(this$loading, TRUE)
  finish <- function(result) {
    if (this$version == version) {
      finish_task(this, result)
    }
    NULL
  }
  promises::then(
    promises::as.promise(out$value),
    onFulfilled = function(value) finish(list(value = value)),
    onRejected = function(cnd) finish(list(error = cnd))
  )
}

finish_task <- function(this, result) {
  if (!is.null(this$fn) && !is.null(result$error)) {
    log_error(result$error, "an action")
  }
  batch({
    set(this$result, result)
    set(this$loading, FALSE)
  })
}

method(set, Resource) <- function(x, value) {
  ignore_task(state(x))
  finish_task(state(x), list(value = value))
  invisible(x)
}

method(update, Resource) <- function(object, fn, ...) {
  check_function(fn)
  set(object, fn(peek(object)))
}

method(set, Action) <- function(x, value) abort_read_only("an action")

method(update, Action) <- function(object, fn, ...) {
  abort_read_only("an action")
}

method(peek, Resource) <- function(x) peek_result(state(x))

method(peek, Action) <- function(x) peek_result(state(x))

peek_result <- function(this) {
  result <- peek(this$result)
  if (is.null(result)) NULL else open_result(result)
}

#' @rdname resource
#' @export
refetch <- new_generic("refetch", "x", function(x) S7_dispatch())

method(refetch, Resource) <- function(x) {
  state(x)$refetch()
  invisible(x)
}

#' Run asynchronous work on demand
#'
#' `action()` prepares work that starts when you call `dispatch()`, such as
#' saving a form.
#'
#' @param fn Function. Returns a promise or a plain value.
#' @param x An action.
#' @param ... Arguments for `fn`.
#' @return `action()` returns a function without arguments that returns the
#'   last result, or `NULL` before the first one. `dispatch()` returns `x`,
#'   invisibly.
#' @details
#' Use [is_pending()] to disable a button during the work, and [get_error()] to
#' show why it failed. Reading an action after a failure returns `NULL`, and
#' chime logs the error to the R console.
#'
#' When you dispatch an action again before it ends, chime ignores the older
#' result. It does not cancel the older work.
#' @export
#' @examples
#' save <- action(\(name) paste("Saved", name))
#' save()
#'
#' dispatch(save, "report.csv")
#' save()
action <- function(fn) {
  check_function(fn)
  opened <- open_scope(function() {
    this <- new_state()
    this$loading <- signal(FALSE)
    cleanup_add(function() this$version <- this$version + 1L)
    this
  })
  this <- opened$value
  this$scope <- opened$scope
  this$fn <- fn

  x <- function() this$result()$value
  attributes(x) <- action_attributes
  attr(x, "state") <- this
  x
}

#' @rdname action
#' @export
dispatch <- new_generic("dispatch", "x", function(x, ...) S7_dispatch())

method(dispatch, Action) <- function(x, ...) {
  this <- state(x)
  out <- tryCatch(
    list(value = untrack(this$fn(...))),
    chime_pending = function(cnd) {
      list(error = catch_cnd(abort_pending(), "error"))
    },
    error = function(cnd) list(error = cnd)
  )
  start_task(this, out)
  invisible(x)
}

#' Follow the state of a resource or action
#'
#' `is_pending()` tells you whether work is running. `get_error()` returns the
#' error of the last run.
#'
#' @param x A [resource()] or an [action()].
#' @return `is_pending()` returns `TRUE` or `FALSE`. `get_error()` returns a
#'   condition, or `NULL` if the last run did not fail.
#' @details
#' Both are reactive reads, so a slot that calls them renders again when the
#' state changes.
#' @export
#' @examples
#' save <- action(\() stop("Disk full"))
#' dispatch(save)
#'
#' is_pending(save)
#' conditionMessage(get_error(save))
is_pending <- new_generic("is_pending", "x", function(x) S7_dispatch())

#' @rdname is_pending
#' @export
get_error <- new_generic("get_error", "x", function(x) S7_dispatch())

method(is_pending, Resource) <- function(x) state(x)$loading()
method(is_pending, Action) <- function(x) state(x)$loading()
method(get_error, Resource) <- function(x) state(x)$result()$error
method(get_error, Action) <- function(x) state(x)$result()$error

method(dispose, Resource) <- function(x) end_task(state(x))
method(dispose, Action) <- function(x) end_task(state(x))

end_task <- function(this) {
  scope_dispose(this$scope)
  invisible()
}
