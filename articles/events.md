# Update pages when something happens

Publish an event once, and change every open page.

Use an event channel when something happens that open pages should show, such as a new order or an alert.
Publish the event once, and call `listen()` where you want to react to it.

```r
library(chime)
library(doorbell)
library(htmltools)

orders <- event_channel()

shop <- function() {
  item <- signal(NULL)
  newest <- signal("nothing yet")
  listen(orders, \(event) set(newest, event$data$item))

  send <- function() {
    orders$publish(list(item = item()))
    set(item, NULL)
  }

  tags$form(
    on_submit = send,
    tags$input(bind_value = item),
    tags$button("Order"),
    tags$p("Newest order: ", newest)
  )
}

router() |>
  route_get("/", shop) |>
  serve(port = 8080)
```

Open the page in two windows and order something in one.
You see the order in both.

Publish from a handler such as `on_submit`.
The body of a component runs once for each visit, so a `publish()` there would send an event whenever somebody opens the page.

## Every page or one page

Where you call `listen()` decides how long it runs.

| Where you call it | How often it runs | When it stops |
| --- | --- | --- |
| At the top level of the script | Once for the app | When R stops |
| In a component | Once for each open page | When the page closes |

Clients of a channel get only what you publish after they connect.
To show earlier events too, listen at the top level and store them in a signal that every page reads:

```r
history <- signal(list())
listen(orders, \(event) update(history, \(x) c(x, list(event$data))))

order_list <- function() {
  tags$ul(\() lapply(history(), \(order) tags$li(order$item)))
}
```

## Events from work in the background

Publish from anywhere in the same R process.
This loop publishes an event every second while R answers requests:

```r
watch_orders <- coro::async(function() {
  n <- 0
  repeat {
    n <- n + 1
    orders$publish(list(item = paste("tea", n)))
    await(coro::async_sleep(1))
  }
})

watch_orders()
```

## Events from another server

Pass a URL instead of a channel:

```r
listen(
  "https://api.example.com/orders",
  \(event) update(history, \(x) c(x, list(event$data))),
  headers = list(Authorization = paste("Bearer", Sys.getenv("API_KEY")))
)
```

Call this at the top level, so that the whole app shares one connection.
If the connection ends, doorbell connects again.

Within one R process, always pass the channel.
You need a route for it only if other programs should read the events too:

```r
router() |>
  route_get("/", shop) |>
  route_get("/orders", orders) |>
  serve(port = 8080)
```
