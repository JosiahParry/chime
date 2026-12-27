# Listen to server-sent events

Calls a function for each event of a stream, such as a notification, an
alert, or a new order.

## Usage

``` r
listen(source, on_event, headers = list())
```

## Arguments

[TABLE]

## Details

Call `listen()` at the top level of a script to read a stream once for the
whole app. `on_event` sets a signal, and every page that reads the signal
follows it. The listener runs until R stops.

Call it in the body of a component to read a stream for one page, such as the
alerts of one user. It stops when the page closes. Each page then has a
connection of its own to a URL.

chime renders once for the events that arrive together, so a burst does not
slow the pages down.

Events arrive in order. If `on_event` returns a promise, the next event waits
for it. An error in `on_event` goes to the R console, and the next event still
arrives.

doorbell connects again when a connection ends. See [`doorbell::read_events()`](https://rdrr.io/pkg/doorbell/man/read_events.html).

## Value

A listener, invisibly. Pass it to [`dispose()`](dispose.md) to stop it.

## Examples

``` r
orders <- signal(list())
shop <- doorbell::event_channel()

listener <- listen(shop, \(event) {
  update(orders, \(x) c(x, list(event$data$item)))
})

shop$publish(list(item = "tea"))
while (length(orders()) == 0) later::run_now(0.1)
orders()

dispose(listener)

listen(
  "https://api.example.com/orders",
  \(event) update(orders, \(x) c(x, list(event$data$item))),
  headers = list(Authorization = paste("Bearer", Sys.getenv("API_KEY")))
)
```
