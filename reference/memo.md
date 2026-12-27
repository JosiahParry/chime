# Memos

Creates a value computed from other reactive values. chime computes it on the
first read, and again on the first read after one of its sources changed.

## Usage

``` r
memo(fn, equal = NULL)
```

## Arguments

|  |  |
|----|----|
| `fn` | Function without arguments. Returns the value. |
| `equal` | Function or `NULL`. Takes the old and the new value, and returns
`TRUE` when readers should ignore the change. `NULL` compares with
`identical()`. |

## Details

When a memo computes a value equal to the last one, its readers do not run.

If `fn` fails, the memo stores the error and raises it in every reader until
a source changes.

## Value

A function without arguments that returns the value.

## Examples

``` r
n <- signal(1)
parity <- memo(\() if (n() %% 2 == 0) "even" else "odd")
log <- effect(\() cat(parity(), "\n"))

# `parity` stays "odd", so the effect does not run.
set(n, 3)
set(n, 4)

dispose(log)
```
