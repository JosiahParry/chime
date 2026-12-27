# Dispose of a reactive object

Stops an effect, or removes a signal, a memo, a resource, an action, or
everything a [`create_root()`](create_root.md) call created.

## Usage

``` r
dispose(x)
```

## Arguments

|     |                           |
|-----|---------------------------|
| `x` | The object to dispose of. |

## Details

chime disposes of everything in a page when the page closes, so components
rarely need this. Reading a signal or a memo after its disposal is an error.

## Value

`NULL`, invisibly.

## Examples

``` r
count <- signal(0)
log <- effect(\() cat(count(), "\n"))

dispose(log)
set(count, 1)
```
