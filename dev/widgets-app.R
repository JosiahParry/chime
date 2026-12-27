# The pages dev/browser.mjs uses to test htmlwidgets.
library(chime)
library(htmltools)

chart <- function(n) {
  plotly::plot_ly(x = seq_len(n), y = seq_len(n), type = "bar", height = 200)
}
data_table <- function(n) {
  DT::datatable(head(mtcars, n), options = list(dom = "t"))
}
# A style without tiles, so that the test needs no network.
map <- function(n) {
  background <- list(
    id = "background",
    type = "background",
    paint = list("background-color" = "#cde")
  )
  mapgl::maplibre(
    style = list(
      version = 8,
      sources = structure(list(), names = character()),
      layers = list(background)
    ),
    center = c(n, 0),
    zoom = 3,
    height = 200
  )
}

# Every widget is on the page when it loads, and changes with `n`.
all <- function() {
  n <- signal(3)
  tags$main(
    tags$button(on_click = \() set(n, 5), "Change"),
    tags$div(id = "still", chart(2)),
    tags$div(id = "chart", \() chart(n())),
    tags$div(id = "table", \() data_table(n())),
    tags$div(id = "map", \() map(n()))
  )
}

# The page has no widget until somebody asks for one.
late <- function(widget) {
  shown <- signal(FALSE)
  tags$main(
    tags$button(on_click = \() set(shown, TRUE), "Show"),
    tags$div(id = "late", \() if (shown()) widget(4))
  )
}

server <- doorbell::router() |>
  doorbell::route_get("/", all) |>
  doorbell::route_get("/chart", \() late(chart)) |>
  doorbell::route_get("/table", \() late(data_table)) |>
  doorbell::route_get("/map", \() late(map)) |>
  doorbell::serve(port = 0, block = FALSE)
cat("URL:", server$url(), "\n")
while (TRUE) {
  later::run_now(1)
}
