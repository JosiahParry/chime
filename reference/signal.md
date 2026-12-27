# Signals

`signal()` creates a value that views, memos, and effects can follow.
Call the signal to read it, and use `set()` or `update()` to change it.

## Usage

``` r
signal(value = NULL, equal = NULL)
```

## Arguments

|         |                                                                  |
|---------|------------------------------------------------------------------|
| `value` | Any R object. The first value.                                   |
| `equal` | Function or `NULL`. Takes the old and the new value, and returns 
           `TRUE` when chime should ignore the change. `NULL` compares with  
           `identical()`.                                                    |

## Details

A memo, an effect, or a slot follows every signal it reads while it runs.
Setting a signal to an equal value does nothing.

An environment or R6 object that you change in place stays identical to
itself, so chime ignores the change. Create the signal with
`⁠equal = \(old, new) FALSE⁠` to notify its readers on every write.

A signal belongs to the component, slot, or [`create_root()`](create_root.md) call that created
it, and chime disposes of both together.
A signal created at the top level of a script belongs to the R process, so
every page can read and change it.

## Value

`signal()` returns a function without arguments that returns the
current value.

## Examples

``` r
count <- signal(0)
count()

set(count, 5)
update(count, \(n) n + 1)
count()
```
