#' @include view.R
NULL

#' Show content on a condition
#'
#' Shows `children` while `when` is `TRUE` and `fallback` otherwise.
#'
#' @param when A reactive value, or a function that returns `TRUE` or `FALSE`.
#' @param children,fallback A view, a tag, a string, or a function that returns
#'   one of them.
#' @return A view.
#' @details
#' chime renders again only when the condition changes, so
#' `show(\() count() > 5, ...)` ignores a change from 6 to 7.
#'
#' chime builds a view you pass directly once, and its signals keep their values
#' while it is hidden. It calls a function each time the content appears. Use a
#' function when the content is only valid while the condition holds.
#' @export
#' @examples
#' user <- signal(NULL)
#'
#' greeting <- show(
#'   \() !is.null(user()),
#'   \() htmltools::tags$p("Hello, ", user()$name),
#'   fallback = "Please log in."
#' )
#' greeting
#'
#' set(user, list(name = "Ada"))
#' greeting
show <- function(when, children, fallback = NULL) {
  check_function(when)
  force(children)
  force(fallback)

  new_block(function(ctx) {
    condition <- memo(function() isTRUE(as.logical(when())))
    render_slot(
      function() {
        content <- if (condition()) children else fallback
        # A function builds its content on each call.
        if (is.function(content) && !is_reactive(content)) {
          content()
        } else {
          content
        }
      },
      ctx
    )
  })
}

# Loading ---------------------------------------------------------------------

#' Wait for resources
#'
#' Both functions show `fallback` while chime loads a [resource()] that
#' `children` reads. When chime loads it again, `suspense()` returns to the
#' fallback and `transition()` keeps the old content.
#'
#' @param children A view, a tag, or a function that returns one.
#' @param fallback A view, a tag, a string, or a function that returns one.
#' @param pending A [signal()] or `NULL`. chime sets it to `TRUE` while it
#'   loads a resource, for example to dim the old content.
#' @return A view.
#' @details
#' Read the resources inside a slot, such as `\() users()`. chime renders
#' `children` at once, starts every resource at the same time, and keeps the
#' content out of sight until it is complete.
#'
#' Both functions follow the resources that slots and attributes in `children`
#' read, and leave out those inside a nested `suspense()`.
#' @export
#' @examples
#' library(promises)
#'
#' city <- signal("Oslo")
#' weather <- resource(\() promise_resolve(paste("Rain in", city())))
#'
#' suspense(
#'   \() htmltools::tags$p(weather()),
#'   fallback = "Loading..."
#' )
suspense <- function(children, fallback = NULL) {
  force(children)
  force(fallback)
  new_block(function(ctx) render_boundary(ctx, children, fallback))
}

#' @rdname suspense
#' @export
transition <- function(children, fallback = NULL, pending = NULL) {
  force(children)
  force(fallback)
  check_signal(pending, allow_null = TRUE)
  new_block(function(ctx) {
    render_boundary(ctx, children, fallback, keep = TRUE, pending = pending)
  })
}

check_signal <- function(
  x,
  allow_null = FALSE,
  arg = caller_arg(x),
  call = caller_env()
) {
  if (inherits(x, "chime::Signal") || (allow_null && is.null(x))) {
    return(invisible())
  }
  stop_input_type(
    x,
    "a signal",
    allow_null = allow_null,
    arg = arg,
    call = call
  )
}

tally <- function(counts, keys, by) {
  new <- setdiff(keys, names(counts))
  counts[new] <- 0L
  counts[keys] <- counts[keys] + by
  counts
}

