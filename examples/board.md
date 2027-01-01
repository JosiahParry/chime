# board.R

A task board that all visitors share. Open it in two windows.

```r
# A task board that all visitors share. Open it in two windows.
#
#   source(system.file("examples", "board.R", package = "chime"))

library(chime)
library(doorbell)
library(basecoat)
library(htmltools)

stages <- c("To do", "Doing", "Done")

# Shared, because no component creates it. The names are the ids of the tasks.
tasks <- signal(list(
  `1` = list(id = "1", text = "Buy paint", stage = 1),
  `2` = list(id = "2", text = "Paint the door", stage = 1),
  `3` = list(id = "3", text = "Measure the door", stage = 2)
))
last_id <- 3

add_task <- function(text) {
  last_id <<- last_id + 1
  id <- as.character(last_id)
  update(tasks, \(x) {
    x[[id]] <- list(id = id, text = text, stage = 1)
    x
  })
}

# Another visitor may have removed the task a moment ago.
move_task <- function(id, by) {
  update(tasks, \(x) {
    if (!is.null(x[[id]])) {
      x[[id]]$stage <- min(max(x[[id]]$stage + by, 1), length(stages))
    }
    x
  })
}

remove_task <- function(id) {
  update(tasks, \(x) {
    x[[id]] <- NULL
    x
  })
}

task_card <- function(task) {
  move <- function(label, name, by) {
    bc_button(
      variant = "outline",
      size = "sm",
      aria_label = paste(name, task$text),
      on_click = \() move_task(task$id, by),
      label
    )
  }
  tags$li(
    id = paste0("task-", task$id),
    class = "grid gap-2 rounded-md border p-4",
    tags$span(task$text),
    tags$div(
      class = "flex gap-2",
      if (task$stage > 1) move("\u2190", "Move back", -1),
      if (task$stage < length(stages)) move("\u2192", "Move on", 1),
      if (task$stage == length(stages)) {
        bc_button(
          variant = "ghost",
          size = "sm",
          on_click = \() remove_task(task$id),
          "Remove"
        )
      }
    )
  )
}

board <- function() {
  draft <- signal(NULL)
  add <- function() {
    if (isTRUE(nzchar(trimws(draft())))) {
      add_task(trimws(draft()))
      set(draft, NULL)
    }
  }

  column <- function(stage) {
    tags$section(
      class = "grid gap-2",
      style = "align-content: start",
      tags$h2(class = "font-semibold", stages[[stage]]),
      tags$ul(class = "grid gap-2", \() {
        lapply(Filter(\(task) task$stage == stage, tasks()), task_card)
      })
    )
  }

  view(
    tags$head(tags$title("Board"), bc_deps()),
    tags$main(
      class = "mx-auto grid gap-6 p-8",
      style = "max-width: 56rem",
      tags$form(
        class = "flex gap-2",
        on_submit = add,
        bc_input(
          bind_value = draft,
          placeholder = "What needs doing?",
          aria_label = "New task"
        ),
        bc_button("Add", type = "submit")
      ),
      tags$div(class = "grid grid-cols-3 gap-4", lapply(1:3, column))
    )
  )
}

app <- router() |>
  route_get("/", board)

serve(app, port = 8080, block = TRUE)
```

