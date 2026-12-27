# Views

A component is a function that returns a view. `view()` combines tags, text,
and other views into one.

## Usage

``` r
view(...)
```

## Arguments

|       |                                                                    |
|-------|--------------------------------------------------------------------|
| `...` | Tags from htmltools, strings, numbers, reactive values, functions, 
         and other views.                                                    |

## Details

chime runs a component once. The parts that change are slots:

- A signal, a memo, a resource, or a function among the children of a tag is a
  slot. chime renders it again when a value it read changes.

- A reactive value or a function as an attribute updates that attribute. For
  a logical value, `TRUE` adds the attribute and `FALSE` removes it.

- An attribute that starts with `on_`, such as `on_click`, is an event
  handler. See [event handlers](prevent_default.md).

- `bind_value` and `bind_checked` connect an input to a signal in both
  directions.

A view inside a view adds its content and nothing else. Only a function
decides what runs again: in `⁠view(\() a(), inner())⁠`, a change of `a` leaves
`inner()` alone.

## Value

A view. Printing it shows the HTML of its current state.

## Binding inputs

`bind_value = x` shows the signal `x` in an `⁠<input>⁠`, `⁠<textarea>⁠` or
`⁠<select>⁠`, and sets `x` when the user edits it. For a checkbox use
`bind_checked`. Radio buttons share one signal through `bind_value`.

When the signal contains a number, chime converts the text to a number, and
text that is not a number becomes `NA`.

## Safety

chime escapes text and attribute values. It writes [`htmltools::HTML()`](https://rdrr.io/pkg/htmltools/man/HTML.html) as it
is, so never pass user input to `HTML()`. A `⁠javascript:⁠` URL in an attribute
such as `href` becomes `⁠#⁠`.

## Examples

``` r
library(htmltools)

counter <- function(start = 0) {
  count <- signal(start)

  view(
    tags$button(on_click = \() set(count, count() + 1), "Add one"),
    tags$p(class = \() if (count() > 9) "high", "Count: ", count)
  )
}

counter(3)
```
