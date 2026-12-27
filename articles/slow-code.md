# Keep the page working during slow code

Use promises and other processes so that one visitor never holds up the rest.

One R process serves every visitor.
While it runs your code, nobody else gets an answer.
Slow code needs a promise.

## Requests to other servers

Return a promise from `resource()`, and R answers other visitors while it waits.

```r
library(chime)
library(doorbell)
library(htmltools)

read_page <- function(url) {
  httr2::request(url) |>
    httr2::req_perform_promise() |>
    promises::then(httr2::resp_body_string)
}

home <- function() {
  url <- signal("https://www.r-project.org")
  page <- resource(\() read_page(url()))

  tags$main(
    tags$input(bind_value = debounce(url, 500)),
    error_boundary(
      suspense(
        tags$p("The page has ", \() nchar(page()), " characters."),
        fallback = "Loading..."
      ),
      fallback = \(error, retry) tags$button(on_click = retry, "Try again")
    )
  )
}

router() |>
  route_get("/", home) |>
  serve()
```

`suspense()` returns to its fallback for every request.
`transition()` keeps the old content until the new content is ready.

## Slow R code

A promise alone doesn't make R code run elsewhere.
Send the code to another process with `mirai::mirai()`, which chime accepts as a promise.

```r
library(chime)
library(doorbell)
library(htmltools)

mirai::daemons(2)

fit_model <- function(formula) {
  mirai::mirai(
    {
      Sys.sleep(2)
      summary(lm(formula, mtcars))$r.squared
    },
    formula = formula
  )
}

home <- function() {
  fit <- action(\() fit_model(mpg ~ hp + wt))

  tags$main(
    tags$button(
      on_click = \() dispatch(fit),
      disabled = \() is_pending(fit),
      \() if (is_pending(fit)) "Fitting..." else "Fit"
    ),
    show(\() !is.null(fit()), \() tags$p("R squared: ", round(fit(), 2)))
  )
}

router() |>
  route_get("/", home) |>
  serve()
```

Use `resource()` for data that the page needs, and `action()` for work that starts with a click.

## A handler that waits

A route can look up something before it builds its page.
Build the page in a function inside `view()`.

```r
library(chime)
library(doorbell)
library(htmltools)

find_user <- function(id) {
  promises::promise(\(resolve, reject) {
    later::later(\() resolve(list(name = paste("User", id))), 0.5)
  })
}

profile <- function(user) {
  likes <- signal(0)
  tags$main(
    tags$h1(user$name),
    tags$button(on_click = \() set(likes, likes() + 1), "Likes: ", likes)
  )
}

router() |>
  route_get("/users/{id}", \(req) {
    find_user(req$params$id) |>
      promises::then(\(user) view(\() profile(user)))
  }) |>
  serve()
```

`profile(user)` without `view(\() ...)` also shows the page, but chime can't tell which visit it belongs to.
Its signals and effects then stay in memory until R stops.
