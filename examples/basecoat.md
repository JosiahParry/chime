# basecoat.R

A sign-up form with components from basecoat.

```r
# A sign-up form with components from basecoat.
#
#   source(system.file("examples", "basecoat.R", package = "chime"))

library(chime)
library(doorbell)
library(basecoat)
library(htmltools)

sign_up <- function() {
  name <- signal(NULL)
  plan <- signal("free")
  members <- signal(list())
  is_valid <- memo(\() isTRUE(nchar(trimws(name())) >= 2))

  join <- function() {
    if (is_valid()) {
      update(members, \(x) {
        c(x, list(list(id = length(x) + 1, name = name(), plan = plan())))
      })
      set(name, NULL)
    }
  }

  view(
    tags$head(tags$title("Join"), bc_deps()),
    tags$main(
      style = "max-width: 28rem; margin: 3rem auto; display: grid; gap: 1rem",
      bc_card(
        bc_card_header(tags$h2("Join"), tags$p("Two letters are enough.")),
        bc_card_body(tags$form(
          id = "join",
          on_submit = join,
          style = "display: grid; gap: 1rem",
          tags$input(
            class = "input",
            type = "text",
            placeholder = "Name",
            `aria-label` = "Name",
            bind_value = name
          ),
          tags$select(
            class = "select",
            `aria-label` = "Plan",
            bind_value = plan,
            tags$option("free"),
            tags$option("team")
          )
        )),
        bc_card_footer(
          bc_button("Join", type = "submit", form = "join", disabled = \() {
            !is_valid()
          })
        )
      ),
      show(
        \() length(members()) > 0,
        bc_card(bc_card_body(\() {
          lapply(members(), \(m) tags$p(m$name, " ", bc_badge(m$plan)))
        }))
      )
    )
  )
}

app <- router() |>
  route_get("/", sign_up)

serve(app, port = 8080, block = TRUE)
```

