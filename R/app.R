#' Live pages
#'
#' Return tags or a [view()] from a [doorbell::route_get()] handler. If they
#' contain a signal, a function or an event handler, chime keeps the page
#' connected to R. Other tags become plain HTML.
#'
#' `run_app()` serves one page on its own.
#'
#' @param app Function without arguments. Returns a view.
#' @param title String. The title of the page.
#' @param head Tags for the `<head>`, such as a stylesheet, or `NULL`.
#' @param host,port,block Where to listen, and whether to block R. See
#'   `doorbell::serve()`.
#' @return The doorbell server, invisibly.
#' @details
#' Load chime before you call `doorbell::serve()`.
#'
#' chime calls the handler for every visit, so each browser tab has its own
#' signals. The first response is complete HTML. The page then opens a WebSocket
#' for events and patches.
#'
#' When a tab closes, chime waits 30 seconds for it to return and then disposes
#' of everything the page created.
#'
#' A route with a `cache` can't answer with a live page.
#'
#' Tags without anything live lose what is in `tags$head()`, such as the title
#' and the stylesheets. Return a [view()] to get a complete page.
#'
#' Set the title and the language with tags:
#'
#' ```r
#' tags$html(lang = "nb", tags$head(tags$title("Hjem")), ...)
#' ```
#'
#' @section Handlers that wait:
#' A handler can return a promise. Build the page in a function inside [view()]:
#'
#' ```r
#' function(req) {
#'   promises::then(find_user(req), \(user) view(\() profile(user)))
#' }
#' ```
#'
#' chime can't tell which visit `profile(user)` belongs to without that function.
#' Its signals and effects then stay in memory until R stops.
#'
#' @section Sign-in:
#' Give [doorbell::route_get()] a function in `layers` to decide who can open a
#' page. chime runs the same check when the page's socket connects.
#'
#' Call `provide_context("user", user)` in the handler, so that any component can
#' call `use_context("user")`. [use_context()] also finds every value from
#' [doorbell::add_state()].
#'
#' A page reads its user once, when it loads. Call [reload_pages()] when that
#' user signs out.
#'
#' Write the sign-in form with `method = "post"` and without `on_submit`, and
#' answer it with [doorbell::route_post()]. Only a response can set a cookie, so
#' an event handler can't sign anyone in.
#'
#' @section Closed pages:
#' If chime closes the page of an open tab, the browser loads it again. If that
#' happens twice in five seconds, the tab shows a message instead, in an
#' element with the class `chime-closed`.
#'
#' @section Options:
#' * `chime.grace_seconds`: how long a page waits for its browser. The default
#'   is 30.
#' * `chime.silent_seconds`: how long chime keeps a page whose browser is
#'   connected and sends nothing. The default is 600. An open tab sends a
#'   message at least once a minute.
#' * `chime.max_pages`: how many pages can be open at once. The default is 1000.
#'   At the limit, a new page replaces the oldest one whose browser never
#'   connected. If there is none, the visitor gets a 503 response.
#' * `chime.max_message_bytes`: the largest message a browser can send. The
#'   default is one million.
#' * `chime.max_backlog_bytes`: how many bytes of patches chime stores for a
#'   browser that is away. The default is one million. A connected browser
#'   that does not confirm its patches gets ten times as much. The largest
#'   patch does not count.
#' * `chime.origins`: other origins, such as `"https://example.com"`, whose pages
#'   may open a socket. chime always accepts the host that serves the page.
#' @export
#' @examples
#' library(doorbell)
#'
#' home <- function() {
#'   count <- signal(0)
#'   htmltools::tags$button(on_click = \() set(count, count() + 1), count)
#' }
#'
#' server <- router() |>
#'   route_get("/", home) |>
#'   route_get("/health", "ok") |>
#'   serve(port = 0, block = FALSE)
#'
#' server$url()
#' server$stop()
run_app <- function(
  app,
  title = "chime",
  head = NULL,
  host = "127.0.0.1",
  port = 8080L,
  block = !interactive()
) {
  check_function(app)
  check_string(title)
  doorbell::router() |>
    doorbell::route_get("/", function() {
      view(htmltools::tags$head(htmltools::tags$title(title), head), app())
    }) |>
    doorbell::serve(host = host, port = port, block = block)
}

