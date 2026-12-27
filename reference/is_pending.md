# Follow the state of a resource or action

`is_pending()` tells you whether work is running. `get_error()` returns the
error of the last run.

## Usage

``` r
is_pending(x)

get_error(x)
```

## Arguments

|     |                                                                  |
|-----|------------------------------------------------------------------|
| `x` | A [`resource()`](resource.md) or an [`action()`](action.md). |

## Details

Both are reactive reads, so a slot that calls them renders again when the
state changes.

## Value

`is_pending()` returns `TRUE` or `FALSE`. `get_error()` returns a
condition, or `NULL` if the last run did not fail.

## Examples

``` r
save <- action(\() stop("Disk full"))
dispatch(save)

is_pending(save)
conditionMessage(get_error(save))
```
