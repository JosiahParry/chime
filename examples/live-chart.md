# live-chart.R

A chart that every visitor sees change at the same time.

```r
# A chart that every visitor sees change at the same time.
#
#   source(system.file("examples", "live-chart.R", package = "chime"))

library(chime)
library(doorbell)
library(basecoat)
library(htmltools)

# One signal for all visitors, because no component creates it. A real app reads
# a sensor or a database here.
readings <- signal(rep(20, 60))

measure <- function() {
  update(readings, \(x) c(x[-1], x[60] + rnorm(1, 0, 0.4)))
  later::later(measure, 0.5)
}
measure()

line_chart <- function(values, width = 600, height = 200) {
  points <- function() {
    y <- values()
    low <- min(y) - 1
    high <- max(y) + 1
    x <- seq(0, width, length.out = length(y))
    paste0(
      round(x, 1),
      ",",
      round(height * (high - y) / (high - low), 1),
      collapse = " "
    )
  }
  tags$svg(
    viewBox = paste(0, 0, width, height),
    role = "img",
    `aria-label` = "Temperature over the last 30 seconds",
    tags$polyline(
      points = points,
      fill = "none",
      stroke = "currentColor",
      `stroke-width` = 2
    )
  )
}

monitor <- function() {
  paused <- signal(NULL)
  shown <- \() paused() %||% readings()
  toggle <- \() set(paused, if (is.null(paused())) readings())

  view(
    tags$head(tags$title("Temperature"), bc_deps()),
    tags$main(
      class = "mx-auto max-w-2xl p-8",
      bc_card(
        bc_card_header(
          "Temperature",
          tags$p(\() sprintf("%.1f \u00b0C", shown()[60]))
        ),
        bc_card_body(line_chart(shown)),
        bc_card_footer(bc_button(
          variant = "outline",
          on_click = toggle,
          \() if (is.null(paused())) "Pause" else "Continue"
        ))
      )
    )
  )
}

app <- router() |>
  route_get("/", monitor)

serve(app, port = 8080, block = TRUE)
```

