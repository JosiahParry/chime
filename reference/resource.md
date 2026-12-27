# Load data without blocking R

Calls `fetch` now, and again when a reactive value it read changes.

## Usage

``` r
resource(fetch)

refetch(x)
```

## Arguments

|         |                                                    |
|---------|----------------------------------------------------|
| `fetch` | Function without arguments. Returns a promise or a 
           plain value.                                        |
| `x`     | A resource.                                        |

## Details

Read a resource like a signal. A slot, memo, or effect that reads a resource
without a value stops there, and chime runs it when the value arrives. A read
anywhere else, such as in the body of a component, is an error. Put a
[`suspense()`](suspense.md) around the slots to show something in the meantime. If `fetch`
fails, reading the resource raises the error for the nearest
[`error_boundary()`](error_boundary.md).

The promise must come from work that does not block R, such as an
asynchronous HTTP request. chime runs `fetch` in the R process that serves
the pages, so slow R code in it stops every visitor.

chime follows only the reactive values `fetch` reads before it returns, so
read them before the first `promises::then()`.

When a source changes during a fetch, chime ignores the older result. To stop
the older work as well, call [`on_cleanup()`](on_cleanup.md) in `fetch`. Readers do not run
when the new value is `identical()` to the old one.

Create a resource in the body of a component. A slot that creates a resource
starts a new fetch on every run.

## Value

`resource()` returns a function without arguments that returns the
loaded value. `refetch()` returns `x`, invisibly.

## Examples

``` r
library(promises)

id <- signal(1)
user <- resource(\() {
  current <- id()
  promise_resolve(paste("user", current))
})

is_pending(user)
while (!later::loop_empty()) later::run_now()
user()
```
