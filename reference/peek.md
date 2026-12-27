# Read without following

`peek()` returns the current value of a signal, memo, resource, or action.

## Usage

``` r
peek(x)
```

## Arguments

|  |  |
|----|----|
| `x` | A [`signal()`](signal.md), [`memo()`](memo.md), [`resource()`](resource.md) or [`action()`](action.md). |

## Details

`peek()` returns `NULL` for a resource that is still loading.

## Value

The value of `x`.

## Examples

``` r
count <- signal(1)
step <- signal(10)

# Runs again when `count` changes, not when `step` does.
total <- memo(\() count() * peek(step))
total()
```
