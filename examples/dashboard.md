# dashboard.R

Two slow answers that load after the page.

```r
# Two slow answers that load after the page.
#
#   source(system.file("examples", "dashboard.R", package = "chime"))

library(chime)
library(doorbell)
library(htmltools)

styles <- tags$style(HTML(
  "
  body { font-family: system-ui, sans-serif; max-width: 40rem; margin: 2rem auto; }
  .busy { opacity: .4; transition: opacity .2s; }
  td, th { padding: .25rem 1rem .25rem 0; text-align: left; }
"
))

# Stands in for an asynchronous request. R serves other pages while it waits.
answer_later <- function(seconds, value) {
  promises::promise(\(resolve, reject) {
    later::later(\() resolve(value), seconds)
  })
}

load_summary <- function(species) {
  rows <- iris[iris$Species == species, 1:4]
  answer_later(
    1,
    data.frame(measure = names(rows), mean = round(colMeans(rows), 2))
  )
}

load_total <- function() answer_later(2, nrow(iris))

summary_table <- function(data) {
  tags$table(
    tags$thead(tags$tr(tags$th("Measure"), tags$th("Mean"))),
    tags$tbody(\() {
      Map(
        \(measure, mean) tags$tr(tags$td(measure), tags$td(mean)),
        data()$measure,
        data()$mean
      )
    })
  )
}

dashboard <- function() {
  species <- signal("setosa")
  busy <- signal(FALSE)
  summary <- resource(\() load_summary(species()))
  total <- resource(load_total)

  view(
    tags$head(tags$title("Iris"), styles),
    tags$main(
      tags$h1("Iris"),
      tags$select(
        bind_value = species,
        `aria-label` = "Species",
        lapply(levels(iris$Species), \(x) tags$option(value = x, x))
      ),
      tags$button(on_click = \() refetch(total), "Count again"),

      # Keeps the old table, dimmed, while the next one loads.
      tags$div(
        class = \() if (busy()) "busy",
        error_boundary(
          transition(
            summary_table(summary),
            fallback = tags$p("Loading the summary..."),
            pending = busy
          ),
          fallback = \(error, retry) {
            tags$p(
              "The query failed. ",
              tags$button(on_click = retry, "Try again")
            )
          }
        )
      ),

      # Shows the fallback on every load.
      suspense(
        tags$p("The table has ", total, " rows."),
        fallback = tags$p("Counting rows...")
      )
    )
  )
}

app <- router() |>
  route_get("/", dashboard)

serve(app, port = 8080, block = TRUE)
```

