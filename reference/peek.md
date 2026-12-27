# Read without following

`peek()` returns the current value of a signal, memo, resource, or action.
`untrack()` does the same for every read in an expression.

## Usage

``` r
peek(x)

untrack(expr)
```

## Arguments

|  |  |
|----|----|
| `x` | A [`signal()`](signal.md), [`memo()`](memo.md), [`resource()`](resource.md) or [`action()`](action.md). |
| `expr` | An expression. |

## Details

`peek()` returns `NULL` for a resource that is still loading.

## Value

`peek()` returns the value of `x`. `untrack()` returns the value of
`expr`.

## Examples

``` r
count <- signal(1)
step <- signal(10)

# Runs again when `count` changes, not when `step` does.
total <- memo(\() count() * peek(step))
total()

untrack(count() + step())
```