# What every doorbell server answers for chime. See doorbell::register_pages().
page_routes <- function() {
  doorbell::router() |>
    doorbell::route_get("/chime.js", client_script()) |>
    doorbell::route_get(
      "/lib/{library}/{*file}",
      function(req) serve_library(req$params$library, req$params$file)
    ) |>
    doorbell::route_websocket("/socket", function(ws, req) {
      accept_socket(ws, req, getOption("chime.origins", character()))
    })
}

# Wraps the handler of a `GET` route. It runs on every request, and most handlers
# never use chime, so the wrapper does nothing itself. open_visit() finds its
# frame when a handler creates a value.
wrap_handler <- function(handler, route) {
  force(handler)
  force(route)
  function(req) {
    chime_scope <- NULL
    value <- handler(req)
    if (is.null(chime_scope) && !is.object(value)) {
      return(value)
    }
    scope <- chime_scope
    if (!is.null(scope)) {
      chime_scope <- NULL
      root_enter()
    }
    finish_visit(value, scope, req, route)
  }
}

# Gives a handler its own scope, just before it creates its first value.
open_visit <- function() {
  if (!is_at_root()) {
    return(invisible())
  }
  frame <- find_visit()
  if (is.null(frame)) {
    return(invisible())
  }
  scope <- scope_create_top()
  frame$chime_scope <- scope
  # Runs when the wrapper ends. It has work to do only if the handler failed.
  do.call(on.exit, list(call2(end_visit, frame), add = TRUE), envir = frame)
  scope_enter(scope)
  # `route` is in the environment of the wrapper.
  route <- get("route", envir = frame)
  context_provide("chime_router_state", list(route$state))
  context_provide("chime_error", list(log_view_error))
}

find_visit <- function() {
  for (frame in rev(sys.frames())) {
    if (exists("chime_scope", envir = frame, inherits = FALSE)) {
      return(if (is.null(frame$chime_scope)) frame)
    }
  }
}

end_visit <- function(frame) {
  if (!is.null(frame$chime_scope)) {
    root_enter()
    scope_dispose(frame$chime_scope)
  }
}

finish_visit <- function(value, scope, req, route) {
  end <- function() {
    if (!is.null(scope)) scope_dispose(scope)
  }
  if (promises::is.promising(value)) {
    return(promises::then(
      value,
      function(value) finish_visit(value, scope, req, route),
      function(error) {
        end()
        stop(error)
      }
    ))
  }
  if (!is_live(value)) {
    end()
    return(value)
  }
  serve_page(value, scope %||% scope_create_top(), req, route)
}

serve_page <- function(content, scope, req, route) {
  if (!make_room()) {
    scope_dispose(scope)
    return(doorbell::response(
      "Too many open pages. Try again later.",
      status = 503L,
      headers = list("Retry-After" = "30")
    ))
  }
  page <- new_page(base = relative_base(req$path()))
  page$scope <- scope
  page$state <- route$state
  page$check <- function(later) route$check(later, req)
  lang <- "en"
  if (inherits(content, "shiny.tag") && content$name == "html") {
    lang <- content$attribs$lang %||% lang
    content <- content$children
  }
  body <- open_page(page, function() content)
  doorbell::response(
    page_document(page, body, lang),
    headers = list("Cache-Control" = "no-store"),
    content_type = "text/html"
  )
}

# Tags are live when they contain something only chime can write.
is_live <- function(x) {
  inherits(x, c("chime::View", "chime::Reactive")) ||
    (inherits(x, c("shiny.tag", "shiny.tag.list")) && has_live_part(x))
}

