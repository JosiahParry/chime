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

render <- function(x, ctx) {
  if (is.null(x)) {
    return("")
  }
  if (inherits(x, "html")) {
    return(paste(as.character(x), collapse = " "))
  }
  page <- ctx$page
  if (!inherits(x, "shiny.tag")) {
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
      add_dependencies(page, list(x))
      return("")
    }
    add_dependencies(page, attr(x, "html_dependencies", exact = TRUE))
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
    return(render(htmltools::as.tags(x), ctx))
  }

  while (length(x$.renderHooks)) {
    hook <- x$.renderHooks[[1L]]
    x$.renderHooks <- x$.renderHooks[-1L]
    x <- hook(x)
    if (!inherits(x, "shiny.tag")) {
      return(render(x, ctx))
    }
  }
  add_dependencies(page, attr(x, "html_dependencies", exact = TRUE))
  name <- x$name

  if (name == "head") {
    html <- render_all(x$children, ctx)
    if (page$live && nzchar(html)) {
      # The browser's copy of a tag with an id may differ from this HTML by now.
      has_id <- page$started && grepl(" data-ch=\"", html, fixed = TRUE)
      is_new <- !html %in% page$head
      if (is_new && !has_id) {
        page$head <- c(page$head, html)
      }
      title <- regmatches(html, regexpr("<title.*?</title>", html, perl = TRUE))
      if (page$started) {
        # The browser needs a new tag in an open page as a patch. A title can
        # also return to an earlier one.
        if (is_new || has_id) {
          push_op(page, list("d", html))
        } else if (length(title) && !identical(title, page$title)) {
          push_op(page, list("d", title))
        }
      }
      # A browser shows the first title of a new page, and then the last patch.
      if (length(title) && (page$started || is.null(page$title))) {
        page$title <- title
      }
    }
    return("")
  }
  check_name(name)

  # HTML parsers put a row of a <table> into a new <tbody>, which separates the
  # comments of the slot around the row. A row before the slot avoids that.
  if (name == "tr" && identical(ctx$tag, "table")) {
    ctx$tag <- "tbody"
  } else if (name %in% c("caption", "colgroup", "thead", "tbody", "tfoot")) {
    if (identical(ctx$tag, "tbody")) ctx$tag <- "table"
  } else if (
    name == "tr" &&
      page$live &&
      is.null(ctx$tag) &&
      identical(ctx$within, "table")
  ) {
    cli::cli_abort(c(
      "A slot cannot put a {.code <tr>} directly in a {.code <table>}.",
      i = "Wrap the slot in {.code tags$tbody()}."
    ))
  }

  # Attributes ----------------------------------------------------------------

  attribs <- x$attribs
  open <- paste0("<", name)
  # What a bound <textarea> contains, and what a static bound <select> shows.
  text <- NULL
  selected <- page$selected
  if (length(attribs)) {
    if (anyDuplicated(names(attribs))) {
      # htmltools allows a name twice. format_attribute() joins a list of
      # values. Handlers and bindings stay apart, so that each one runs.
      is_code <- grepl("^(on|bind)_", names(attribs))
      plain <- attribs[!is_code]
      joined <- lapply(unique(names(plain)), function(name) {
        values <- unname(plain[names(plain) == name])
        if (length(values) == 1L) values[[1L]] else values
      })
      names(joined) <- unique(names(plain))
      attribs <- c(joined, attribs[is_code])
    }
    names <- names(attribs)
    is_event <- startsWith(names, "on_")
    is_bound <- startsWith(names, "bind_")
    is_dynamic <- vapply(attribs, has_slot, NA)
    is_handler <- vapply(attribs, inherits, NA, "chime::Handler")

    # As an attribute slot, `onclick = \() save()` would save while it renders.
    wrong <- names[(is_dynamic | is_handler) & !is_event]
    wrong <- wrong[grepl("^on[a-z]", wrong, ignore.case = TRUE)]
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

    id <- if (any(is_event | is_bound | is_dynamic)) next_id(ctx)
    for (i in which(!is_event & !is_bound)) {
      value <- attribs[[i]]
      value <- if (is_dynamic[[i]]) {
        follow_value(ctx, "a", id, names[[i]], value)$value
      } else {
        format_attribute(names[[i]], value)
      }
      open <- paste0(open, write_attribute(names[[i]], value))
    }

    events <- .mapply(
      as_handler,
      list(attribs[is_event], names[is_event]),
      list(call = NULL)
    )
    names(events) <- sub("^on_", "", names[is_event])

    # The type of event that a binding uses. The browser takes the state of such
    # an input from new HTML, even when its attributes stay the same.
    bound_type <- NULL
    if (any(is_bound)) {
      binding <- names[is_bound]
      if (length(binding) > 1L) {
        cli::cli_abort(
          "An input can have one binding, not {length(binding)}.",
          call = NULL
        )
      }
      if (!binding %in% c("bind_value", "bind_checked")) {
        cli::cli_abort(
          "Use {.arg bind_value} or {.arg bind_checked}, not {.arg {binding}}.",
          call = NULL
        )
      }
      handler <- attribs[is_bound][[1L]]
      if (!inherits(handler, "chime::Handler")) {
        check_signal(handler, arg = binding, call = NULL)
        handler <- as_handler(handler)
      }
      target <- handler@fn
      check_signal(target, arg = binding, call = NULL)

      is_select <- name == "select"
      # Radio buttons share a signal, and each has a value of its own.
      own <- if (binding == "bind_value" && identical(attribs$type, "radio")) {
        as_text(attribs$value %||% "on")
      }
      is_choice <- binding == "bind_checked" || !is.null(own)
      write <- function(value) {
        if (is_choice) {
          return(value)
        }
        text <- as_text(value)
        text[is.na(text)] <- ""
        if (is_select) I(text) else paste(text, collapse = " ")
      }

      # What the browser already shows. chime does not send it back, so the
      # cursor stays where it is.
      shown <- follow_value(
        ctx,
        "p",
        id,
        if (is_choice) "checked" else "value",
        function() {
          value <- target()
          if (binding == "bind_checked") {
            isTRUE(value)
          } else if (is_choice) {
            identical(as_text(value), own)
          } else {
            value
          }
        },
        write
      )
      handler@fn <- function(event) {
        if (binding == "bind_checked") {
          value <- isTRUE(event$checked)
        } else {
          # The browser sends text. Give it the type of the current value.
          value <- as.character(unlist(own %||% event$value))
          current <- peek(target)
          if (is.numeric(current)) {
            value <- suppressWarnings(as.numeric(value))
            if (length(value) == 0L) {
              value <- NA_real_
            }
            fits <- value %% 1 == 0 & abs(value) <= .Machine$integer.max
            if (is.integer(current) && all(fits, na.rm = TRUE)) {
              value <- as.integer(value)
            }
          }
        }
        shown$value <- if (is_choice) isTRUE(event$checked) else value
        # The user changed the browser's copy.
        forget_html(ctx)
        set(target, value)
      }

      value <- write(shown$value)
      bound_type <- if (is_choice || is_select) "change" else "input"
      # First, so that the other handlers read the new value.
      events <- c(set_names(list(handler), bound_type), events)
      if (is_choice) {
        open <- paste0(open, write_attribute("checked", if (value) TRUE))
      } else if (is_select && page$live) {
        json <- to_json(as.list(value))
        open <- paste0(open, write_attribute("data-ch-value", json))
      } else if (is_select) {
        selected <- value
      } else if (name == "textarea") {
        # HTML drops the first newline of a textarea.
        text <- paste0("\n", escape(value))
      } else {
        open <- paste0(open, write_attribute("value", value))
      }
    }

    if (!is.null(id) && page$live) {
      open <- paste0(open, write_attribute("data-ch", id))
    }
    # The browser names an element and an event type. Only a handler in the
    # page's table can run.
    #
    # A slot that renders again reuses its ids, and the user may click before the
    # new HTML arrives. Each record therefore stores the first message after
    # which the browser shows it, and an event runs the handler the user saw.
    if (length(events) && page$live) {
      specs <- character()
      for (type in unique(names(events))) {
        handlers <- unname(events[names(events) == type])
        record <- new.env(parent = emptyenv())
        record$key <- paste0(id, ":", type)
        record$fns <- lapply(handlers, function(x) x@fn)
        record$from <- 0
        record$live <- TRUE
        ctx$handlers[[length(ctx$handlers) + 1L]] <- record
        page$fresh[[length(page$fresh) + 1L]] <- record
        page$handlers[[record$key]] <- c(page$handlers[[record$key]], record)

        has_flag <- function(flag) {
          any(vapply(handlers, function(x) attr(x, flag, exact = TRUE), NA))
        }
        delay <- unlist(lapply(handlers, function(x) x@debounce))
        flags <- c(
          if (type == "submit" || has_flag("prevent")) "p",
          if (has_flag("stop")) "s",
          if (length(delay)) paste0("d", max(delay)),
          if (type %in% bound_type) "b"
        )
        specs <- c(specs, paste(c(type, flags), collapse = ":"))
      }
      if ("upload" %in% names(events)) {
        add_dependency(page, script_part("upload"))
      }
      specs <- paste(specs, collapse = " ")
      open <- paste0(open, write_attribute("data-ch-on", specs))
    }
  }

  # Children ------------------------------------------------------------------

  if (name %in% void_elements) {
    return(paste0(open, ">"))
  }
  if (is.null(text) && name %in% text_elements) {
    if (has_slot(x$children)) {
      cli::cli_abort(
        c(
          "A {.code <{name}>} element cannot contain a slot.",
          i = if (name == "textarea") "Use {.arg bind_value}."
        ),
        call = NULL
      )
    }
    text <- render_all(x$children, ctx)
  }
  if (is.null(text)) {
    outer_tag <- ctx$tag
    outer_selected <- page$selected
    ctx$tag <- name
    page$selected <- selected
    text <- render_all(x$children, ctx)
    ctx$tag <- outer_tag
    page$selected <- outer_selected
  }
  # A static page has no script to choose the option of a bound <select>.
  if (
    name == "option" &&
      !is.null(page$selected) &&
      !"selected" %in% names(attribs)
  ) {
    value <- attribs$value
    if (is.function(value)) {
      value <- value()
    }
    own <- if (is.null(value)) trimws(text) else escape(paste(as_text(value)))
    if (own %in% vapply(page$selected, escape, "")) {
      open <- paste0(open, " selected")
    }
  }
  paste0(open, ">", text, "</", name, ">")
}

