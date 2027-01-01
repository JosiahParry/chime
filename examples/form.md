# form.R

A form that checks each field, and saves without blocking R.

```r
# A form that checks each field, and saves without blocking R.
#
#   source(system.file("examples", "form.R", package = "chime"))

library(chime)
library(doorbell)
library(basecoat)
library(htmltools)

# One message for each wrong field, by name.
find_errors <- function(name, email, guests) {
  as.list(c(
    name = if (!isTRUE(nzchar(trimws(name)))) "Enter your name.",
    email = if (!isTRUE(grepl("^\\S+@\\S+\\.\\S+$", email))) {
      "Enter an email address."
    },
    guests = if (is.na(guests) || !guests %in% 1:8) "Bring 1 to 8 guests."
  ))
}

# Stands in for a slow request to another server.
save_booking <- function(booking) {
  promises::promise(\(resolve, reject) {
    later::later(\() resolve(booking), 1)
  })
}

# Shows the error of a field once the visitor has left it.
text_field <- function(id, label, value, errors, ...) {
  visited <- signal(FALSE)
  error <- \() if (visited()) errors()[[id]]
  tags$div(
    class = "field",
    tags$label(`for` = id, label),
    bc_input(
      id = id,
      bind_value = value,
      on_blur = \() set(visited, TRUE),
      `aria-invalid` = \() !is.null(error()),
      `aria-describedby` = paste0(id, "-error"),
      ...
    ),
    tags$p(
      id = paste0(id, "-error"),
      class = "text-destructive text-sm",
      error
    )
  )
}

booking_form <- function() {
  name <- signal(NULL)
  email <- signal(NULL)
  guests <- signal(2)
  errors <- memo(\() find_errors(name(), email(), guests()))
  save <- action(save_booking)

  # The browser can send anything, so check again before saving.
  submit <- function() {
    if (length(errors()) == 0) {
      dispatch(save, list(name = name(), guests = guests()))
    }
  }

  view(
    tags$head(tags$title("Book a table"), bc_deps()),
    tags$main(
      class = "mx-auto max-w-md p-8",
      bc_card(
        bc_card_header("Book a table"),
        bc_card_body(tags$form(
          class = "grid gap-4",
          novalidate = NA,
          on_submit = submit,
          text_field("name", "Name", name, errors),
          text_field("email", "Email", email, errors, type = "email"),
          text_field("guests", "Guests", guests, errors, type = "number"),
          bc_button(
            type = "submit",
            disabled = \() length(errors()) > 0 || is_pending(save),
            \() if (is_pending(save)) "Saving..." else "Book"
          )
        )),
        bc_card_footer(show(
          \() !is.null(save()),
          \() {
            tags$p(
              role = "status",
              paste0("Booked for ", save()$name, " and ", save()$guests, ".")
            )
          }
        ))
      )
    )
  )
}

app <- router() |>
  route_get("/", booking_form)

serve(app, port = 8080, block = TRUE)
```

