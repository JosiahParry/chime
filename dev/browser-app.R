# The page dev/browser.mjs uses for cases the examples do not cover.
library(chime)
library(htmltools)

app <- function() {
  text <- signal("")
  tick <- signal(1)
  rows <- signal(1:5)
  circles <- signal(1)
  log <- signal(character())
  query <- signal("")
  found <- signal("")
  searches <- 0
  keys <- signal(0)
  entered <- signal(0)
  data <- signal("")
  posted <- signal("")
  round <- signal(0)
  plan <- signal("b")
  plans <- signal(character())
  shout <- signal("")
  step <- signal(1)
  describe <- signal("first")
  # R answers slower than the user types.
  effect(\() {
    text <- shout()
    if (text != toupper(text)) {
      Sys.sleep(0.15)
      set(shout, toupper(text))
    }
  })

  tags$main(
    tags$button(id = "rerender", on_click = \() set(tick, tick() + 1), "Again"),
    \() {
      tags$div(
        tags$p(id = "runs", tick()),
        tags$input(id = "inside", bind_value = text)
      )
    },
    tags$p(id = "echo", text),

    tags$button(
      id = "reverse",
      on_click = \() set(rows, rev(rows())),
      "Reverse"
    ),
    tags$button(
      id = "shuffle",
      on_click = \() set(rows, sample(9, sample(0:9, 1))),
      "Shuffle"
    ),
    tags$p(id = "order", \() paste(rows(), collapse = "")),
    tags$table(tags$tbody(\() {
      lapply(rows(), \(row) {
        tags$tr(id = paste0("row-", row), tags$td(row), tags$td(tags$input()))
      })
    })),

    tags$button(
      id = "grow",
      on_click = \() set(circles, circles() + 1),
      "Grow"
    ),
    tags$svg(width = 100, height = 20, \() {
      lapply(seq_len(circles()), \(i) tags$circle(cx = i * 15, cy = 10, r = 5))
    }),

    tags$div(
      on_click = \() update(log, \(x) c(x, "outer")),
      tags$button(
        id = "stopped",
        on_click = stop_propagation(\() update(log, \(x) c(x, "inner"))),
        "Stop"
      )
    ),
    tags$a(
      id = "link",
      href = "/elsewhere",
      on_click = prevent_default(\() update(log, \(x) c(x, "link"))),
      "Link"
    ),
    tags$p(id = "log", log),

    tags$input(
      id = "search",
      on_input = debounce(
        \(event) {
          searches <<- searches + 1
          set(query, event$value)
        },
        2000
      ),
      on_keydown = \(event) if (event$key == "Enter") set(found, query())
    ),
    tags$head(tags$meta(name = "description", content = describe)),
    tags$button(
      id = "describe",
      on_click = \() set(describe, "second"),
      "Describe"
    ),
    \() if (describe() == "second") tags$head(tags$style("#late{color:red}")),

    tags$input(
      id = "typed",
      on_keydown = debounce(\() update(keys, \(n) n + 1), 200)
    ),
    tags$p(id = "keys", keys),

    tags$div(
      id = "around",
      on_mouseenter = \() update(entered, \(n) n + 1),
      tags$button(id = "left", "Left"),
      tags$button(id = "right", "Right")
    ),
    tags$p(id = "entered", entered),

    tags$button(
      id = "data",
      `data-choice` = "a",
      `data-ch-x` = "b",
      on_click = \(event) set(data, paste(names(event$data), collapse = " ")),
      "Data"
    ),
    tags$p(id = "names", data),

    \() {
      round()
      tags$form(
        id = "clash",
        on_submit = \(event) set(posted, event$form$dataset),
        tags$input(type = "hidden", name = "id", value = round()),
        lapply(
          c("dataset", "attributes", "childNodes", "getAttribute", "nodeType"),
          \(name) tags$input(name = name, id = paste0("clash-", name))
        ),
        tags$button("Post")
      )
    },
    tags$button(
      id = "round",
      on_click = \() set(round, round() + 1),
      "Round"
    ),
    tags$p(id = "posted", posted),

    tags$select(
      id = "plan",
      bind_value = plan,
      \() lapply(plans(), tags$option)
    ),
    tags$button(
      id = "plans",
      on_click = \() set(plans, c("a", "b", "c", plans())),
      "Plans"
    ),

    tags$input(id = "shout", bind_value = shout),

    # Each step is another component with its own signals.
    \() {
      if (step() == 1) {
        first <- signal("")
        tags$form(
          class = "steps",
          on_submit = \() set(step, 2),
          tags$input(bind_value = first),
          tags$input(type = "checkbox", bind_checked = signal(FALSE)),
          tags$textarea(bind_value = signal(""))
        )
      } else {
        second <- signal("")
        tags$form(
          class = "steps",
          tags$input(bind_value = second),
          tags$input(type = "checkbox", bind_checked = signal(FALSE)),
          tags$textarea(bind_value = signal("")),
          tags$p(id = "second", "Second: ", second)
        )
      }
    },

    tags$p(id = "found", found),
    tags$p(id = "searches", \() {
      found()
      searches
    })
  )
}

# The parser ends the <p> at the <ul>, so chime loses the end of the slot.
split <- function() {
  n <- signal(1)
  tags$div(
    tags$p(\() tags$ul(tags$li(n()))),
    tags$button(on_click = \() set(n, n() + 1), "Add")
  )
}

# Its patch is larger than the limit before the browser connects.
large <- function() {
  text <- resource(\() promises::promise_resolve(strrep("x", 1200000)))
  suspense(tags$p(id = "large", text), fallback = "Loading")
}

server <- doorbell::router() |>
  doorbell::route_get("/", app) |>
  doorbell::route_get("/split", split) |>
  doorbell::route_get("/large", large) |>
  doorbell::serve(port = 0, block = FALSE)
cat("URL:", server$url(), "\n")
while (TRUE) {
  later::run_now(1)
}
