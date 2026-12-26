# Turns views into HTML and starts the effects that keep it current.
#
# Every slot, dynamic element and list gets an id made of its parent's id and a
# counter, such as "3.1". Rendering the same structure twice gives the same
# HTML, so chime can compare the two strings and skip the patch.

# A context numbers the children of one slot. `slot` is that slot's record.
new_context <- function(page, prefix = "", parent = NULL, slot = NULL) {
  ctx <- new.env(parent = emptyenv())
  ctx$page <- page
  ctx$prefix <- prefix
  ctx$parent <- parent
  ctx$slot <- slot
  # The tag around the content, and the one around the slot itself.
  ctx$tag <- NULL
  ctx$within <- if (!is.null(parent)) parent$tag %||% parent$within
  ctx$count <- 0L
  ctx$handlers <- list()
  ctx
}

next_id <- function(ctx) {
  ctx$count <- ctx$count + 1L
  paste0(ctx$prefix, ctx$count)
}

# A patch below a slot changes the browser's copy of it, so the HTML the slot
# rendered no longer describes the browser.
push_patch <- function(ctx, op) {
  push_op(ctx$page, op)
  forget_html(ctx)
}

forget_html <- function(ctx) {
  while (!is.null(ctx)) {
    if (!is.null(ctx$slot)) {
      ctx$slot$html <- NULL
    }
    ctx <- ctx$parent
  }
}

render <- function(x, ctx) {
  if (is.null(x)) {
    return("")
  }
  if (inherits(x, "html")) {
    return(paste(as.character(x), collapse = " "))
  }
  if (inherits(x, "shiny.tag")) {
    return(render_tag(x, ctx))
  }
  if (inherits(x, "chime::Block")) {
    return(attr(x, "render", exact = TRUE)(ctx))
  }
  if (inherits(x, "chime::View")) {
    return(render_all(attr(x, "content", exact = TRUE), ctx))
  }
  if (inherits(x, "shiny.tag.function")) {
    return(render(htmltools::as.tags(x), ctx))
  }
  if (is.function(x)) {
    return(render_slot(x, ctx))
  }
  if (inherits(x, "html_dependency")) {
    add_dependencies(ctx$page, list(x))
    return("")
  }
  add_dependencies(ctx$page, attr(x, "html_dependencies", exact = TRUE))
  if (is.atomic(x)) {
    return(escape(paste(as_text(x), collapse = " ")))
  }
  if (is_bare_list(x) || inherits(x, "shiny.tag.list")) {
    return(render_all(x, ctx))
  }
  # htmltools would turn a promise into a list that contains the promise.
  if (promises::is.promising(x)) {
    cli::cli_abort(c(
      "A view cannot show a promise.",
      i = "Load it with {.fn resource}, and read that in a slot."
    ))
  }
  render(htmltools::as.tags(x), ctx)
}

render_all <- function(x, ctx) {
  paste(vapply(x, render, "", ctx = ctx, USE.NAMES = FALSE), collapse = "")
}

# as.character() writes 100000 as "1e+05".
as_text <- function(x) {
  text <- as.character(x)
  if (is.double(x) && !is.object(x)) {
    short <- grepl("e", text, fixed = TRUE) & abs(x) >= 1e-15 & abs(x) < 1e15
    text[short] <- vapply(
      x[short],
      format,
      "",
      scientific = FALSE,
      digits = 15,
      USE.NAMES = FALSE
    )
  }
  text
}

void_elements <- c(
  "area",
  "base",
  "br",
  "col",
  "embed",
  "hr",
  "img",
  "input",
  "link",
  "meta",
  "param",
  "source",
  "track",
  "wbr"
)

# A comment inside these elements is text, so they cannot contain a slot.
text_elements <- c("script", "style", "textarea", "title")

