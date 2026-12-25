# A counter in one component.
#
#   source(system.file("examples", "counter.R", package = "chime"))

library(chime)
library(htmltools)

counter <- function(start = 0) {
  count <- signal(start)
  parity <- memo(\() if (count() %% 2 == 0) "even" else "odd")

  view(
    tags$button(
      on_click = \() set(count, 0),
      disabled = \() count() == 0,
      "Reset"
    ),
    tags$button(on_click = \() update(count, \(n) n + 1), "Add one"),
    tags$p("The count is ", tags$strong(count), ", an ", parity, " number."),
    show(\() count() >= 10, tags$p("That is a lot of clicks."))
  )
}

run_app(\() tags$main(tags$h1("Counter"), counter()), title = "Counter")