# The browser keeps the part it does not show in a <template>, where patches
# still find it.
render_boundary <- function(
  ctx,
  children,
  fallback,
  keep = FALSE,
  pending = NULL
) {
  id <- next_id(ctx)
  page <- ctx$page

  # The resources that the content reads, and how many slots read each one.
  sources <- list()
  counts <- integer()
  version <- signal(0L)
  change_reads <- function(add, remove) {
    counts <<- tally(counts, names(add), 1L)
    counts <<- tally(counts, names(remove), -1L)
    known <- c(sources, add[setdiff(names(add), names(sources))])
    counts <<- counts[counts > 0L]
    if (!setequal(names(counts), names(sources))) {
      sources <<- known[names(counts)]
      set(version, peek(version) + 1L)
    }
  }

  content <- run_in(scope_create(), function() {
    provide_context("chime_boundary", change_reads)
    render(children, new_context(page, paste0(id, ".c"), ctx))
  })
  waiting <- render(fallback, new_context(page, paste0(id, ".f"), ctx))

  settled <- FALSE
  visible <- NULL
  start_effect(function() {
    version()
    loading <- any(vapply(sources, function(source) source$loading(), NA))
    now <- if (loading && !(keep && settled)) "fallback" else "content"
    if (!loading) {
      settled <<- TRUE
    }
    if (!is.null(visible) && now != visible) {
      forget_html(ctx)
      if (page$live) {
        # A boundary can change more than once in a flush. Only the last state
        # counts.
        page$swaps[[id]] <- now
        the$outgoing[[page$id]] <- page
      }
    }
    visible <<- now
    if (!is.null(pending)) {
      set(pending, loading)
    }
    NULL
  })

  if (!page$live) {
    return(if (visible == "content") content else waiting)
  }
  page$shown[[id]] <- visible
  parts <- if (visible == "content") {
    c(content, waiting)
  } else {
    c(waiting, content)
  }
  paste0(
    markers(ctx, id, parts[[1L]]),
    "<template data-ch-hidden=\"",
    id,
    "\" data-ch-shown=\"",
    visible,
    "\">",
    parts[[2L]],
    "</template>"
  )
}

# Errors ----------------------------------------------------------------------

#' Catch errors in a view
#'
#' Shows `fallback` when a slot, an effect, or a resource in `children` fails.
#'
#' @param children A view, a tag, or a function that returns one.
#' @param fallback A view, a tag, a string, or a function that takes the error
#'   condition and a `retry` function, and returns one of them.
#' @return A view.
#' @details
#' `retry()` renders `children` again. Pass `children` as a function to create
#' its signals and resources again as well.
#'
#' Without a boundary, chime logs the error to the R console and shows
#' "Something went wrong." in the slot. The browser never receives the message
#' of the error unless your fallback shows it.
#' @export
#' @examples
#' error_boundary(
#'   \() stop("No connection"),
#'   fallback = \(error, retry) {
#'     htmltools::tags$p(
#'       conditionMessage(error),
#'       htmltools::tags$button(on_click = retry, "Try again")
#'     )
#'   }
#' )
error_boundary <- function(children, fallback = NULL) {
  force(children)
  force(fallback)

  new_block(function(ctx) {
    error <- signal(NULL)
    attempt <- signal(0L)
    retry <- function() {
      batch({
        set(error, NULL)
        set(attempt, peek(attempt) + 1L)
      })
    }
    render_slot(
      function() {
        attempt()
        caught <- error()
        new_block(function(ctx) {
          if (is.null(caught)) {
            rendering <- TRUE
            scope <- scope_create()
            handler <- function(cnd) {
              if (rendering) {
                caught <<- caught %||% cnd
              } else {
                set(error, cnd)
              }
              NULL
            }
            content <- new_context(ctx$page, paste0(ctx$prefix, "c"), ctx)
            html <- tryCatch(
              run_in(scope, function() {
                provide_context("chime_error", handler)
                render(children, content)
              }),
              error = handler
            )
            rendering <- FALSE
            if (is.null(caught)) {
              return(html)
            }
            scope_dispose(scope)
          }
          shown <- if (is.function(fallback) && !is_reactive(fallback)) {
            args <- list(caught, retry)
            wanted <- min(2L, length(formals(fallback)))
            inject(fallback(!!!args[seq_len(wanted)]))
          } else {
            fallback
          }
          render(shown, new_context(ctx$page, paste0(ctx$prefix, "f"), ctx))
        })
      },
      ctx
    )
  })
}
