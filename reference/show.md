# Show content on a condition

Shows `children` while `when` is `TRUE` and `fallback` otherwise.

## Usage

``` r
show(when, children, fallback = NULL)
```

## Arguments

|  |  |
|----|----|
| `when` | A reactive value, or a function that returns `TRUE` or `FALSE`. |
| `children`, `fallback` | A view, a tag, a string, or a function that returns
one of them. |

## Details

chime renders again only when the condition changes, so
`⁠show(\() count() > 5, ...)⁠` ignores a change from 6 to 7.

chime builds a view you pass directly once, and its signals keep their values
while it is hidden. It calls a function each time the content appears. Use a
function when the content is only valid while the condition holds.

## Value

A view.

## Examples

``` r
user <- signal(NULL)

greeting <- show(
  \() !is.null(user()),
  \() htmltools::tags$p("Hello, ", user()$name),
  fallback = "Please log in."
)
greeting

set(user, list(name = "Ada"))
greeting
```
