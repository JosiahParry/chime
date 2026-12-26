View <- new_class("View", properties = list(content = class_any))

# A view that writes its own HTML. `render` takes a render context.
Block <- new_class(
  "Block",
  parent = View,
  properties = list(render = class_function)
)

#' Views
#'
#' A component is a function that returns a view. `view()` combines tags, text,
#' and other views into one.
#'
#' @param ... Tags from htmltools, strings, numbers, reactive values, functions,
#'   and other views.
#' @return A view. Printing it shows the HTML of its current state.
#' @details
#' chime runs a component once. The parts that change are slots:
#'
#' * A signal, a memo, a resource, or a function among the children of a tag is a
#'   slot. chime renders it again when a value it read changes.
#' * A reactive value or a function as an attribute updates that attribute. For
#'   a logical value, `TRUE` adds the attribute and `FALSE` removes it.
#' * An attribute that starts with `on_`, such as `on_click`, is an event
#'   handler. See [event handlers][prevent_default].
#' * `bind_value` and `bind_checked` connect an input to a signal in both
#'   directions.
#'
#' A view inside a view adds its content and nothing else. Only a function
#' decides what runs again: in `view(\() a(), inner())`, a change of `a` leaves
#' `inner()` alone.
#'
#' @section Binding inputs:
#' `bind_value = x` shows the signal `x` in an `<input>`, `<textarea>` or
#' `<select>`, and sets `x` when the user edits it. For a checkbox use
#' `bind_checked`. Radio buttons share one signal through `bind_value`.
#'
#' When the signal contains a number, chime converts the text to a number, and
#' text that is not a number becomes `NA`.
#'
#' @section Safety:
#' chime escapes text and attribute values. It writes [htmltools::HTML()] as it
#' is, so never pass user input to `HTML()`. A `javascript:` URL in an attribute
#' such as `href` becomes `#`.
#' @export
#' @examples
#' library(htmltools)
#'
#' counter <- function(start = 0) {
#'   count <- signal(start)
#'
#'   view(
#'     tags$button(on_click = \() set(count, count() + 1), "Add one"),
#'     tags$p(class = \() if (count() > 9) "high", "Count: ", count)
#'   )
#' }
#'
#' counter(3)
view <- function(...) {
  View(content = list2(...))
}

new_block <- function(render) {
  Block(content = NULL, render = render)
}

#' Render a view to a string
#'
#' Returns the HTML of a view as it is now, without slots or event handlers.
#'
#' @param x A view, a tag, or a component function.
#' @return An [htmltools::HTML()] string.
#' @details
#' Use this to test a component, or to write an email or a static file. A
#' [suspense()] shows its fallback while a resource is loading.
#' @export
#' @examples
#' greeting <- function(name) {
#'   view(htmltools::tags$p("Hello, ", name))
#' }
#'
#' render_html(greeting("<Ada>"))
render_html <- function(x) {
  root <- create_root(function() {
    render(build(x), new_context(new_page(live = FALSE)))
  })
  on.exit(dispose(root))
  htmltools::HTML(root@value)
}

method(print, View) <- function(x, ...) {
  cat(render_html(x), "\n", sep = "")
  invisible(x)
}

method(format, View) <- function(x, ...) as.character(render_html(x))

method(print, Reactive) <- function(x, ...) {
  type <- sub("^.*::", "", class(x)[[1L]])
  cat("<", type, ">\n", sep = "")
  print(peek(x), ...)
  invisible(x)
}

# Lets htmltools functions print a tag that contains views or signals.
method(as.tags, View) <- function(x, ...) render_html(x)

method(as.tags, Reactive) <- function(x, ...) render_html(x)

# A function builds its content on each call. Anything else is content already.
build <- function(x) {
  if (is.function(x) && !is_reactive(x)) x() else x
}
