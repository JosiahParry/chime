# Run code when the owner ends

Registers a function that chime calls once, before the current effect or slot
runs again, or when the page or the [`create_root()`](create_root.md) call ends.

## Usage

``` r
on_cleanup(fn)
```

## Arguments

|      |                             |
|------|-----------------------------|
| `fn` | Function without arguments. |

## Details

An error in `fn` becomes a message, so that the other cleanups still run.

## Value

`NULL`, invisibly.

## Examples

``` r
path <- signal("a.csv")

watcher <- effect(\() {
  current <- path()
  cat("open", current, "\n")
  on_cleanup(\() cat("close", current, "\n"))
})

set(path, "b.csv")
dispose(watcher)
```
