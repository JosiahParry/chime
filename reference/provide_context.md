# Context

`provide_context()` makes a value available to the code that runs after it in
the same page, slot, or effect. `use_context()` finds the nearest value, and
then looks in those from [`doorbell::add_state()`](https://rdrr.io/pkg/doorbell/man/add_state.html).

## Usage

``` r
provide_context(key, value)

use_context(key, default = NULL)
```

## Arguments

|           |                                                          |
|-----------|----------------------------------------------------------|
| `key`     | String. The name of the value.                           |
| `value`   | Any R object, often a [`signal()`](signal.md).         |
| `default` | Any R object. Returned when no component provides `key`. |

## Details

Call both functions in the body of a component. Provide a value before you
create the components that use it.

A component is a plain function call, so it does not limit a value to the
components it creates. In `view(a(), b())`, `b()` also finds what `a()`
provides. Pass `⁠\() a()⁠` to keep the value inside a slot.

R runs a component you pass as an argument when the function first uses that
argument, which can be before the function provides a value. Pass a function,
such as `⁠\() toolbar()⁠`, when the component needs a context from there.

`provide_context()` is an error outside a page, such as in a layer or in the
callback of a promise, because every visitor would find the value. See
[chime](chime-package.md) for handlers that wait.

## Value

`provide_context()` returns `value`, invisibly. `use_context()`
returns the value or `default`.

## Examples

``` r
toolbar <- function() {
  theme <- use_context("theme", default = signal("light"))
  view(htmltools::tags$nav(class = theme))
}

app <- function() {
  provide_context("theme", signal("dark"))
  toolbar()
}

render_html(app)
```
