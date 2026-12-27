# Run asynchronous work on demand

`action()` prepares work that starts when you call `dispatch()`, such as
saving a form.

## Usage

``` r
action(fn)

dispatch(x, ...)
```

## Arguments

|       |                                               |
|-------|-----------------------------------------------|
| `fn`  | Function. Returns a promise or a plain value. |
| `x`   | An action.                                    |
| `...` | Arguments for `fn`.                           |

## Details

Use [`is_pending()`](is_pending.md) to disable a button during the work, and [`get_error()`](is_pending.md) to
show why it failed. Reading an action after a failure returns `NULL`, and
chime logs the error to the R console.

When you dispatch an action again before it ends, chime ignores the older
result. It does not cancel the older work.

## Value

`action()` returns a function without arguments that returns the
last result, or `NULL` before the first one. `dispatch()` returns `x`,
invisibly.

## Examples

``` r
save <- action(\(name) paste("Saved", name))
save()

dispatch(save, "report.csv")
save()
```
