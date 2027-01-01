# chime

chime builds reactive web pages in R.
Signals store state, components return views, and chime sends the browser only what changed.
The model comes from [Leptos](https://leptos.dev), and chime binds its `reactive_graph` crate.
Pages run on [doorbell](https://github.com/JosiahParry/doorbell), an HTTP and WebSocket server written in Rust.

## Installation

chime needs [Rust](https://rustup.rs) 1.88 or later.

```r
# install.packages("pak")
pak::pak("JosiahParry/chime")
```

## A counter

```r
library(chime)
library(doorbell)
library(htmltools)

counter <- function() {
  count <- signal(0)

  view(
    tags$button(on_click = \() set(count, count() + 1), "Add one"),
    tags$p(class = \() if (count() > 9) "high", "Count: ", count)
  )
}

router() |>
  route_get("/", counter) |>
  serve()
```

chime calls `counter()` once for each visitor and sends complete HTML.
A click runs `on_click` in R.
Two parts of this view read `count`: the class of the paragraph and the number in it.
chime updates those two and leaves the rest of the page alone.

## Reactive values

| Function | Use |
| --- | --- |
| `signal()` | A value you can change with `set()` or `update()`. |
| `memo()` | A value computed from others. Its readers run only when the result changes. |
| `effect()` | Code that runs when a value it read changes. |
| `resource()` | Data that chime loads through a promise. |
| `action()` | Asynchronous work that starts when you call `dispatch()`. |

Call a reactive value to read it: `count()`.
Every function that reads one follows it, so you never list dependencies.

## Slots

Put a reactive value or a function in a tag, and chime treats that position as a slot.

```r
tags$p("Total: ", \() sum(prices()))
tags$button(disabled = \() !is_valid(), "Save")
tags$input(bind_value = name)
```

Use `show()` for conditions and `lapply()` for lists.

```r
tags$ul(\() lapply(todos(), \(todo) tags$li(todo$text)))
```

In a table, put the function inside `tags$tbody()`.

## Loading data

A resource calls a function that returns a promise, and R keeps serving other visitors until it resolves.
`suspense()` shows a fallback until the data arrives.
`transition()` keeps the old content on the page while chime loads new data.

```r
forecast <- function() {
  city <- signal("Oslo")
  weather <- resource(\() get_weather(city()))

  view(
    tags$input(bind_value = debounce(city, 300)),
    transition(
      tags$p(\() weather()$summary),
      fallback = "Loading..."
    )
  )
}
```

Here `get_weather()` returns a promise from an asynchronous HTTP request.
chime does not move R code to another process, so slow R code still stops every visitor.

Put an `error_boundary()` around a part of the page that can fail.

## Pages and routes

A page is a doorbell handler that returns HTML.
If the HTML contains a signal, a function or an event handler, chime keeps the page connected to R.
Return a `view()` from a page where nothing changes, because plain tags lose their title and stylesheets.

```r
doorbell::router() |>
  doorbell::route_get("/health", "ok") |>
  doorbell::route_get("/", counter) |>
  doorbell::route_get("/users/{id}", \(req) user_page(req$params$id)) |>
  doorbell::serve(port = 8080)
```

## Examples

| Example | Shows |
| --- | --- |
| `counter.R` | A signal, a memo, and a condition |
| `todo.R` | A list that visitors add to, filter, and change |
| `form.R` | A form with a message for each field, and a slow save |
| `table.R` | Search, sorting, and pages on SQLite |
| `live-chart.R` | An SVG chart that all visitors see change |
| `board.R` | A task board that all visitors share |
| `chat.R` | A chat room that knows who is there |
| `dashboard.R` | Loading states, retries, and refetching |
| `slow-work.R` | Slow R code in another process, with mirai |
| `upload.R` | A file upload with progress |
| `pages.R` | Several pages with the same navigation |
| `theme.R` | A light and a dark theme, through context |
| `sign-in.R` | Passwords, sessions, and signing out in every tab |
| `ricochet.R` | The signed-in user on ricochet |
| `basecoat.R` | Components from basecoat |

Most of them use [basecoat](https://github.com/ricochet-rs/basecoat) for their styles.
Some need other packages too:

```r
install.packages(c("DBI", "RSQLite", "jose", "mirai", "sodium"))
pak::pak("ricochet-rs/basecoat")
```

```r
source(system.file("examples", "todo.R", package = "chime"))
```

## Guides

- [Share state between components and visitors](https://josiahparry.github.io/chime/articles/state.html)
- [Update pages when something happens](https://josiahparry.github.io/chime/articles/events.html)
- [Keep the page working during slow code](https://josiahparry.github.io/chime/articles/slow-code.html)

## Limits

- One R process stores the signals.
  Behind a load balancer, send each visitor to the same process.
- R renders one page at a time.
  Use promises for anything that waits, such as a request to another server.
- An app needs JavaScript in the browser.
  Without it, visitors see the first HTML and cannot interact with it.
- A page checks the user when it opens and when it reconnects.
  Call `reload_pages()` when a user signs out, as `?chime` shows.
