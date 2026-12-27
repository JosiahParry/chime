---
name: chime
description: Build reactive web pages in R with the chime package. Use when code calls library(chime), or when someone wants a Leptos-style or Solid-style UI in R with signals, memos, effects, resources, suspense, and components that return views.
---

# Build apps with chime

chime renders pages in R and sends the browser patches over a WebSocket.
A component is a function that returns a view.
chime runs it once, and later runs only its slots.

```r
library(chime)
library(doorbell)
library(htmltools)

counter <- function() {
  count <- signal(0)
  view(
    tags$button(on_click = \() set(count, count() + 1), "Add one"),
    tags$p("Count: ", count)
  )
}

router() |>
  route_get("/", counter) |>
  serve()
```

## Rules

1. Read a reactive value by calling it: `count()`.
   Write it with `set(count, 1)` or `update(count, \(n) n + 1)`.
2. Wrap every read in the markup in a function: `\() count() * 2`.
   A bare `count() * 2` runs once and never changes.
   A reactive value on its own (`count`) is a slot too.
3. Create signals, memos, and resources in the component body.
   A slot that creates them starts over on each run.
4. Compute with `memo()`.
   Use `effect()` only for work outside the graph, such as files and logs.
   Do not set a signal in an effect when a memo can compute it.
5. Write lists with `lapply()` in a slot, and give each row an `id` when it contains an input.
6. Load data in `resource()` or `action()`, with a function that returns a promise.
   chime does not move R code to another process.
   A slow handler stops every visitor.
7. Never pass user input to `htmltools::HTML()`.

## Markup

```r
tags$div(class = \() if (active()) "active")        # attribute slot, NULL removes it
tags$button(disabled = \() !is_valid(), "Save")      # TRUE adds it, FALSE removes it
tags$input(bind_value = name)                        # two-way, text or number
tags$input(type = "checkbox", bind_checked = agreed)
tags$select(bind_value = plan, tags$option("free"), tags$option("team"))
```

`bind_value` returns a number when the signal contains a number.
Text that is not a number becomes `NA`.

## Events

Name an attribute `on_` and the event.
The function takes no argument or one, a list with `type`, `value`, `checked`, `key`, `form`, `data`, and the modifier keys.

```r
tags$form(on_submit = \(event) save(event$form$email), tags$input(name = "email"))
tags$input(on_keydown = \(event) if (event$key == "Enter") search())
tags$input(on_input = debounce(\(event) set(query, event$value), 300))
tags$a(href = "#", on_click = prevent_default(\() open()))
```

`on_submit` always prevents the page load.
Check event values on the server, because a browser can send anything.
The signals of a handler change in one batch.
On an input with `bind_value`, other handlers read the new value of the signal.
Write `on_click`, not `onclick`.
`on_focus`, `on_blur`, and `on_mouseenter` ignore the elements inside this one.
Use `on_focusin`, `on_focusout`, and `on_mouseover` for those.

## Conditions and lists

```r
show(\() count() > 5, tags$p("Many"), fallback = tags$p("Few"))

tags$ul(\() lapply(todos(), \(todo) tags$li(todo$text)))
```

- Pass `show()` a function as content when it needs the condition: `\() tags$p(user()$name)`.
- In a table, write `tags$tbody(\() lapply(...))`.
  Browsers move rows that are directly in `tags$table()`, so chime rejects them.
- A change to the list builds every row again, so keep signals that must survive outside the rows.

## Data

```r
users <- resource(\() read_users(team()))

suspense(
  tags$ul(\() lapply(users(), \(user) tags$li(user$name))),
  fallback = "Loading..."
)
```

- `resource()` follows only what `fetch` reads before it returns.
  Read signals before the first `promises::then()`.
  Call `on_cleanup()` in `fetch` to stop older work.
- Reading `users()` before the value arrives stops the slot.
  Do not test for `NULL`.
- Read a resource inside a slot.
  Before the value arrives, a read in the component body is an error, and the visitor gets a 500 response.
- `transition()` keeps old content while chime loads new data.
  Its `pending` signal is `TRUE` in the meantime.
- `refetch(users)` loads again.
  `set(users, value)` replaces the value until the next fetch.

```r
save <- action(\(name) write_user(name))

tags$button(on_click = \() dispatch(save, name()), disabled = \() is_pending(save), "Save")
show(\() !is.null(get_error(save)), \() tags$p(conditionMessage(get_error(save))))
```

Wrap parts that can fail.

```r
error_boundary(
  \() user_table(),
  fallback = \(error, retry) tags$button(on_click = retry, "Try again")
)
```

## Shared state

