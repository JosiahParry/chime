library(chime)
library(htmltools)

app <- function() {
  cylinders <- signal(4)
  cars <- memo(\() mtcars[mtcars$cyl == cylinders(), c("mpg", "hp", "wt")])

  tags$main(
    tags$h1("Cars"),
    tags$label(
      "Cylinders",
      tags$select(
        bind_value = cylinders,
        lapply(c(4, 6, 8), \(n) tags$option(n))
      )
    ),
    tags$p(id = "count", \() paste(nrow(cars()), "cars")),
    tags$table(
      tags$thead(tags$tr(lapply(c("mpg", "hp", "wt"), tags$th))),
      tags$tbody(\() {
        lapply(seq_len(nrow(cars())), \(i) {
          tags$tr(lapply(cars()[i, ], tags$td))
        })
      })
    )
  )
}

doorbell::router() |>
  doorbell::route_get("/", app) |>
  doorbell::serve(port = 8461, block = TRUE)
