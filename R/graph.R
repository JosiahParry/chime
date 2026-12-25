# The graph runs R functions inside `R_tryEval()`, which hides outer condition
# handlers. A failure therefore travels through the graph as a value.

capture <- function(fn) {
  force(fn)
  function() {
    tryCatch(fn(), chime_pending = as_failure, error = as_failure)
  }
}

as_failure <- function(cnd) {
  structure(list(cnd = cnd), class = "chime_failure")
}

is_failure <- function(x) {
  inherits(x, "chime_failure")
}

raise <- function(x) {
  if (is_failure(x)) {
    throw(x$cnd)
  }
  x
}

# A read that must wait. This is not an error, so `try()` lets it pass.
stop_pending <- function(source) {
  throw(structure(
    class = c("chime_pending", "condition"),
    list(message = "A resource is still loading.", call = NULL, source = source)
  ))
}

# Where nothing can wait, a pending read becomes an error. R would exit
# otherwise, because no `tryCatch(error = )` sees the condition.
throw <- function(cnd) {
  if (inherits(cnd, "chime_pending")) {
    signalCondition(cnd)
    abort_pending()
  }
  stop(cnd)
}

abort_pending <- function() {
  cli::cli_abort(
    c(
      "chime is still loading this resource.",
      i = "Read it in a slot, such as {.code \\() users()}, a memo, or an effect."
    ),
    call = NULL
  )
}

# Collect the resources that `fn` reads. `the$reads` is `NULL` outside this
# function, so that other reads do not keep a closed page alive.
collect_reads <- function(fn) {
  outer <- the$reads
  on.exit(the$reads <- outer)
  the$reads <- list()
  value <- fn()
  list(value = value, reads = the$reads)
}

note_reads <- function(sources) {
  if (!is.null(the$reads)) {
    the$reads[names(sources)] <- sources
  }
}

# Run the waiting effects, then send each page its patches.
settle <- function() {
  on.exit(send_pages())
  raise(flush_effects())
  invisible()
}

# Run `fn` in a scope of its own. Whoever has the scope can end what `fn`
# created before the owner ends, and nothing of it stays behind in the owner.
open_scope <- function(fn) {
  open_visit()
  scope <- scope_create()
  done <- FALSE
  on.exit(if (!done) scope_dispose(scope))
  value <- run_in(scope, fn)
  done <- TRUE
  list(value = value, scope = scope)
}

run_in <- function(scope, fn) {
  raise(scope_run(scope, capture(fn)))
}