render_tag <- function(x, ctx) {
  while (length(x$.renderHooks)) {
    hook <- x$.renderHooks[[1L]]
    x$.renderHooks <- x$.renderHooks[-1L]
    x <- hook(x)
    if (!inherits(x, "shiny.tag")) {
      return(render(x, ctx))
    }
  }
  add_dependencies(ctx$page, attr(x, "html_dependencies", exact = TRUE))

  if (x$name == "head") {
    add_head(ctx$page, render_all(x$children, ctx))
    return("")
  }

  check_name(x$name)
  check_table(x$name, ctx)
  element <- render_attributes(x, ctx)
  open <- paste0("<", x$name, element$html)

  if (x$name %in% void_elements) {
    return(paste0(open, ">"))
  }
  inner <- if (!is.null(element$text)) {
    element$text
  } else if (x$name %in% text_elements) {
    render_raw(x$name, x$children, ctx)
  } else {
    outer_tag <- ctx$tag
    selected <- ctx$page$selected
    ctx$tag <- x$name
    ctx$page$selected <- element$selected %||% selected
    content <- render_all(x$children, ctx)
    ctx$tag <- outer_tag
    ctx$page$selected <- selected
    content
  }
  if (x$name == "option" && is_selected(x, inner, ctx$page)) {
    open <- paste0(open, " selected")
  }
  paste0(open, ">", inner, "</", x$name, ">")
}

# The browser needs a new tag in an open page as a patch.
add_head <- function(page, html) {
  if (!page$live || !nzchar(html)) {
    return(invisible())
  }
  # The browser's copy of a tag with an id may differ from this HTML by now.
  if (page$started && grepl(" data-ch=\"", html, fixed = TRUE)) {
    return(push_op(page, list("d", html)))
  }
  if (!html %in% page$head) {
    page$head <- c(page$head, html)
    if (page$started) {
      push_op(page, list("d", html))
    }
  }
}

# HTML parsers put a row of a <table> into a new <tbody>, which separates the
# comments of the slot around the row. A row before the slot avoids that.
check_table <- function(name, ctx) {
  if (name == "tr" && identical(ctx$tag, "table")) {
    ctx$tag <- "tbody"
  } else if (name %in% c("caption", "colgroup", "thead", "tbody", "tfoot")) {
    if (identical(ctx$tag, "tbody")) ctx$tag <- "table"
  } else if (
    name == "tr" &&
      ctx$page$live &&
      is.null(ctx$tag) &&
      identical(ctx$within, "table")
  ) {
    cli::cli_abort(c(
      "A slot cannot put a {.code <tr>} directly in a {.code <table>}.",
      i = "Wrap the slot in {.code tags$tbody()}."
    ))
  }
}

render_raw <- function(name, children, ctx) {
  if (has_slot(children)) {
    cli::cli_abort(c(
      "A {.code <{name}>} element cannot contain a slot.",
      i = if (name == "textarea") "Use {.arg bind_value}."
    ))
  }
  render_all(children, ctx)
}

has_slot <- function(x) {
  if (is.list(x)) some(x, has_slot) else is.function(x)
}

# As an attribute slot, `onclick = \() save()` would save while it renders.
# `onclick = \() ...` would call the function during rendering.
check_event_names <- function(names) {
  wrong <- names[grepl("^on[a-z]", names, ignore.case = TRUE)]
  if (length(wrong)) {
    fixed <- sub("^on", "on_", tolower(wrong[[1L]]))
    cli::cli_abort(
      c(
        "{.arg {wrong[[1L]]}} cannot be a function.",
        i = "Name an event handler {.arg {fixed}}."
      ),
      call = NULL
    )
  }
}

# These need no pattern match, which takes a fifth of the time of a long list.
common_names <- c(
  "a",
  "button",
  "class",
  "data-ch",
  "data-ch-on",
  "div",
  "href",
  "id",
  "input",
  "label",
  "li",
  "option",
  "p",
  "span",
  "strong",
  "style",
  "td",
  "th",
  "tr",
  "type",
  "ul",
  "value"
)

check_name <- function(name) {
  if (name %in% common_names) {
    return(invisible())
  }
  if (!grepl("^[^][:space:]\"'<>/=[:cntrl:]]+$", name)) {
    cli::cli_abort("{.val {name}} is not a valid tag or attribute name.")
  }
}

