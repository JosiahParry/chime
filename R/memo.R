#' Memos
#'
#' Creates a value computed from other reactive values. chime computes it on the
#' first read, and again on the first read after one of its sources changed.
#'
#' @param fn Function without arguments. Returns the value.
#' @param equal Function or `NULL`. Takes the old and the new value, and returns
#'   `TRUE` when readers should ignore the change. `NULL` compares with
#'   [identical()].
#' @return A function without arguments that returns the value.
#' @details
#' When a memo computes a value equal to the last one, its readers do not run.
#'
#' If `fn` fails, the memo stores the error and raises it in every reader until
#' a source changes.
#' @export
#' @examples
#' n <- signal(1)
#' parity <- memo(\() if (n() %% 2 == 0) "even" else "odd")
#' log <- effect(\() cat(parity(), "\n"))
#'
#' # `parity` stays "odd", so the effect does not run.
#' set(n, 3)
#' set(n, 4)
#'
#' dispose(log)
memo <- function(fn, equal = NULL) {
  check_function(fn)
  check_function(equal, allow_null = TRUE)
  open_visit()
  compute <- capture(fn)
  # A cached read runs no code, so the memo stores the resources behind it.
  reads <- list()
  new_node <- memo_create(
    function() {
      out <- collect_reads(compute)
      reads <<- out$reads
      out$value
    },
    equal_values(equal)
  )

  x <- function() {
    value <- memo_read(new_node)
    if (length(reads)) {
      note_reads(reads)
    }
    raise(value)
  }
  attrs <- memo_attributes
  attrs$node <- new_node
  attributes(x) <- attrs
  x
}

# `equal` only sees values, never a stored failure.
equal_values <- function(equal) {
  if (is.null(equal)) {
    return(NULL)
  }
  function(old, new) {
    if (is_failure(old) || is_failure(new)) {
      return(identical(old, new))
    }
    tryCatch(isTRUE(equal(old, new)), error = function(cnd) FALSE)
  }
}
