# slow-work.R

Slow R code that runs in another process, so the page and every other visitor keep working.

```r
# Slow R code that runs in another process, so the page and every other visitor
# keep working.
#
#   source(system.file("examples", "slow-work.R", package = "chime"))

library(chime)
library(doorbell)
library(basecoat)
library(htmltools)

mirai::daemons(2)

# Everything the code needs is an argument, because it runs in another process.
simulate <- function(n) {
  mirai::mirai(
    {
      Sys.sleep(2)
      mean(rnorm(n))
    },
    n = n
  )
}

home <- function() {
  clicks <- signal(0)
  size <- signal(1000)
  busy <- signal(FALSE)
  # Runs again when `size` changes, and ignores the older result.
  result <- resource(\() simulate(size()))

  view(
    tags$head(tags$title("Slow work"), bc_deps()),
    tags$main(
      class = "mx-auto grid max-w-md gap-4 p-8",
      bc_native_select(
        id = "size",
        label = "Random numbers",
        bind_value = size,
        tags$option("1000"),
        tags$option("100000")
      ),
      tags$div(
        style = \() if (busy()) "opacity: 0.4",
        transition(
          tags$p("The mean is ", \() signif(result(), 3), "."),
          fallback = tags$p(role = "status", bc_spinner(), " Simulating..."),
          pending = busy
        )
      ),
      bc_button(
        variant = "outline",
        on_click = \() update(clicks, \(n) n + 1),
        "Clicked ",
        clicks,
        " times"
      )
    )
  )
}

app <- router() |>
  route_get("/", home)

serve(app, port = 8080, block = TRUE)
```

