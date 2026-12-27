# What every doorbell server answers for chime. See doorbell::register_pages().
page_routes <- function() {
  doorbell::router() |>
    doorbell::route_get("/chime.js", client_script()) |>
    doorbell::route_get(
      "/lib/{library}/{*file}",
      function(req) serve_library(req$params$library, req$params$file)
    ) |>
    # inst/www/upload.js posts each file for an `on_upload` handler here. The
    # handlers change the page through the socket, like any other handler.
    doorbell::route_post(
      "/upload/{page}/{element}",
      doorbell::stream_request(coro::async(function(req, stream) {
        page <- find_page(req$params)
        # coro can't assign the value of an `if`.
        upload <- NULL
        if (!is.null(page)) {
          key <- paste0(req$params$element, ":upload")
          upload <- find_handler(page, key, page$seq)
        }
        if (is.null(upload)) {
          return(doorbell::response("Not found", status = 404L))
        }
        name <- req$query$name
        if (!is_string(name)) {
          return(doorbell::response("No file name", status = 400L))
        }
        key <- paste0(req$params$element, ":upload_progress")
        progress <- find_handler(page, key, page$seq)

        # The name comes from the browser, so only its extension is in the path.
        extension <- tools::file_ext(name)
        path <- tempfile(
          "upload-",
          fileext = if (nzchar(extension)) paste0(".", extension) else ""
        )
        run_in(page$scope, function() on_cleanup(function() unlink(path)))
        file <- file(path, "wb")
        on.exit(close(file))

        total <- as.numeric(req$header("content-length") %||% NA)
        size <- 0
        percent <- 0
        chunk <- await(stream$next_chunk())
        while (!is.null(chunk)) {
          writeBin(chunk, file)
          size <- size + length(chunk)
          reached <- floor(100 * size / total)
          if (!is.null(progress) && isTRUE(reached > percent)) {
            percent <- reached
            event <- list(type = "upload_progress", percent = percent)
            run_handler(page, progress, event)
          }
          chunk <- await(stream$next_chunk())
          if (!page$live) {
            return(doorbell::response("Page closed", status = 404L))
          }
        }

        # The handler reads the file before this function closes it.
        flush(file)
        file_type <- req$header("content-type") %||% "application/octet-stream"
        received <- list(
          name = name,
          type = file_type,
          size = size,
          path = path
        )
        run_handler(page, upload, list(type = "upload", file = received))
        doorbell::response("", status = 204L)
      })),
      layers = list(function(req) {
        origins <- getOption("chime.origins", character())
        origin <- req$header("origin")
        if (!is_allowed_origin(origin, req$header("host"), origins)) {
          return(doorbell::response("Origin not allowed", status = 403L))
        }
        promises::promise(function(resolve, reject) {
          check_visitor(req$params, req, function(allowed) {
            resolve(
              if (!allowed) doorbell::response("Not allowed", status = 403L)
            )
          })
        })
      })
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
  if (dependency$name == "htmlwidgets") {
    add_dependency(page, script_part("widgets"))
  }
}

# A script that only some pages need, so that chime.js stays small.
script_part <- function(name) {
  htmltools::htmlDependency(
    paste0("chime-", name),
    as.character(utils::packageVersion("chime")),
    src = "www",
    script = paste0(name, ".js"),
    package = "chime",
    all_files = FALSE
  )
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
