#' Effects
#'
#' Runs a function now, and again each time a value it read changes.
#'
#' @param fn Function without arguments.
#' @return An effect, invisibly. Pass it to [dispose()] to stop it.
#' @details
#' Use an effect to write a file, log a value, or call another service. To
#' compute a value, use [memo()].
#'
#' An effect stops when the component, slot, or [create_root()] call that
#' created it ends. Reading a [resource()] without a value ends the run early,
#' and chime runs the effect again when the value arrives.
#'
#' Inside a page, an error goes to the nearest [error_boundary()]. Outside one,
#' the function that started the run raises it. If the first run fails,
#' `effect()` raises the error and disposes of the effect.
#' @export
#' @examples
#' count <- signal(0)
#' log <- effect(\() cat("count is", count(), "\n"))
#'
#' set(count, 1)
#' dispose(log)
#' set(count, 2)
effect <- function(fn) {
  check_function(fn)
  on_error <- use_context("chime_error")
  fail <- function(cnd) {
    if (is.null(on_error)) {
      return(as_failure(cnd))
    }
    on_error(cnd)
    NULL
  }

  opened <- open_scope(function() {
    start_effect(
      function() {
        tryCatch(
          {
            fn()
            NULL
          },
          chime_pending = function(cnd) NULL,
          error = fail
        )
      },
      fail
    )
    settle()
  })
  invisible(Effect(scope = opened$scope))
}

# `run` catches its own errors, and returns `NULL` or a failure. `fail` turns an
# error into one of the two. The caller of a failed effect gets no handle, so
# chime disposes of it.
start_effect <- function(run, fail = as_failure) {
  new_node <- effect_create(run, function() {
    fail(simpleError("An effect keeps changing a value it reads."))
  })
  done <- FALSE
  on.exit(if (!done) effect_dispose(new_node))
  raise(effect_run(new_node))
  done <- TRUE
  new_node
}

#' Dispose of a reactive object
#'
#' Stops an effect, or removes a signal, a memo, a resource, an action, or
#' everything a [create_root()] call created.
#'
#' @param x The object to dispose of.
#' @return `NULL`, invisibly.
#' @details
#' chime disposes of everything in a page when the page closes, so components
#' rarely need this. Reading a signal or a memo after its disposal is an error.
#' @export
#' @examples
#' count <- signal(0)
#' log <- effect(\() cat(count(), "\n"))
#'
#' dispose(log)
#' set(count, 1)
dispose <- new_generic("dispose", "x", function(x) S7_dispatch())

method(dispose, Effect) <- function(x) {
  scope_dispose(x@scope)
  invisible()
}

method(dispose, Signal) <- function(x) {
  signal_dispose(node(x))
  invisible()
}

method(dispose, Memo) <- function(x) {
  memo_dispose(node(x))
  invisible()
}
