# upload.R

Upload a CSV file, watch its progress, and see what it contains.

```r
# Upload a CSV file, watch its progress, and see what it contains.
#
#   source(system.file("examples", "upload.R", package = "chime"))
#
# chime events carry text and no files. A form sends the file to a route, and the
# route sets a signal of the page that sent it.

library(chime)
library(doorbell)
library(basecoat)
library(htmltools)

# The open pages, by a key that nobody can guess.
uploads <- new.env()

# Sends the form in the background, so that the page stays open.
script <- tags$script(HTML(
  "
  function upload(form) {
    const bar = form.querySelector('progress');
    const request = new XMLHttpRequest();
    request.upload.onprogress = (e) => { bar.value = e.loaded / e.total; };
    request.open('POST', form.action);
    request.send(new FormData(form));
  }
"
))

receive_file <- function(req) {
  result <- uploads[[req$params$key]]
  if (is.null(result)) {
    return(response("This page is gone.", status = 404L))
  }
  file <- req$body$file
  data <- tryCatch(
    read.csv(text = rawToChar(file$content)),
    error = \(cnd) NULL
  )
  set(result, list(name = file$name, data = data))
  response("Received")
}

summarize_file <- function(result) {
  if (is.null(result$data)) {
    return(bc_alert(
      title = paste("Can't read", result$name),
      variant = "destructive"
    ))
  }
  data <- result$data
  tagList(
    tags$p(result$name, " has ", nrow(data), " rows."),
    tags$table(
      class = "table",
      tags$thead(tags$tr(tags$th("Column"), tags$th("Type"))),
      tags$tbody(lapply(names(data), \(name) {
        tags$tr(tags$td(name), tags$td(class(data[[name]])[[1]]))
      }))
    )
  )
}

home <- function() {
  key <- create_session_key()
  result <- signal(NULL)
  uploads[[key]] <- result
  on_cleanup(\() rm(list = key, envir = uploads))

  tags$main(
    class = "mx-auto grid max-w-lg gap-4 p-8",
    tags$head(tags$title("Upload"), bc_deps(), script),
    tags$form(
      class = "grid gap-4",
      action = paste0("/upload/", key),
      onsubmit = "event.preventDefault(); upload(this)",
      bc_input(
        id = "file",
        label = "CSV file",
        type = "file",
        accept = ".csv",
        required = TRUE
      ),
      tags$progress(value = 0, `aria-label` = "Upload", class = "w-full"),
      bc_button("Upload", type = "submit")
    ),
    show(\() !is.null(result()), \() summarize_file(result()))
  )
}

# The largest file this app accepts is 100 MB.
options(doorbell.max_body_bytes = 100 * 1024^2)

app <- router() |>
  route_get("/", home) |>
  route_post("/upload/{key}", receive_file)

serve(app, port = 8080, block = TRUE)
```

