# Change several signals at once

Effects and slots wait until the expression ends, then run once.

## Usage

``` r
batch(expr)
```

## Arguments

|        |                |
|--------|----------------|
| `expr` | An expression. |

## Details

chime runs every event handler in a batch.
If `expr` fails, chime keeps the changes it made and raises the error.

## Value

The value of `expr`.

## Examples

``` r
first <- signal("Ada")
last <- signal("Lovelace")
greeting <- effect(\() cat(first(), last(), "\n"))

batch({
  set(first, "Grace")
  set(last, "Hopper")
})

dispose(greeting)
```