escape <- function(x) {
  if (!grepl("[&<>\"']", x)) {
    return(enc2utf8(x))
  }
  x <- gsub("&", "&amp;", enc2utf8(x), fixed = TRUE)
  x <- gsub("<", "&lt;", x, fixed = TRUE)
  x <- gsub(">", "&gt;", x, fixed = TRUE)
  x <- gsub("\"", "&quot;", x, fixed = TRUE)
  gsub("'", "&#39;", x, fixed = TRUE)
}

# Attributes ------------------------------------------------------------------

render_attributes <- function(tag, ctx) {
  attribs <- tag$attribs
  if (length(attribs) == 0L) {
    return(list(html = ""))
  }
  names <- names(attribs)
  if (anyDuplicated(names)) {
    attribs <- combine_attributes(attribs)
    names <- names(attribs)
  }

  is_event <- startsWith(names, "on_")
  is_bound <- startsWith(names, "bind_")
  is_dynamic <- vapply(attribs, is.function, NA)
  is_handler <- vapply(attribs, inherits, NA, "chime::Handler")
  check_event_names(names[(is_dynamic | is_handler) & !is_event])
  id <- if (any(is_event | is_bound | is_dynamic)) next_id(ctx)

  plain <- attribs[!is_event & !is_bound]
  html <- vapply(
    names(plain),
    function(name) {
      value <- plain[[name]]
      if (is.function(value)) {
        value <- follow_attribute(id, name, value, ctx)
      }
      write_attribute(name, format_attribute(name, value))
    },
    ""
  )

  out <- list(html = paste(html, collapse = ""))
  events <- .mapply(
    as_handler,
    list(attribs[is_event], names(attribs)[is_event]),
    list(call = NULL)
  )
  names(events) <- sub("^on_", "", names(attribs)[is_event])

  bound <- NULL
  if (any(is_bound)) {
    bound <- bind_input(id, tag, attribs[is_bound], ctx)
    # First, so that the other handlers read the new value.
    events <- c(bound$events, events)
    out$html <- paste0(out$html, bound$html)
    out$text <- bound$text
    out$selected <- bound$selected
  }
  if (!is.null(id) && ctx$page$live) {
    out$html <- paste0(
      out$html,
      write_attribute("data-ch", id),
      write_events(id, events, ctx, bound = names(bound$events))
    )
  }
  out
}

# htmltools allows a name twice, and joins the values with a space. Handlers
# and bindings stay apart, so that each one runs.
combine_attributes <- function(attribs) {
  is_code <- grepl("^(on|bind)_", names(attribs))
  plain <- attribs[!is_code]
  groups <- split(unname(plain), factor(names(plain), unique(names(plain))))
  joined <- .mapply(join_values, list(groups, names(groups)), NULL)
  c(stats::setNames(joined, names(groups)), attribs[is_code])
}

join_values <- function(values, name) {
  if (length(values) == 1L) {
    return(values[[1L]])
  }
  join <- function() {
    parts <- unlist(lapply(values, function(x) if (is.function(x)) x() else x))
    if (name != "style") {
      return(paste(parts, collapse = " "))
    }
    parts <- sub("[;[:space:]]+$", "", parts)
    paste(parts[nzchar(parts)], collapse = "; ")
  }
  if (any(vapply(values, is.function, NA))) join else join()
}

write_attribute <- function(name, value) {
  if (is.null(value)) {
    return("")
  }
  check_name(name)
  if (isTRUE(value)) {
    return(paste0(" ", name))
  }
  paste0(" ", name, "=\"", escape(value), "\"")
}

# Attributes where "false" means something other than a missing attribute.
is_enumerated <- function(name) {
  grepl("^(aria-|data-)", name) ||
    name %in% c("contenteditable", "draggable", "spellcheck")
}

url_attributes <- c("action", "formaction", "href", "src", "xlink:href")

# Returns a string, `TRUE` for an attribute without a value, or `NULL`.
format_attribute <- function(name, value) {
  if (length(value) == 0L) {
    return(NULL)
  }
  if (is.logical(value) && length(value) == 1L) {
    if (is.na(value)) {
      return(TRUE)
    }
    if (is_enumerated(name)) {
      return(if (value) "true" else "false")
    }
    return(if (value) TRUE)
  }
  text <- enc2utf8(paste(as_text(value), collapse = " "))
  if (tolower(name) %in% url_attributes && is_script_url(text)) {
    return("#")
  }
  text
}

