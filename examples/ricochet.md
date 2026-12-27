# ricochet.R

A live page that knows who is signed in to ricochet.

```r
# A live page that knows who is signed in to ricochet.
#
#   source(system.file("examples", "ricochet.R", package = "chime"))
#
# ricochet sends each signed-in visitor's identity in the X-Ricochet-User header,
# as a signed token. On your own computer there is no token, so you are Ada.
# https://docs.ricochet.rs/latest/user/managing-content/1b-detecting-current-user/

library(chime)
library(doorbell)
library(htmltools)

content_id <- Sys.getenv("RICOCHET_CONTENT_ID")
on_ricochet <- nzchar(content_id)

if (on_ricochet) {
  keys <- yyjsonr::read_json_conn(
    paste0(Sys.getenv("RICOCHET_URL"), "/.well-known/jwks.json"),
    arr_of_objs_to_df = FALSE
  )$keys
  public_key <- jose::read_jwk(keys[[1]])
}

# The visitor, or NULL without a valid token.
current_user <- function(req) {
  if (!on_ricochet) {
    return(list(name = "Ada", email = "ada@example.com", role = "admin"))
  }
  token <- req$header("x-ricochet-user")
  if (is.null(token)) {
    return(NULL)
  }
  # Checks the signature and that the token hasn't expired.
  claims <- tryCatch(
    jose::jwt_decode_sig(token, public_key),
    error = \(cnd) NULL
  )
  # A token for another app doesn't count.
  if (identical(claims$aud, content_id)) claims
}

signed_in_only <- function(req) {
  if (is.null(current_user(req))) {
    response("Sign in to ricochet first.", status = 401L)
  }
}

home <- function(req) {
  user <- current_user(req)
  count <- signal(0)
  tags$main(
    tags$h1("Hello, ", user$name %||% user$email %||% user$sub),
    tags$p("Your role is ", user$role, "."),
    tags$p("You clicked ", tags$strong(count), " times."),
    tags$button("Click", on_click = \() set(count, count() + 1))
  )
}

me <- function(req) current_user(req)[c("name", "email", "role")]

app <- router() |>
  route_get("/", home, layers = list(signed_in_only)) |>
  route_get("/me", me, layers = list(signed_in_only))

serve(
  app,
  host = Sys.getenv("HOST", "127.0.0.1"),
  port = as.integer(Sys.getenv("PORT", "8080")),
  block = TRUE
)
```

