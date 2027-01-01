# Event handlers

Give a tag an attribute named `on_` and an event, such as `on_click`, with a
function as its value. These functions change how the browser treats the
event.

## Usage

``` r
prevent_default(fn)

stop_propagation(fn)

debounce(fn, ms = 250)
```

## Arguments

|      |                                                                 |
|------|-----------------------------------------------------------------|
| `fn` | Function, or another of these handlers.                         |
| `ms` | Number. Milliseconds without a new event before chime sends the 
        last one.                                                        |

## Details

- `prevent_default()` stops the browser's own reaction, such as following a
  link.

- `stop_propagation()` stops handlers on the elements around this one.

- `debounce()` waits until the user pauses. It accepts a signal too, for
  `bind_value`.

chime calls the function with a list that describes the event, or without
arguments if it has none. The list has these elements:

- `type`: the event, such as `"click"`

- `value` and `checked`: the state of the input

- `key`: the key of a keyboard event, such as `"Enter"`

- `alt`, `ctrl`, `meta`, and `shift`: whether the user held that key

- `form`: for `on_submit`, a list with the value of each named field

- `data`: the `⁠data-⁠` attributes of the element

Browsers do not send every event to the elements around its target. For
example, `on_focus` and `on_mouseenter` ignore the elements inside this one,
and `on_focusin` and `on_mouseover` do not.

A click, a change, a submit, a lost focus, or the Enter key sends other
delayed events first, so its handler reads the current values.

The browser sends all of these, so check them like any other request.

Slots wait until a handler ends, then run once. An error in a handler goes to
the R console, and the page keeps working. `on_submit` always prevents the default, because the
browser would leave the page.

## Value

An event handler.

## Examples

``` r
library(htmltools)

query <- signal(NULL)

view(
  tags$input(type = "search", bind_value = debounce(query, 300)),
  tags$a(href = "/help", on_click = prevent_default(\() set(query, "help"))),
  tags$input(on_keydown = \(event) if (event$key == "Enter") set(query, event$value))
)
```
