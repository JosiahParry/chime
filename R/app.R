#' Serve a reactive page
#'
#' `route_app()` adds a page to a doorbell router, next to its other routes.
#' `run_app()` serves one page on its own.
#'
#' @param router A `doorbell::router()`.
#' @param path String. The path of the page. It can contain parameters, such as
#'   `"/users/{id}"`.
#' @param app Function. Returns a view. It receives the arguments it names, as
#'   a [doorbell::route()] handler does: `req`, `params`, `query`, a parameter in
#'   the path, or a value from [doorbell::provide()].
#' @param title String. The title of the page.
#' @param head Tags for the `<head>`, such as a stylesheet, or `NULL`.
#' @param lang String. The language of the page.
#' @param origins Character vector. Other origins, such as
#'   `"https://example.com"`, whose pages may open a socket. chime always
#'   accepts the host that serves the page.
#' @param ... Arguments for `route_app()`.
#' @param host,port,block Where to listen, and whether to block R. See
#'   `doorbell::serve()`.
#' @return `route_app()` returns the router. `run_app()` returns the doorbell
#'   server, invisibly.
#' @details
#' chime calls `app` for every visit, so each browser tab has its own signals.
#' The first response is complete HTML. The page then opens a WebSocket for
#' events and patches.
#'
#' When a tab closes, chime waits 30 seconds for it to return and then disposes
#' of everything the page created.
#'
#' The socket only accepts the random id of a page that `app` rendered.
#'
#' @section Sign-in:
#' Add [doorbell::on_request()] to the router to decide who can open a page.
#' doorbell runs the same check before the page's socket connects.
#'
#' [use_context()] finds every value from [doorbell::provide()], so any component
#' can call `use_context("user")`.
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
#' @export
#' @examples
#' library(doorbell)
#'
#' app <- function() {
#'   count <- signal(0)
#'   view(htmltools::tags$button(on_click = \() set(count, count() + 1), count))
#' }
#'
#' server <- router() |>
#'   route_get("/health", "ok") |>
#'   route_app("/", app, title = "Counter") |>
#'   serve(port = 0, block = FALSE)
#'
#' server$url()
#' server$stop()
route_app <- function(
  router,
  path,
  app,
  title = "chime",
  head = NULL,
  lang = "en",
  origins = character()
) {
  check_string(path)
  check_function(app)
  check_string(title)
  check_string(lang, allow_empty = FALSE)
  check_character(origins)
  # Nothing can follow a `{*rest}` parameter, so its assets go in front of it.
  rest <- regmatches(
    path,
    regexpr("(?<=\\{\\*)[^}]+(?=\\}$)", path, perl = TRUE)
  )
  root <- paste0(sub("/(\\{\\*[^}]+\\})?$", "", path), "/_chime")

  router |>
    doorbell::route_get(path, page_handler(app, rest, title, head, lang)) |>
    doorbell::route_get(paste0(root, "/chime.js"), client_script()) |>
    doorbell::route_get(
      paste0(root, "/lib/{chime_library}/{*chime_file}"),
      function(chime_library, chime_file) {
        serve_library(chime_library, chime_file)
      }
    ) |>
    doorbell::route_websocket(paste0(root, "/socket"), function(ws, req) {
      accept_socket(ws, req, origins)
    })
}

#' @rdname route_app
#' @export
run_app <- function(
  app,
  ...,
  host = "127.0.0.1",
  port = 8080L,
  block = !interactive()
) {
  doorbell::router() |>
    route_app("/", app, ...) |>
    doorbell::serve(host = host, port = port, block = block)
}

# Names the arguments that `app` requires, so doorbell reports a misspelled one.
page_handler <- function(app, rest, title, head, lang) {
  arguments <- formals(args(app))
  required <- names(arguments)[vapply(arguments, is_missing, NA)]
  names <- union(c("req", "params", "query"), setdiff(required, "..."))
  serve <- function(args, provided) {
    serve_page(app, args, provided, rest, title, head, lang)
  }
  # `serve` is inlined, because an app can have an argument of any name.
  new_function(
    set_names(
      rep(list(missing_arg()), length(names) + 1L),
      c(names, "provided")
    ),
    expr((!!serve)(list(!!!set_names(syms(names))), !!sym("provided")))
  )
}

# Values for the arguments of `app` that have a default.
find_optional <- function(app, args, provided) {
  names <- setdiff(names2(formals(args(app))), c(names(args), "..."))
  absent <- new.env()
  values <- lapply(set_names(names), provided, default = absent)
  values[!vapply(values, identical, NA, absent)]
}

serve_page <- function(app, args, provided, rest, title, head, lang) {
  if (!make_room()) {
    return(doorbell::respond(
      "Too many open pages. Try again later.",
      status = 503L,
      headers = list("Retry-After" = "30")
    ))
  }
  page <- new_page(
    base = relative_base(args$req$path(), unlist(args$params[rest]))
  )
  page$provided <- provided
  args <- c(args, args$params[setdiff(names(args$params), names(args))])
  args <- c(args, find_optional(app, args, provided))
  args <- args[intersect(names(formals(args(app))), names(args))]

  body <- open_page(page, function() {
    list(if (!is.null(head)) htmltools::tags$head(head), inject(app(!!!args)))
  })
  doorbell::respond_html(
    page_document(page, body, title, lang),
    headers = list("Cache-Control" = "no-store")
  )
}

# A path relative to the page also works behind a proxy that adds a prefix.
relative_base <- function(path, rest = NULL) {
  if (length(rest) > 0) {
    slashes <- count_matches("/", rest) - count_matches("%2[Ff]", path)
    return(paste0(strrep("../", max(slashes, 0)), "_chime/"))
  }
  last <- sub("^.*/", "", path)
  if (nzchar(last)) {
    last <- paste0("./", utils::URLencode(last, reserved = TRUE), "/")
  }
  paste0(last, "_chime/")
}

count_matches <- function(pattern, x) {
  lengths(regmatches(x, gregexpr(pattern, x)))
}

page_document <- function(page, body, title, lang) {
  head <- paste(page$head, collapse = "\n")
  paste0(
    "<!doctype html>\n<html lang=\"",
    escape(lang),
    "\">\n<head>\n",
    "<meta charset=\"utf-8\">\n",
    "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n",
    if (!grepl("<title", head, fixed = TRUE)) {
      paste0("<title>", escape(title), "</title>\n")
    },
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
  doorbell::respond(
    paste(readLines(client_path(), encoding = "UTF-8"), collapse = "\n"),
    type = "text/javascript; charset=utf-8",
    headers = list("Cache-Control" = "public, max-age=31536000, immutable")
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
    return(doorbell::respond("Not found", status = 404L))
  }
  doorbell::respond_file(
    path,
    headers = list("Cache-Control" = "public, max-age=3600")
  )
}
