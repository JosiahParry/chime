# table.R

A table that SQLite filters, sorts, and splits into pages.

```r
# A table that SQLite filters, sorts, and splits into pages.
#
#   source(system.file("examples", "table.R", package = "chime"))

library(chime)
library(doorbell)
library(basecoat)
library(htmltools)

db <- DBI::dbConnect(RSQLite::SQLite(), ":memory:")
cars <- data.frame(car = rownames(mtcars), mtcars[c("mpg", "hp", "cyl")])
DBI::dbWriteTable(db, "cars", cars)

columns <- c(car = "Car", mpg = "Miles per gallon", hp = "Horsepower")
page_size <- 8

count_cars <- function(search) {
  DBI::dbGetQuery(
    db,
    "SELECT COUNT(*) AS n FROM cars WHERE car LIKE '%' || $1 || '%'",
    list(search)
  )$n
}

# `sort` is a name from `columns` and never text from the browser.
find_cars <- function(search, sort, descending, page) {
  DBI::dbGetQuery(
    db,
    paste(
      "SELECT * FROM cars WHERE car LIKE '%' || $1 || '%' ORDER BY",
      sort,
      if (descending) "DESC",
      "LIMIT $2 OFFSET $3"
    ),
    list(search, page_size, (page - 1) * page_size)
  )
}

car_table <- function() {
  search <- signal(NULL)
  sort <- signal("car")
  descending <- signal(FALSE)
  page <- signal(1)

  n <- memo(\() count_cars(search() %||% ""))
  pages <- memo(\() max(1, ceiling(n() / page_size)))
  # A search can leave fewer pages than the one on screen.
  current <- memo(\() min(page(), pages()))
  rows <- memo(\() find_cars(search() %||% "", sort(), descending(), current()))

  sort_by <- function(column) {
    set(descending, sort() == column && !descending())
    set(sort, column)
    set(page, 1)
  }

  header <- function(column) {
    tags$th(
      `aria-sort` = \() {
        if (sort() != column) {
          "none"
        } else if (descending()) {
          "descending"
        } else {
          "ascending"
        }
      },
      bc_button(
        variant = "ghost",
        on_click = \() sort_by(column),
        columns[[column]],
        \() {
          if (sort() == column) {
            if (descending()) " \u2193" else " \u2191"
          }
        }
      )
    )
  }

  view(
    tags$head(tags$title("Cars"), bc_deps()),
    tags$main(
      class = "mx-auto grid max-w-2xl gap-4 p-8",
      bc_input(
        type = "search",
        placeholder = "Search cars",
        aria_label = "Search cars",
        bind_value = debounce(search, 200)
      ),
      tags$table(
        class = "table",
        tags$thead(tags$tr(lapply(names(columns), header))),
        tags$tbody(\() {
          .mapply(
            \(car, mpg, hp, ...) {
              tags$tr(tags$td(car), tags$td(mpg), tags$td(hp))
            },
            rows(),
            NULL
          )
        })
      ),
      tags$div(
        class = "flex items-center justify-between",
        tags$p(\() paste(n(), "cars, page", current(), "of", pages())),
        tags$div(
          class = "flex gap-2",
          bc_button(
            variant = "outline",
            disabled = \() current() == 1,
            on_click = \() set(page, current() - 1),
            "Previous"
          ),
          bc_button(
            variant = "outline",
            disabled = \() current() == pages(),
            on_click = \() set(page, current() + 1),
            "Next"
          )
        )
      )
    )
  )
}

app <- router() |>
  route_get("/", car_table)

serve(app, port = 8080, block = TRUE)
```

