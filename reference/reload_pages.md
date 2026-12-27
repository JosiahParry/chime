# Reload open pages

Closes the pages that `when` returns `TRUE` for, in every tab and window. Each
browser then loads its page again, and gets what the visitor can see now.

## Usage

``` r
reload_pages(when)
```

## Arguments

|  |  |
|----|----|
| `when` | Function. It names values that the handler of the page gave to
[`provide_context()`](provide_context.md), or that come from [`doorbell::add_state()`](https://rdrr.io/pkg/doorbell/man/add_state.html). |

## Details

chime skips a page without a value that `when` names.

The pages stop at once, and their browsers reload half a second later. By then
a browser has the new cookie of the response that signs its user out.

## Value

The number of pages, invisibly.

## Examples

``` r
sign_out <- function(req) {
  id <- req$session$user_id
  reload_pages(\(user) identical(user$id, id))
  doorbell::redirect("/sign-in") |> doorbell::clear_session()
}
```