has_live_part <- function(x) {
  if (is.function(x)) {
    return(!inherits(x, "shiny.tag.function"))
  }
  if (inherits(x, c("chime::View", "chime::Handler"))) {
    return(TRUE)
  }
  if (inherits(x, "shiny.tag")) {
    return(has_live_part(x$attribs) || has_live_part(x$children))
  }
  if (is.list(x) && !inherits(x, "html_dependency")) {
    for (part in x) {
      if (has_live_part(part)) return(TRUE)
    }
  }
  FALSE
}

# The way from a page to `/_chime`, which also works behind a proxy that adds a
# prefix.
relative_base <- function(path) {
  slashes <- lengths(regmatches(path, gregexpr("/", path)))
  paste0(strrep("../", max(slashes - 1, 0)), "_chime/")
}
page_document <- function(page, body, lang) {
  head <- paste(page$head, collapse = "\n")
  paste0(
    "<!doctype html>\n<html lang=\"",
    escape(lang),
    "\">\n<head>\n",
    "<meta charset=\"utf-8\">\n",
    "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n",
    paste(vapply(page$dependencies, `[[`, "", "html"), collapse = ""),
    head,
    "\n<script defer src=\"",
    page$base,
    "chime.js?v=",
    client_version(),
    "\" data-chime-page=\"",
    page$id,
    "\"></script>\n",
    "</head>\n<body>",
    body,
    "</body>\n</html>\n"
  )
}

client_path <- function() system.file("www", "chime.js", package = "chime")

client_version <- function() {
  the$client_version <- the$client_version %||% hash_file(client_path())
  the$client_version
}

client_script <- function() {
  doorbell::response(
    paste(readLines(client_path(), encoding = "UTF-8"), collapse = "\n"),
    headers = list("Cache-Control" = "public, max-age=31536000, immutable"),
    content_type = "text/javascript; charset=utf-8"
  )
}

# HTML dependencies -----------------------------------------------------------

add_dependencies <- function(page, dependencies) {
  if (length(dependencies) == 0L || !page$live) {
    return(invisible())
  }
  if (inherits(dependencies, "html_dependency")) {
    dependencies <- list(dependencies)
  }
  for (dependency in dependencies) {
    if (inherits(dependency, "html_dependency")) {
      add_dependency(page, dependency)
    } else {
      add_dependencies(page, dependency)
    }
  }
}

add_dependency <- function(page, dependency) {
  known <- page$dependencies[[dependency$name]]
  if (!is.null(known) && known$version >= dependency$version) {
    return()
  }
  folder <- dependency$src$file
  if (!is.null(folder)) {
    if (!is.null(dependency$package)) {
      folder <- system.file(folder, package = dependency$package)
    }
    library <- gsub(
      "[^A-Za-z0-9._-]",
      "-",
      paste0(dependency$name, "-", dependency$version)
    )
    the$libraries[[library]] <- normalizePath(folder, "/", mustWork = TRUE)
    dependency$src <- c(href = paste0(page$base, "lib/", library))
  }
  html <- paste0(
    htmltools::renderDependencies(list(dependency), srcType = "href"),
    "\n"
  )
  page$dependencies[[dependency$name]] <- list(
    version = package_version(dependency$version, strict = FALSE),
    html = html
  )
  if (page$started) {
    push_op(page, list("d", html))
  }
}

serve_library <- function(library, file) {
  folder <- the$libraries[[library]]
  path <- if (!is.null(folder)) {
    suppressWarnings(normalizePath(
      file.path(folder, file),
      "/",
      mustWork = FALSE
    ))
  }
  # normalizePath() resolves `..` and links, so compare what is left.
  inside <- !is.null(path) &&
    startsWith(path, paste0(folder, "/")) &&
    file.exists(path) &&
    !dir.exists(path)
  if (!inside) {
    return(doorbell::response("Not found", status = 404L))
  }
  doorbell::response_file(
    path,
    headers = list("Cache-Control" = "public, max-age=3600")
  )
}