# Browsers ignore control characters and spaces before and inside the scheme.
is_script_url <- function(x) {
  grepl("^javascript:", gsub("[[:cntrl:][:space:]]", "", x), ignore.case = TRUE)
}

# Keep one attribute current. Returns its first value.
follow_attribute <- function(id, name, fn, ctx) {
  last <- NULL
  first <- TRUE
  follow(ctx, function() {
    value <- format_attribute(name, fn())
    if (!first && !identical(value, last)) {
      push_patch(ctx, list("a", id, name, value))
    }
    last <<- value
    first <<- FALSE
  })
  last
}

# Slots -----------------------------------------------------------------------

# Run `fn` in an effect that reports what it reads to the nearest boundary, and
# its errors to the nearest error boundary. Returns nothing: `fn` stores its
# own result. `on_fail` runs when there is none.
follow <- function(ctx, fn, on_fail = NULL) {
  boundary <- use_context("chime_boundary")
  on_error <- use_context("chime_error")
  watched <- list()

  watch <- function(reads) {
    if (is.null(boundary) || identical(reads, watched)) {
      return()
    }
    previous <- watched
    watched <<- reads
    boundary$change(add = reads, remove = previous)
  }

  fail <- function(cnd) {
    if (!is.null(on_fail)) {
      on_fail()
    }
    if (is.null(on_error)) {
      return(as_failure(cnd))
    }
    on_error(cnd)
    NULL
  }

  attempt <- function() {
    tryCatch(
      {
        fn()
        NULL
      },
      chime_pending = function(cnd) {
        note_reads(cnd$source$self)
        NULL
      },
      error = fail
    )
  }

  start_effect(
    function() {
      out <- collect_reads(attempt)
      watch(out$reads)
      out$value
    },
    fail
  )
  if (!is.null(boundary)) {
    cleanup_add(function() watch(list()))
  }
}

markers <- function(ctx, id, html) {
  if (!ctx$page$live) {
    return(html)
  }
  paste0("<!--c:", id, "-->", html, "<!--/c:", id, "-->")
}

# Keep the content of `fn` current. Returns its HTML between two comments.
#
# Each run renders into a new scope. chime disposes of the old one after the new
# content is ready, so a slot that must wait keeps what the browser shows.
render_slot <- function(fn, ctx, id = next_id(ctx)) {
  page <- ctx$page
  holder <- scope_create()
  within <- ctx$tag %||% ctx$within
  slot <- new.env(parent = emptyenv())
  slot$html <- NULL
  scope <- NULL
  inner <- NULL
  first <- TRUE

  commit <- function(html, new_scope, new_inner) {
    if (!is.null(scope)) {
      scope_dispose(scope)
      retire_handlers(page, inner)
    }
    scope <<- new_scope
    inner <<- new_inner
    changed <- !identical(html, slot$html)
    if (!first && changed) {
      push_patch(ctx, list("h", id, html))
    }
    # After push_patch(), which forgets the HTML of every slot above.
    slot$html <- html
    changed
  }

  follow(
    ctx,
    function() {
      new_scope <- scope_open(holder)
      new_inner <- new_context(page, paste0(id, "."), ctx, slot)
      new_inner$within <- within
      done <- FALSE
      on.exit(if (!done) discard(page, new_scope, new_inner))

      with_handlers(page, {
        html <- run_in(new_scope, function() render(fn(), new_inner))
        done <- TRUE
        commit(html, new_scope, new_inner)
      })
    },
    on_fail = function() {
      commit(error_html(page), scope_open(holder), new_context(page))
    }
  )
  cleanup_add(function() {
    if (!is.null(inner)) retire_handlers(page, inner)
  })
  first <- FALSE
  markers(ctx, id, slot$html %||% "")
}

discard <- function(page, scope, ctx) {
  scope_dispose(scope)
  retire_handlers(page, ctx)
}

# Never send the message itself: it can contain paths, queries or secrets.
error_html <- function(page) {
  if (page$live) {
    "<span class=\"chime-error\">Something went wrong.</span>"
  } else {
    ""
  }
}
