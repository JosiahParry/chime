# chat.R

A chat room. Open it in two windows.

```r
# A chat room. Open it in two windows.
#
#   source(system.file("examples", "chat.R", package = "chime"))

library(chime)
library(doorbell)
library(basecoat)
library(htmltools)

# Shared by all visitors, because no component creates them.
messages <- signal(list())
people <- signal(character())

post <- function(name, text) {
  message <- list(name = name, text = text, time = format(Sys.time(), "%H:%M"))
  # Keep the last 100.
  update(messages, \(x) utils::tail(c(x, list(message)), 100))
}

join_form <- function(name) {
  draft <- signal(NULL)
  tags$form(
    class = "flex gap-2",
    on_submit = \() {
      if (isTRUE(nzchar(trimws(draft())))) set(name, trimws(draft()))
    },
    bc_input(
      bind_value = draft,
      placeholder = "Your name",
      aria_label = "Your name",
      autofocus = NA
    ),
    bc_button("Join", type = "submit")
  )
}

room <- function(name) {
  update(people, \(x) c(x, name))
  # Runs when the visitor has been away for 30 seconds.
  on_cleanup(\() update(people, \(x) x[-match(name, x)]))

  draft <- signal(NULL)
  send <- function() {
    if (isTRUE(nzchar(trimws(draft())))) {
      post(name, draft())
      set(draft, NULL)
    }
  }

  tagList(
    tags$p(
      class = "text-muted-foreground text-sm",
      \() paste("Here now:", paste(people(), collapse = ", "))
    ),
    # The newest message comes first, and the CSS turns the list around. The
    # browser then stays at the bottom when a message arrives.
    tags$ol(
      class = "flex h-96 gap-2 overflow-y-auto rounded-md border p-4",
      style = "flex-direction: column-reverse",
      \() {
        lapply(rev(messages()), \(message) {
          tags$li(
            tags$strong(message$name, " "),
            tags$span(class = "text-muted-foreground text-sm", message$time),
            tags$p(message$text)
          )
        })
      }
    ),
    tags$form(
      class = "flex gap-2",
      on_submit = send,
      bc_input(
        bind_value = draft,
        placeholder = "Write a message",
        aria_label = "Message",
        autocomplete = "off"
      ),
      bc_button("Send", type = "submit")
    )
  )
}

chat <- function() {
  name <- signal(NULL)
  view(
    tags$head(tags$title("Chat"), bc_deps()),
    tags$main(
      class = "mx-auto grid max-w-lg gap-4 p-8",
      tags$h1(class = "text-2xl font-semibold", "Chat"),
      \() if (is.null(name())) join_form(name) else room(name())
    )
  )
}

app <- router() |>
  route_get("/", chat)

serve(app, port = 8080, block = TRUE)
```

