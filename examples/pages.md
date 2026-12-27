# pages.R

Several pages with the same navigation, and one page for each species.

```r
# Several pages with the same navigation, and one page for each species.
#
#   source(system.file("examples", "pages.R", package = "chime"))

library(chime)
library(doorbell)
library(basecoat)
library(htmltools)

species <- levels(iris$Species)

# A signal ends with its page. This one belongs to the app, so the votes stay
# when a visitor opens another page.
votes <- signal(c(setosa = 0, versicolor = 0, virginica = 0))

layout <- function(title, ..., path = NULL) {
  link <- function(label, href) {
    bc_nav_item(label, href = href, current = identical(href, path))
  }
  # view() writes a complete page with a title and a stylesheet, even when
  # nothing in it changes.
  view(
    tags$head(tags$title(title), bc_deps()),
    bc_page_navbar(
      title = "Iris",
      href = "/",
      nav = list(link("Home", "/"), link("Votes", "/votes")),
      tags$div(
        class = "mx-auto grid max-w-2xl gap-4 p-8",
        tags$h1(class = "text-2xl font-semibold", title),
        ...
      )
    )
  )
}

home <- function() {
  layout(
    "Species",
    path = "/",
    tags$ul(lapply(species, \(name) {
      tags$li(tags$a(
        class = "underline",
        href = paste0("/species/", name),
        name
      ))
    }))
  )
}

species_page <- function(req) {
  name <- req$params$name
  if (!name %in% species) {
    abort_request(404L, "No such species.\n")
  }
  flowers <- iris[iris$Species == name, 1:4]
  measure <- signal(names(flowers)[[1]])
  vote <- function() {
    update(votes, \(x) {
      x[[name]] <- x[[name]] + 1
      x
    })
  }

  layout(
    name,
    bc_native_select(
      aria_label = "Measurement",
      bind_value = measure,
      lapply(names(flowers), \(x) tags$option(x))
    ),
    tags$p("The mean is ", \() round(mean(flowers[[measure()]]), 2), " cm."),
    bc_button(on_click = vote, "Vote (", \() votes()[[name]], ")")
  )
}

votes_page <- function() {
  layout(
    "Votes",
    path = "/votes",
    tags$ul(\() {
      lapply(names(votes()), \(name) tags$li(name, ": ", votes()[[name]]))
    })
  )
}

app <- router() |>
  route_get("/", home) |>
  route_get("/species/{name}", species_page) |>
  route_get("/votes", votes_page)

serve(app, port = 8080, block = TRUE)
```