has_slot <- function(x) {
  if (is.list(x)) any(vapply(x, has_slot, NA)) else is.function(x)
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

url_attributes <- c("action", "formaction", "href", "src", "xlink:href")

# Returns a string, `TRUE` for an attribute without a value, or `NULL`. A
# function gives the current value, and the values of a list become one.
format_attribute <- function(name, value) {
  if (is.function(value)) {
    value <- value()
  }
  if (is_bare_list(value)) {
    value <- lapply(value, function(x) if (is.function(x)) x() else x)
    value <- unlist(value)
    if (name == "style" && length(value)) {
      value <- sub("[;[:space:]]+$", "", value)
      value <- paste(value[nzchar(value)], collapse = "; ")
    }
  }
  if (length(value) == 0L) {
    return(NULL)
  }
  if (is.logical(value) && length(value) == 1L) {
    if (is.na(value)) {
      return(TRUE)
    }
    # In these, "false" means something other than a missing attribute.
    if (
      grepl("^(aria-|data-)", name) ||
        name %in% c("contenteditable", "draggable", "spellcheck")
    ) {
      return(if (value) "true" else "false")
    }
    return(if (value) TRUE)
  }
  text <- enc2utf8(paste(as_text(value), collapse = " "))
  if (tolower(name) %in% url_attributes) {
    # Browsers ignore control characters and spaces before and in the scheme.
    url <- gsub("[[:cntrl:][:space:]]", "", text)
    if (grepl("^javascript:", url, ignore.case = TRUE)) {
      return("#")
    }
  }
  text
}

# Keep an attribute (`op` is "a") or a property (`op` is "p") of an element
# current. Returns an environment with the `value` the browser shows, which
# `write` turns into the one to send.
#
# The effect lives as long as the page. A promise that nothing forces would keep
# the whole tag around the attribute that long.
follow_value <- function(ctx, op, id, name, fn, write = identity) {
  force(ctx)
  force(op)
  force(id)
  force(name)
  force(fn)
  force(write)
  shown <- new.env(parent = emptyenv())
  first <- TRUE
  follow(function() {
    value <- if (op == "a") format_attribute(name, fn) else fn()
    if (!first && !identical(value, shown$value)) {
      push_patch(ctx, list(op, id, name, write(value)))
    }
    # assign() stores a `NULL` as well.
    assign("value", value, envir = shown)
    first <<- FALSE
  })
  shown
}

# Slots -----------------------------------------------------------------------

# Run `fn` in an effect that reports what it reads to the nearest boundary, and
# its errors to the nearest error boundary. Returns nothing: `fn` stores its
# own result. `on_fail` runs when there is none.
follow <- function(fn, on_fail = NULL) {
  change_reads <- use_context("chime_boundary")
  on_error <- use_context("chime_error")
  watched <- list()

  watch <- function(reads) {
    if (is.null(change_reads) || identical(reads, watched)) {
      return()
    }
    previous <- watched
    watched <<- reads
    change_reads(add = reads, remove = previous)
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

  start_effect(
    function() {
      out <- collect_reads(function() {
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
      })
      watch(out$reads)
      out$value
    },
    fail
  )
  if (!is.null(change_reads)) {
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

  # Returns whether the browser needs a patch to see the new content.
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
    function() {
      new_scope <- scope_open(holder)
      new_inner <- new_context(page, paste0(id, "."), ctx, slot)
      new_inner$within <- within
      done <- FALSE
      on.exit(
        if (!done) {
          scope_dispose(new_scope)
          retire_handlers(page, new_inner)
        }
      )

      # The outermost slot decides when the browser sees the new handlers.
      outermost <- !page$rendering
      if (outermost) {
        page$rendering <- TRUE
        page$fresh <- list()
        on.exit(page$rendering <- FALSE, add = TRUE)
      }
      html <- run_in(new_scope, function() render(fn(), new_inner))
      done <- TRUE
      changed <- commit(html, new_scope, new_inner)
      if (outermost) {
        from <- if (changed) page$seq + 1 else 0
        for (record in page$fresh) {
          record$from <- from
        }
        page$fresh <- list()
      }
    },
    on_fail = function() {
      # Never send the message itself: it can contain paths, queries or secrets.
      html <- if (page$live) {
        "<span class=\"chime-error\">Something went wrong.</span>"
      } else {
        ""
      }
      commit(html, scope_open(holder), new_context(page))
    }
  )
  cleanup_add(function() {
    if (!is.null(inner)) retire_handlers(page, inner)
  })
  first <- FALSE
  markers(ctx, id, slot$html %||% "")
}
