# Render a view to a string

Returns the HTML of a view as it is now, without slots or event handlers.

## Usage

``` r
render_html(x)
```

## Arguments

|     |                                         |
|-----|-----------------------------------------|
| `x` | A view, a tag, or a component function. |

## Details

Use this to test a component, or to write an email or a static file. A
[`suspense()`](suspense.md) shows its fallback while a resource is loading.

## Value

An [`htmltools::HTML()`](https://rdrr.io/pkg/htmltools/man/HTML.html) string.

## Examples

``` r
greeting <- function(name) {
  view(htmltools::tags$p("Hello, ", name))
}

render_html(greeting("<Ada>"))
```
