# counter.R

A counter in one component.

```r
# A counter in one component.
#
#   source(system.file("examples", "counter.R", package = "chime"))

library(chime)
library(doorbell)
library(htmltools)

counter <- function() {
  count <- signal(0)
  parity <- memo(\() if (count() %% 2 == 0) "even" else "odd")

  view(
    tags$head(tags$title("Counter")),
    tags$main(
      tags$h1("Counter"),
      tags$button(
        on_click = \() set(count, 0),
        disabled = \() count() == 0,
        "Reset"
      ),
      tags$button(on_click = \() update(count, \(n) n + 1), "Add one"),
      tags$p("The count is ", tags$strong(count), ", an ", parity, " number."),
      show(\() count() >= 10, tags$p("That is a lot of clicks."))
    )
  )
}

app <- router() |>
  route_get("/", counter)

serve(app, port = 8080, block = TRUE)
```