- A signal in a component belongs to one browser tab.
- A signal at the top level of the script belongs to all visitors.
- `provide_context("theme", signal("dark"))` passes a value to everything that runs later in the same page or slot.
  `use_context("theme")` reads it in the body of a component.
- An environment or R6 object that changes in place notifies nobody.
  Use `signal(x, equal = \(old, new) FALSE)`.
- `on_cleanup()` runs code when the component, slot, or effect ends.

## Serve

```r
doorbell::router() |>
  doorbell::route_get("/", home) |>
  doorbell::route_get("/users/{id}", \(req) user_page(req$params$id)) |>
  doorbell::serve(port = 8080)
```

A page is a handler that returns tags or a `view()`. It is live if they contain a signal, a function or an `on_` handler.
Load chime before `serve()`.
Return a `view()` when nothing on the page is live.
Plain tags then lose their `tags$head()`, so the title and the stylesheets are missing.
Set the title with `tags$head(tags$title("Home"))` anywhere in the page.
The handler runs once per visit and can name `req`, the request, and `state`, the values from `doorbell::add_state()`. Path parameters are in `req$params` and the query in `req$query`.
`serve()` rejects other arguments that have no default.

A handler can wait for a promise.
Build the page in a function inside `view()`, or its signals never end:

```r
\(req) promises::then(find_user(req), \(user) view(\() profile(user)))
```

A signal ends with its page.
Create what must stay on the next page at the top level, or store it in the session.

Events carry text and no files.
Send a file to a `route_post()`, and set a signal of the page from there, as `upload.R` does.

## Slow code

```r
mirai::daemons(2)
result <- resource(\() mirai::mirai(simulate(n), simulate = simulate, n = n()))
```

`mirai::mirai()` runs in another process, so pass everything it needs as an argument.

## Sign-in

```r
library(doorbell)

members_only <- function(req) {
  if (is.null(find_user(req$session$user_id))) redirect("/sign-in")
}

home <- function(req) {
  user <- provide_context("user", find_user(req$session$user_id))
  view(user_menu(), tags$h1("Hello, ", user$name))
}

router() |>
  add_sessions(Sys.getenv("SESSION_KEY")) |>
  route_get("/sign-in", sign_in_page) |>
  route_post("/sign-in", sign_in) |>
  route_get("/", home, layers = list(members_only))
```

- `layers` guard the page and its WebSocket.
- `use_context("user")` reads what the handler provided in any component, and finds the values from `add_state()` too.
- A page keeps the values it loaded with. Call `reload_pages()` when a user signs out or loses a right.
- Sign in and out with a form and a `doorbell::route_post()`, because only a response can set a cookie.
- `reload_pages(\(user) identical(user$id, id))` reloads the open pages of one user.
- `system.file("examples", "sign-in.R", package = "chime")` is a complete app.

## Examples

Read the closest one before you write an app: `system.file("examples", package = "chime")`.

| Task | File |
| --- | --- |
| Validate a form | `form.R` |
| Search, sort, and page through a database table | `table.R` |
| Chart that changes | `live-chart.R` |
| State that all visitors share | `board.R`, `chat.R` |
| Loading states and retries | `dashboard.R` |
| Slow R code | `slow-work.R` |
| Upload a file | `upload.R` |
| Several pages | `pages.R` |
| Themes and context | `theme.R` |
| Sign in and out | `sign-in.R` |

## Test

```r
test_that("the counter starts at its value", {
  expect_match(render_html(counter(3)), "Count: 3")
})

test_that("a total follows the prices", {
  prices <- signal(c(1, 2))
  root <- create_root(\() memo(\() sum(prices())))
  set(prices, c(1, 2, 3))
  expect_equal(root@value(), 6)
  dispose(root)
})
```

## Mistakes

| Symptom | Cause |
| --- | --- |
| "A view cannot show a promise" | A slot returns a promise. Load it in `resource()`, and read that in the slot. |
| The page has no title or styles | Nothing on it is live. Return a `view()`. |
| Memory grows with each visit | A handler builds its page in `promises::then()`. Return `view(\() page())` from there. |
| The page never updates | A read outside a function: `tags$p(paste(count()))`. Write `\() paste(count())`. |
| An input loses its text | Its component runs inside a slot that reads the input's own signal. Move the input out of the slot. |
| `suspense()` never leaves its fallback | A slot creates the resource. Create it in the component body. |
| "An effect keeps changing a value it reads" | An effect sets a signal it follows. Use `memo()`, or read with `peek()`. |
| "This value was disposed of" | Code kept a signal from a page, slot, or effect that ended. |
