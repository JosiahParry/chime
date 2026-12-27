# theme.R

A theme that any component can read or change.

```r
# A theme that any component can read or change.
#
#   source(system.file("examples", "theme.R", package = "chime"))

library(chime)
library(doorbell)
library(htmltools)

# The CSS function light-dark() returns one of two colors, and `color-scheme`
# decides which one.
styles <- tags$style(HTML(
  "
  body { margin: 0; font-family: system-ui, sans-serif; }
  .app {
    min-height: 100vh;
    padding: 2rem;
    box-sizing: border-box;
    color: light-dark(#222, #eee);
    background: light-dark(#fff, #1b1b1f);
  }
"
))

theme_select <- function() {
  tags$label(
    "Theme ",
    tags$select(
      bind_value = use_context("theme"),
      tags$option(value = "light dark", "Same as the computer"),
      tags$option(value = "light", "Light"),
      tags$option(value = "dark", "Dark")
    )
  )
}

home <- function() {
  # Provide the signal and not its value, so that components can change it.
  theme <- provide_context("theme", signal("light dark"))
  view(
    tags$head(tags$title("Theme"), styles),
    tags$div(
      class = "app",
      style = \() paste("color-scheme:", theme()),
      tags$h1("Settings"),
      theme_select()
    )
  )
}

app <- router() |>
  route_get("/", home)

serve(app, port = 8080, block = TRUE)
```

