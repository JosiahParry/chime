# chime: Reactive User Interfaces from the Server

Builds web pages from signals, memos, effects, and resources. A component is a function that returns a view, and a function inside a view is a slot. When a value changes, 'chime' renders the slots that read it and sends each browser the difference over a WebSocket. Binds the 'reactive_graph' crate from the 'Leptos' framework and serves pages with 'doorbell'.

## Details

Return tags or a [`view()`](view.md) from a [`doorbell::route_get()`](https://rdrr.io/pkg/doorbell/man/route.html) handler. If they
contain a signal, a function or an event handler, chime keeps the page
connected to R. Other tags become plain HTML.

Load chime before you call `doorbell::serve()`.

chime calls the handler for every visit, so each browser tab has its own
signals. The first response is complete HTML. The page then opens a WebSocket
for events and patches.

When a tab closes, chime waits 30 seconds for it to return and then disposes
of everything the page created.

A route with a `cache` can't answer with a live page.

Tags without anything live lose what is in `tags$head()`, such as the title
and the stylesheets. Return a [`view()`](view.md) to get a complete page.

Set the title and the language with tags:

    tags$html(lang = "nb", tags$head(tags$title("Hjem")), ...)

## Handlers that wait

A handler can return a promise. Build the page in a function inside [`view()`](view.md):

    function(req) {
      promises::then(find_user(req), \(user) view(\() profile(user)))
    }

chime can't tell which visit `profile(user)` belongs to without that function.
Its signals and effects then stay in memory until R stops.

## Sign-in

Give [`doorbell::route_get()`](https://rdrr.io/pkg/doorbell/man/route.html) a function in `layers` to decide who can open a
page. chime runs the same check when the page's socket connects.

Call `provide_context("user", user)` in the handler, so that any component can
call `use_context("user")`. [`use_context()`](provide_context.md) also finds every value from
[`doorbell::add_state()`](https://rdrr.io/pkg/doorbell/man/add_state.html).

A page reads its user once, when it loads. Call [`reload_pages()`](reload_pages.md) when that
user signs out.

Write the sign-in form with `method = "post"` and without `on_submit`, and
answer it with [`doorbell::route_post()`](https://rdrr.io/pkg/doorbell/man/route.html). Only a response can set a cookie, so
an event handler can't sign anyone in.

## Closed pages

If chime closes the page of an open tab, the browser loads it again. If that
happens twice in five seconds, the tab shows a message instead, in an
element with the class `chime-closed`.

## Options

- `chime.grace_seconds`: how long a page waits for its browser. The default
  is 30.

- `chime.silent_seconds`: how long chime keeps a page whose browser is
  connected and sends nothing. The default is 600. An open tab sends a
  message at least once a minute.

- `chime.max_pages`: how many pages can be open at once. The default is 1000.
  At the limit, a new page replaces the oldest one whose browser never
  connected. If there is none, the visitor gets a 503 response.

- `chime.max_message_bytes`: the largest message a browser can send. The
  default is one million.

- `chime.max_backlog_bytes`: how many bytes of patches chime stores for a
  browser that is away. The default is one million. A connected browser
  that does not confirm its patches gets ten times as much. The largest
  patch does not count.

- `chime.origins`: other origins, such as `"https://example.com"`, whose pages
  may open a socket. chime always accepts the host that serves the page.

## Author(s)

**Maintainer**: Josiah Parry <josiah@ricochet.rs> \[copyright holder\]

Authors:

- Josiah Parry <josiah@ricochet.rs> \[copyright holder\]

## See Also

Useful links:

- <https://josiahparry.github.io/chime/>

- <https://github.com/JosiahParry/chime>

- Report bugs at <https://github.com/JosiahParry/chime/issues>

## Examples

``` r
library(doorbell)

home <- function() {
  count <- signal(0)
  htmltools::tags$button(on_click = \() set(count, count() + 1), count)
}

server <- router() |>
  route_get("/", home) |>
  route_get("/health", "ok") |>
  serve(port = 0, block = FALSE)

server$url()
server$stop()
```
