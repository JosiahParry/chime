# todo.R

A todo list.

```r
# A todo list.
#
#   source(system.file("examples", "todo.R", package = "chime"))

library(chime)
library(doorbell)
library(htmltools)

styles <- tags$style(HTML(
  "
  body { font-family: system-ui, sans-serif; max-width: 32rem; margin: 2rem auto; }
  ul { list-style: none; padding: 0; }
  li { display: flex; gap: .5rem; padding: .25rem 0; }
  li span { flex: 1; }
  .done span { text-decoration: line-through; opacity: .6; }
"
))

todo_row <- function(todo, toggle, remove) {
  tags$li(
    id = paste0("todo-", todo$id),
    class = if (todo$done) "done",
    tags$input(
      type = "checkbox",
      checked = todo$done,
      `aria-label` = "Done",
      on_change = \() toggle(todo$id)
    ),
    tags$span(todo$text),
    tags$button(on_click = \() remove(todo$id), "Remove")
  )
}

todo_app <- function() {
  todos <- signal(list(
    list(id = 1, text = "Read the docs", done = TRUE),
    list(id = 2, text = "Write a component", done = FALSE)
  ))
  next_id <- 3
  draft <- signal(NULL)
  filter <- signal("all")

  add <- function() {
    if (isTRUE(nzchar(trimws(draft())))) {
      update(todos, \(x) {
        c(x, list(list(id = next_id, text = draft(), done = FALSE)))
      })
      next_id <<- next_id + 1
      set(draft, NULL)
    }
  }
  toggle <- function(id) {
    update(todos, \(x) {
      lapply(x, \(todo) {
        if (todo$id == id) {
          todo$done <- !todo$done
        }
        todo
      })
    })
  }
  remove <- function(id) {
    update(todos, \(x) Filter(\(todo) todo$id != id, x))
  }

  visible <- memo(\() {
    switch(
      filter(),
      all = todos(),
      open = Filter(\(todo) !todo$done, todos()),
      done = Filter(\(todo) todo$done, todos())
    )
  })
  n_open <- memo(\() sum(!vapply(todos(), \(todo) todo$done, NA)))

  view(
    tags$head(tags$title("Todos"), styles),
    tags$main(
      tags$h1("Todos"),
      tags$form(
        on_submit = add,
        tags$input(
          id = "draft",
          bind_value = draft,
          placeholder = "What is next?",
          `aria-label` = "New todo"
        ),
        tags$button(disabled = \() !isTRUE(nzchar(trimws(draft()))), "Add")
      ),
      tags$select(
        bind_value = filter,
        `aria-label` = "Filter",
        lapply(c("all", "open", "done"), \(x) tags$option(value = x, x))
      ),
      tags$ul(\() lapply(visible(), todo_row, toggle, remove)),
      tags$p(n_open, " open")
    )
  )
}

app <- router() |>
  route_get("/", todo_app)

serve(app, port = 8080, block = TRUE)
```

