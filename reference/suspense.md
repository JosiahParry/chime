# Wait for resources

Both functions show `fallback` while chime loads a [`resource()`](resource.md) that
`children` reads. When chime loads it again, `suspense()` returns to the
fallback and `transition()` keeps the old content.

## Usage

``` r
suspense(children, fallback = NULL)

transition(children, fallback = NULL, pending = NULL)
```

## Arguments

|  |  |
|----|----|
| `children` | A view, a tag, or a function that returns one. |
| `fallback` | A view, a tag, a string, or a function that returns one. |
| `pending` | A [`signal()`](signal.md) or `NULL`. chime sets it to `TRUE` while it
loads a resource, for example to dim the old content. |

## Details

Read the resources inside a slot, such as `⁠\() users()⁠`. chime renders
`children` at once, starts every resource at the same time, and keeps the
content out of sight until it is complete.

Both functions follow the resources that slots and attributes in `children`
read, and leave out those inside a nested `suspense()`.

## Value

A view.

## Examples

``` r
library(promises)

city <- signal("Oslo")
weather <- resource(\() promise_resolve(paste("Rain in", city())))

suspense(
  \() htmltools::tags$p(weather()),
  fallback = "Loading..."
)
```
