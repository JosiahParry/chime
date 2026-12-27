# Own reactive objects

`create_root()` runs a function and becomes the owner of every signal, memo
and effect it creates. Disposing of the root disposes of all of them.

## Usage

``` r
create_root(fn)
```

## Arguments

|      |                             |
|------|-----------------------------|
| `fn` | Function without arguments. |

## Details

A page, a slot, and an effect are owners too, so use `create_root()` for
reactive code that runs outside a page, such as a test.

## Value

A root. Its `value` property is what `fn` returned.

## Examples

``` r
count <- signal(0)

root <- create_root(\() {
  effect(\() cat("count is", count(), "\n"))
  memo(\() count() * 2)
})

set(count, 4)
root@value()

dispose(root)
```
