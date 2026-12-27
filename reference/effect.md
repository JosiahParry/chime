# Effects

Runs a function now, and again each time a value it read changes.

## Usage

``` r
effect(fn)
```

## Arguments

|      |                             |
|------|-----------------------------|
| `fn` | Function without arguments. |

## Details

Use an effect to write a file, log a value, or call another service. To
compute a value, use [`memo()`](memo.md).

An effect stops when the component, slot, or [`create_root()`](create_root.md) call that
created it ends. Reading a [`resource()`](resource.md) without a value ends the run early,
and chime runs the effect again when the value arrives.

Inside a page, an error goes to the nearest [`error_boundary()`](error_boundary.md). Outside one,
the function that started the run raises it. If the first run fails,
`effect()` raises the error and disposes of the effect.

## Value

An effect, invisibly. Pass it to [`dispose()`](dispose.md) to stop it.

## Examples

``` r
count <- signal(0)
log <- effect(\() cat("count is", count(), "\n"))

set(count, 1)
dispose(log)
set(count, 2)
```
