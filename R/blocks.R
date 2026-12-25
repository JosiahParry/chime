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
    render_slot(function() build(if (condition()) children else fallback), ctx)
  })
}

#' Show a list of rows
#'
#' Renders one row per item, and keeps the rows whose items did not change.
#'
#' @param items A reactive value or a function that returns a list, a vector, or
#'   a data frame. Each row of a data frame is a list. You can also pass a list,
#'   a vector, or a data frame that never changes.
#' @param row Function. Takes one item and returns its view.
#' @param key Function or `NULL`. Takes one item and returns a string or number
#'   that identifies it. `NULL` identifies an item by its position.
#' @return A view.
#' @details
#' When `items` changes, chime compares the old and the new item for each key:
#'
#' * It leaves a row alone when the items are [identical()], even if the row
#'   moved.
#' * It calls `row` again when the item changed.
#' * It adds and removes the other rows.
#'
#' Pass a `key` when rows can move or disappear. A key that is empty, `NA`, or
#' the same as another one is an error.
#'
#' In a table, wrap `each()` in `tags$tbody()`. Browsers add that element
#' around rows, and chime could not find its place in the page.
#' @export
#' @examples
#' todos <- signal(list(
#'   list(id = 1, text = "Write"),
#'   list(id = 2, text = "Test")
#' ))
#'
#' htmltools::tags$ul(
#'   each(todos, \(todo) htmltools::tags$li(todo$text), key = \(todo) todo$id)
#' )
each <- function(items, row, key = NULL) {
  items <- as_source(items)
  check_function(row)
  check_function(key, allow_null = TRUE)

  new_block(function(ctx) {
    id <- next_id(ctx)
    page <- ctx$page
    holder <- scope_create()
    list_ctx <- new_context(page, paste0(id, "."), ctx)
    rows <- list()
    first <- TRUE
    failed <- FALSE
    html <- ""

    update_rows <- function() {
      values <- as_items(items())
      names(values) <- item_keys(values, key)
      old <- rows

      with_handlers(page, {
        new <- untrack(lapply(names(values), function(name) {
          if (is.null(old[[name]])) {
            return(new_row(values[[name]], row, holder, list_ctx))
          }
          set(old[[name]]$item, values[[name]])
          old[[name]]
        }))
        names(new) <- names(values)
        rows <<- new
        FALSE
      })

      for (gone in old[setdiff(names(old), names(new))]) {
        scope_dispose(gone$scope)
        forget_shown(page, gone$id)
      }
      if (first || failed) {
        html <<- paste(vapply(new, `[[`, "", "html"), collapse = "")
      }
      if (failed) {
        failed <<- FALSE
        push_patch(ctx, list("h", id, html))
      } else if (first) {
        # The page already contains the rows.
      } else if (!identical(names(old), names(new))) {
        push_patch(
          ctx,
          list_patch(id, new, added = setdiff(names(new), names(old)))
        )
      }
    }

    show_error <- function() {
      for (row in rows) {
        scope_dispose(row$scope)
      }
      rows <<- list()
      html <<- error_html(page)
      if (!first && !failed) {
        push_patch(ctx, list("h", id, html))
      }
      failed <<- TRUE
    }

    follow(ctx, update_rows, on_fail = show_error)
    first <- FALSE
    markers(ctx, id, html)
  })
}

# A row is a slot with a signal for its item, so a changed item only renders
# that row.
new_row <- function(value, row, holder, ctx) {
  scope <- scope_open(holder)
  id <- next_id(ctx)
  out <- run_in(scope, function() {
    item <- signal(value)
    list(item = item, html = render_slot(function() row(item()), ctx, id))
  })
  c(out, id = id, scope = scope)
}

list_patch <- function(id, rows, added) {
  ids <- vapply(rows, `[[`, "", "id", USE.NAMES = FALSE)
  html <- lapply(unname(rows[added]), function(row) list(row$id, row$html))
  list("l", id, I(ids), html)
}

as_source <- function(items, call = caller_env()) {
  if (is.function(items)) {
    return(items)
  }
  if (!is.null(items) && !is.list(items) && !is.atomic(items)) {
    stop_input_type(
      items,
      "a function, a list, a vector, or a data frame",
      arg = "items",
      call = call
    )
  }
  function() items
}

as_items <- function(x) {
  if (is.data.frame(x)) {
    return(.mapply(function(...) list(...), x, NULL))
  }
  as.list(x)
}

item_keys <- function(items, key) {
  if (is.null(key)) {
    return(as.character(seq_along(items)))
  }
  keys <- vapply(items, function(item) as_key(key(item)), "")
  if (anyDuplicated(keys)) {
    cli::cli_abort(c(
      "Every item needs its own key.",
      x = "The key {.val {keys[duplicated(keys)][[1L]]}} appears more than once."
    ))
  }
  unname(keys)
}

as_key <- function(x) {
  text <- paste(as_text(x), collapse = " ")
  if (anyNA(x) || !nzchar(text)) {
    cli::cli_abort(c(
      "Every item needs its own key.",
      x = "{.arg key} returned {.obj_type_friendly {x}}."
    ))
  }
  text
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

# Counts the slots that read each resource.
new_boundary <- function() {
  sources <- list()
  counts <- integer()
  version <- signal(0L)

  change <- function(add, remove) {
    keys <- union(names(sources), names(add))
    counts <<- tally(counts, names(add), 1L)
    counts <<- tally(counts, names(remove), -1L)
    known <- c(sources, add[setdiff(names(add), names(sources))])
    counts <<- counts[counts > 0L]
    if (!setequal(names(counts), names(sources))) {
      sources <<- known[names(counts)]
      set(version, peek(version) + 1L)
    }
  }

  is_loading <- function() {
    version()
    any(vapply(sources, function(source) source$loading(), NA))
  }

  list(change = change, is_loading = is_loading)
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
  boundary <- new_boundary()

  content <- run_in(scope_create(), function() {
    provide_context("chime_boundary", boundary)
    render(children, new_context(page, paste0(id, ".c"), ctx))
  })
  waiting <- render(fallback, new_context(page, paste0(id, ".f"), ctx))

  settled <- FALSE
  visible <- NULL
  start_effect(function() {
    loading <- boundary$is_loading()
    now <- if (loading && !(keep && settled)) "fallback" else "content"
    if (!loading) {
      settled <<- TRUE
    }
    if (!is.null(visible) && now != visible) {
      swap_boundary(ctx, id, now)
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
        new_block(function(inner) {
          render_attempt(inner, children, fallback, caught, error, retry)
        })
      },
      ctx
    )
  })
}

render_attempt <- function(ctx, children, fallback, caught, error, retry) {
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
    inject(fallback(!!!args[seq_len(min(2L, length(formals(fallback))))]))
  } else {
    fallback
  }
  render(shown, new_context(ctx$page, paste0(ctx$prefix, "f"), ctx))
}
