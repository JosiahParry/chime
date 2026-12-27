# Catch errors in a view

Shows `fallback` when a slot, an effect, or a resource in `children` fails.

## Usage

``` r
error_boundary(children, fallback = NULL)
```

## Arguments

|            |                                                             |
|------------|-------------------------------------------------------------|
| `children` | A view, a tag, or a function that returns one.              |
| `fallback` | A view, a tag, a string, or a function that takes the error 
              condition and a `retry` function, and returns one of them.   |

## Details

`retry()` renders `children` again. Pass `children` as a function to create
its signals and resources again as well.

Without a boundary, chime logs the error to the R console and shows
"Something went wrong." in the slot. The browser never receives the message
of the error unless your fallback shows it.

## Value

A view.

## Examples

``` r
error_boundary(
  \() stop("No connection"),
  fallback = \(error, retry) {
    htmltools::tags$p(
      conditionMessage(error),
      htmltools::tags$button(on_click = retry, "Try again")
    )
  }
)
```
