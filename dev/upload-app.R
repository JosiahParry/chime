# The page dev/browser.mjs uses to test on_upload.
library(chime)
library(htmltools)
library(basecoat)

app <- function() {
  data <- signal(NULL)
  percent <- signal(0)
  names <- signal(character())
  tags$main(
    bc_input(
      id = "csv",
      label = "CSV file",
      type = "file",
      accept = ".csv",
      on_upload_progress = \(e) set(percent, e$percent),
      on_upload = \(e) set(data, read.csv(e$file$path)),
      on_upload_error = \(e) {
        set(names, paste(c(e$file$name, "failed", e$status), collapse = " "))
      }
    ),
    \() bc_progress(percent(), label = "Upload"),
    tags$p(id = "rows", \() paste(NROW(data()), "rows")),
    # The handler can be on an element around the input.
    tags$div(
      on_upload = \(e) set(names, sort(c(names(), e$file$name))),
      tags$input(id = "many", type = "file", multiple = NA)
    ),
    tags$p(id = "names", \() paste(names(), collapse = ", "))
  )
}

# The page has no on_upload until somebody asks for one.
late <- function() {
  size <- signal(NULL)
  tags$main(
    tags$button(on_click = \() set(size, 0), "Show"),
    \() {
      if (!is.null(size())) {
        tags$input(id = "file", type = "file", on_upload = \(e) {
          set(size, e$file$size)
        })
      }
    },
    tags$p(id = "size", size)
  )
}

server <- doorbell::router() |>
  doorbell::route_get("/", \() view(tags$head(bc_deps()), app())) |>
  doorbell::route_get("/late", late) |>
  doorbell::serve(port = 0, block = FALSE)
cat("URL:", server$url(), "\n")
while (TRUE) {
  later::run_now(1)
}
