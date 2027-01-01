# Share state between components and visitors

Choose whether a value belongs to one tab, one page, or every visitor.

Where you create a signal decides who sees it and when it ends.

| Where you create it | Who sees it | When it ends |
| --- | --- | --- |
| In a component | One browser tab | 30 seconds after the tab closes |
| In a slot | One browser tab | When the slot runs again |
| At the top level of the script | Every visitor | When R stops |

## One tab

A component runs once for each visit, so its signals belong to one tab.

```r
library(chime)
library(doorbell)
library(htmltools)

counter <- function() {
  count <- signal(0)
  tags$button(on_click = \() set(count, count() + 1), "Clicked ", count)
}

router() |>
  route_get("/", counter) |>
  serve()
```

## Every visitor

Create the signal outside every component.
A click in one browser then changes the page in all of them.

```r
library(chime)
library(doorbell)
library(htmltools)

total <- signal(0)

counter <- function() {
  tags$button(on_click = \() set(total, total() + 1), "Clicked ", total)
}

router() |>
  route_get("/", counter) |>
  serve()
```

R stops at the end of the script, and the signal with it.
Write to a database what must survive a restart.

## Components of the same page

Pass a signal as an argument to the components that need it.

```r
library(chime)
library(doorbell)
library(htmltools)

search_box <- function(query) {
  tags$input(type = "search", bind_value = query)
}

results <- function(query) {
  tags$ul(\() lapply(grep(query() %||% "", month.name, value = TRUE), tags$li))
}

home <- function() {
  query <- signal(NULL)
  tags$main(search_box(query), results(query))
}

router() |>
  route_get("/", home) |>
  serve()
```

When many components need the same value, provide it once.
Provide the signal and not its value, so that components can follow and change it.

```r
library(chime)
library(doorbell)
library(htmltools)

save_button <- function() {
  locked <- use_context("locked")
  tags$button(disabled = locked, "Save")
}

home <- function() {
  locked <- provide_context("locked", signal(FALSE))
  tags$main(
    tags$button(on_click = \() set(locked, !locked()), "Lock"),
    save_button()
  )
}

router() |>
  route_get("/", home) |>
  serve()
```

## One visitor in several tabs

Store the state of all users in one signal, by the id of the user.
Each page reads its part through a memo, so a change for Ann runs nothing on the pages of Bo.

```r
library(chime)
library(doorbell)
library(htmltools)

carts <- signal(list())

add_to_cart <- function(id, item) {
  update(carts, \(x) {
    x[[id]] <- c(x[[id]], item)
    x
  })
}

shop <- function(req) {
  id <- req$session$id
  cart <- memo(\() carts()[[id]])
  tags$main(
    tags$button(on_click = \() add_to_cart(id, "tea"), "Add tea"),
    tags$p("In your cart: ", \() length(cart()))
  )
}

# Gives each new visitor an id.
identify <- function(req) {
  if (is.null(req$session$id)) {
    redirect("/") |> set_session(id = create_session_key())
  }
}

router() |>
  add_sessions() |>
  route_get("/", shop, layers = list(identify)) |>
  serve()
```
