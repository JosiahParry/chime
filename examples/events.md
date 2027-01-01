# events.R

Live orders. Open it in two windows, and order from another program too:

```r
# Live orders. Open it in two windows, and order from another program too:
#
#   curl -N localhost:8080/events
#   curl localhost:8080/orders --json '{"item": "Tea"}'
#
#   source(system.file("examples", "events.R", package = "chime"))

library(chime)
library(doorbell)
library(basecoat)
library(htmltools)

shop <- event_channel()

place_order <- function(item) {
  shop$publish(list(item = item, time = format(Sys.time(), "%H:%M:%S")))
}

# One listener for the whole app. Every page reads the same signal.
# The orders of another server have a URL: listen("https://example.com/events", ...).
orders <- signal(list())
listen(shop, \(event) {
  # Keep the last 100.
  update(orders, \(x) utils::head(c(list(event$data), x), 100))
})

order_page <- function() {
  item <- signal(NULL)
  newest <- signal(NULL)
  # One listener for this page, for what arrives while it is open.
  listen(shop, \(event) set(newest, event$data$item))

  send <- function() {
    if (isTRUE(nzchar(trimws(item())))) {
      place_order(trimws(item()))
      set(item, NULL)
    }
  }

  view(
    tags$head(tags$title("Orders"), bc_deps()),
    tags$main(
      class = "mx-auto grid max-w-lg gap-4 p-8",
      tags$h1(class = "text-2xl font-semibold", "Orders"),
      tags$form(
        class = "flex gap-2",
        on_submit = send,
        bc_input(
          bind_value = item,
          placeholder = "What would you like?",
          aria_label = "Order",
          autocomplete = "off"
        ),
        bc_button("Order", type = "submit")
      ),
      \() {
        if (!is.null(newest())) {
          tags$div(
            class = "alert",
            role = "alert",
            tags$h2(paste("New order:", newest()))
          )
        }
      },
      tags$table(
        class = "table",
        tags$thead(tags$tr(tags$th("Item"), tags$th("Time"))),
        tags$tbody(\() {
          lapply(orders(), \(order) {
            tags$tr(tags$td(order$item), tags$td(order$time))
          })
        })
      )
    )
  )
}

app <- router() |>
  route_get("/", order_page) |>
  route_get("/events", shop) |>
  route_post("/orders", \(req) {
    place_order(req$body$item)
    response(status = 204L)
  })

serve(app, port = 8080, block = TRUE)
```

