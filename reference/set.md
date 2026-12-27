# Change a signal

`set(x, value)` replaces the value of a signal. `update(x, fn)` calls `fn`
with the current value and stores what it returns.

## Usage

``` r
set(x, value)
```

## Arguments

|  |  |
|----|----|
| `x` | A [`signal()`](signal.md), or a [`resource()`](resource.md) to replace its value until
the next fetch. |
| `value` | Any R object. The new value. |

## Details

`update()` is a method for the generic in the stats package.

Effects and slots that read the signal run before `set()` returns, unless a
[`batch()`](batch.md) or an event handler is running.

## Value

`x`, invisibly.

## Examples

``` r
todos <- signal(c("wash", "dry"))

set(todos, "wash")
update(todos, \(x) c(x, "fold"))
todos()
```
