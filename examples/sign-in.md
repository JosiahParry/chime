# sign-in.R

Members see a shared notice board, and admins can clear it.

```r
# Members see a shared notice board, and admins can clear it.
#
#   source(system.file("examples", "sign-in.R", package = "chime"))
#
# Sign in as ann@example.com (an admin) or bo@example.com. Both use the password
# "tulip".

library(chime)
library(doorbell)
library(htmltools)

# A real app reads these from a database.
password <- sodium::password_store("tulip")
users <- list(
  ann = list(id = "ann", name = "Ann", admin = TRUE, password = password),
  bo = list(id = "bo", name = "Bo", admin = FALSE, password = password)
)
notices <- signal(list())

current_user <- function(req) {
  id <- req$session$user_id
  if (!is.null(id)) users[[id]]
}

members_only <- function(req) {
  if (is.null(current_user(req))) redirect("/sign-in")
}

sign_in <- function(req) {
  body <- req$body
  id <- sub("@example\\.com$", "", paste(body$email))
  user <- if (id %in% names(users)) users[[id]]
  if (
    is.null(user) ||
      !sodium::password_verify(user$password, paste(body$password))
  ) {
    return(redirect("/sign-in?wrong=1"))
  }
  redirect("/") |> set_session(user_id = user$id)
}

sign_out <- function(req) {
  id <- req$session$user_id
  reload_pages(\(user) identical(user$id, id))
  redirect("/sign-in") |> clear_session()
}

sign_in_page <- function(req) {
  tags$form(
    tags$head(tags$title("Sign in")),
    method = "post",
    if (!is.null(req$query$wrong)) {
      tags$p(role = "alert", "Wrong email or password.")
    },
    tags$label("Email", tags$input(name = "email", type = "email")),
    tags$label("Password", tags$input(name = "password", type = "password")),
    tags$button("Sign in")
  )
}

user_menu <- function() {
  user <- use_context("user")
  tags$form(
    method = "post",
    action = "/sign-out",
    tags$span("Signed in as ", user$name),
    tags$button("Sign out")
  )
}

board <- function(req) {
  user <- provide_context("user", current_user(req))
  draft <- signal(NULL)
  post <- function() {
    update(notices, \(all) c(all, list(paste0(user$name, ": ", draft()))))
    set(draft, NULL)
  }

  view(
    tags$head(tags$title("Notices")),
    user_menu(),
    tags$ul(\() lapply(notices(), tags$li)),
    tags$form(
      on_submit = post,
      tags$input(`aria-label` = "Notice", bind_value = draft),
      tags$button("Post")
    ),
    show(
      \() isTRUE(user$admin),
      \() {
        tags$button(id = "clear", on_click = \() set(notices, list()), "Clear")
      }
    )
  )
}

app <- router() |>
  add_sessions() |>
  route_get("/sign-in", sign_in_page) |>
  route_post("/sign-in", sign_in) |>
  route_post("/sign-out", sign_out) |>
  route_get("/", board, layers = list(members_only))

serve(app, port = 8080, block = TRUE)
```

