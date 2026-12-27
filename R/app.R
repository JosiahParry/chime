.onLoad <- function(libname, pkgname) {
  S7::methods_register()
  root_enter()

  # What every doorbell server answers for chime. See doorbell::register_pages().
  routes <- doorbell::router() |>
    doorbell::route_get("/chime.js", function() {
      doorbell::response(
        paste(readLines(client_path(), encoding = "UTF-8"), collapse = "\n"),
        headers = list("Cache-Control" = "public, max-age=31536000, immutable"),
        content_type = "text/javascript; charset=utf-8"
      )
    }) |>
    doorbell::route_get("/lib/{library}/{*file}", function(req) {
      folder <- the$libraries[[req$params$library]]
      path <- if (!is.null(folder)) {
        suppressWarnings(normalizePath(
          file.path(folder, req$params$file),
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
    }) |>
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
        is_complete <- FALSE
        on.exit({
          close(file)
          if (!is_complete) unlink(path)
        })

        total <- as.numeric(req$header("content-length") %||% NA)
        size <- 0
        percent <- 0
        repeat {
          chunk <- await(stream$next_chunk())
          if (!page$live) {
            return(doorbell::response("Page closed", status = 404L))
          }
          if (is.null(chunk)) {
            break
          }
          writeBin(chunk, file)
          size <- size + length(chunk)
          reached <- floor(100 * size / total)
          if (!is.null(progress) && isTRUE(reached > percent)) {
            percent <- reached
            event <- list(type = "upload_progress", percent = percent)
            run_handler(page, progress, event)
          }
        }
        is_complete <- TRUE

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
      origins <- getOption("chime.origins", character())
      origin <- req$header("origin")
      if (!is_allowed_origin(origin, req$header("host"), origins)) {
        ws$close(1008L, "Origin not allowed")
        return(invisible())
      }
      page <- NULL
      early <- list()
      checking <- FALSE
      closed <- FALSE
      stop_waiting <- later::later(
        function() ws$close(1008L, "No hello"),
        hello_seconds
      )

      ws$onMessage(function(binary, text) {
        message <- NULL
        limit <- if (is.null(page)) {
          1000
        } else {
          getOption("chime.max_message_bytes", 1e6)
        }
        if (!binary && nchar(text, "bytes") <= limit) {
          # yyjsonr recurses once per level, and deep JSON exhausts the C stack.
          # No error handler can catch that, so count the brackets outside
          # strings first.
          brackets <- charToRaw(gsub(
            "\"(?:[^\"\\\\]++|\\\\.)*+\"|[^][{}\"]++",
            "",
            text,
            perl = TRUE,
            useBytes = TRUE
          ))
          opening <- brackets %in% charToRaw("[{")
          closing <- brackets %in% charToRaw("]}")
          if (all(cumsum(opening - closing) <= 32)) {
            message <- tryCatch(
              yyjsonr::read_json_str(text),
              error = function(cnd) NULL
            )
          }
        }
        valid <- is.list(message) &&
          is_string(message$type) &&
          is_scalar_number(message$seq)
        if (!valid) {
          return(ws$close(1008L, "Invalid message"))
        }
        if (checking) {
          # The browser sends what it stored right after its hello.
          early[[length(early) + 1L]] <<- message
        } else if (message$type == "hello" && is.null(page)) {
          stop_waiting()
          checking <<- TRUE
          # A layer can fail, and an interrupt can stop it. The browser then
          # connects again.
          done <- FALSE
          on.exit(if (!done) ws$close(1011L, "Interrupted"))
          check_visitor(message, req, function(allowed) {
            checking <<- FALSE
            if (closed) {
              return()
            }
            page <<- if (allowed) find_page(message)
            if (is.null(page)) {
              ws$send("{\"gone\":true}")
              return(ws$close(1000L, "Page closed"))
            }
            old <- page$socket
            page$socket <- ws
            page$connected <- TRUE
            page$heard <- now()
            watch_page(page)
            if (!is.null(old)) {
              old$close(1000L, "Replaced")
            }
            confirm_messages(page, message$seq)
            for (text in page$sent) {
              ws$send(text)
            }
            for (message in early) {
              if (identical(page$socket, ws)) receive_message(page, message)
            }
            early <<- list()
          })
          done <- TRUE
        } else if (!is.null(page) && identical(page$socket, ws)) {
          receive_message(page, message)
        }
      })

      ws$onClose(function() {
        closed <<- TRUE
        stop_waiting()
        # A newer socket may have replaced this one.
        if (!is.null(page) && identical(page$socket, ws)) {
          page$socket <- NULL
          expire_page(page)
        }
      })
    })

  # Wraps the handler of a `GET` route. It runs on every request, and most
  # handlers never use chime, so the wrapper does nothing itself. open_visit()
  # finds its frame when a handler creates a value.
  doorbell::register_pages("/_chime", routes, function(handler, route) {
    force(handler)
    force(route)
    function(req) {
      chime_scope <- NULL
      value <- handler(req)
      if (is.null(chime_scope) && !is.object(value)) {
        return(value)
      }
      # A page keeps the frame of its handler. An argument that the handler never
      # used keeps this frame too, and with it the content of the page.
      on.exit(value <- NULL, add = TRUE)
      scope <- chime_scope
      if (!is.null(scope)) {
        chime_scope <- NULL
        root_enter()
      }
      finish_visit(value, scope, req, route)
    }
  })
}

# Gives a handler its own scope, just before it creates its first value.
open_visit <- function() {
  if (!is_at_root()) {
    return(invisible())
  }
  frame <- NULL
  for (candidate in rev(sys.frames())) {
    if (exists("chime_scope", envir = candidate, inherits = FALSE)) {
      frame <- candidate
      break
    }
  }
  if (is.null(frame) || !is.null(frame$chime_scope)) {
    return(invisible())
  }
  scope <- scope_create_top()
  frame$chime_scope <- scope
  # Runs when the wrapper ends. It has work to do only if the handler failed.
  end <- call2(function() {
    if (!is.null(frame$chime_scope)) {
      root_enter()
      scope_dispose(frame$chime_scope)
    }
  })
  do.call(on.exit, list(end, add = TRUE), envir = frame)
  scope_enter(scope)
  # `route` is in the environment of the wrapper.
  route <- get("route", envir = frame)
  context_provide("chime_router_state", list(route$state))
  context_provide("chime_error", list(log_view_error))
}

# Answers a request with what its handler returned. Content with something live
# opens a page.
finish_visit <- function(value, scope, req, route) {
  end <- function() {
    if (!is.null(scope)) scope_dispose(scope)
  }
  # Until the page owns the scope.
  on.exit(end())
  if (promises::is.promising(value)) {
    waiting <- promises::then(
      value,
      function(value) finish_visit(value, scope, req, route),
      function(error) {
        end()
        stop(error)
      }
    )
    on.exit()
    return(waiting)
  }
  is_live <- inherits(value, c("chime::View", "chime::Reactive")) ||
    (inherits(value, c("shiny.tag", "shiny.tag.list")) && has_live_part(value))
  if (!is_live) {
    return(value)
  }

  # The oldest page whose browser never connected makes room for this one.
  max_pages <- getOption("chime.max_pages", 1000)
  if (length(the$pages) >= max_pages) {
    waiting <- Filter(function(page) !page$connected, list_pages())
    if (length(waiting)) {
      opened <- vapply(waiting, function(page) page$opened, 0)
      close_page(waiting[[which.min(opened)]])
    }
  }
  if (length(the$pages) >= max_pages) {
    return(doorbell::response(
      "Too many open pages. Try again later.",
      status = 503L,
      headers = list("Retry-After" = "30")
    ))
  }

  # The way from the page to `/_chime`, which also works behind a proxy that
  # adds a prefix.
  slashes <- nchar(gsub("[^/]", "", req$path()))
  base <- paste0(strrep("../", max(slashes - 1, 0)), "_chime/")
  page <- new_page(base = base)
  page$scope <- scope %||% scope_create_top()
  page$check <- route$check
  page$request <- req
  lang <- "en"
  if (inherits(value, "shiny.tag") && value$name == "html") {
    lang <- value$attribs$lang %||% lang
    value <- value$children
  }

  the$pages[[page$id]] <- page
  on.exit(if (!page$started) close_page(page))
  body <- batch(run_in(page$scope, function() {
    provide_context("chime_error", log_view_error)
    provide_context("chime_router_state", route$state)
    page$rendering <- TRUE
    html <- untrack(render(value, new_context(page)))
    page$rendering <- FALSE
    page$fresh <- list()
    html
  }))
  page$started <- TRUE
  the$opened <- (the$opened %||% 0) + 1
  page$opened <- the$opened
  expire_page(page)

  the$client_version <- the$client_version %||% hash_file(client_path())
  html <- paste0(
    "<!doctype html>\n<html lang=\"",
    escape(lang),
    "\">\n<head>\n",
    "<meta charset=\"utf-8\">\n",
    "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n",
    paste(vapply(page$dependencies, `[[`, "", "html"), collapse = ""),
    paste(page$head, collapse = "\n"),
    "\n<script defer src=\"",
    page$base,
    "chime.js?v=",
    the$client_version,
    "\" data-chime-page=\"",
    page$id,
    "\"></script>\n",
    "</head>\n<body>",
    body,
    "</body>\n</html>\n"
  )
  doorbell::response(
    html,
    headers = list("Cache-Control" = "no-store"),
    content_type = "text/html"
  )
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

client_path <- function() system.file("www", "chime.js", package = "chime")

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
  # `NA` for a version like "1.0-beta". The page then keeps the first one.
  version <- numeric_version(dependency$version, strict = FALSE)
  if (!is.null(known) && !isTRUE(version > known$version)) {
    return()
  }
  folder <- dependency$src$file
  if (identical(folder, "") && is.null(dependency$package)) {
    # It has no files, only tags for the <head>.
    dependency$src <- c(href = "")
  } else if (!is.null(folder)) {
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
  page$dependencies[[dependency$name]] <- list(version = version, html = html)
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
