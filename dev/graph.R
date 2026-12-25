# The graph chime would have in plain R. dev/bench.R compares it with the crate.
g <- new.env()
g$reader <- NULL
g$run <- 0L
g$ids <- 0L
g$depth <- 0L
g$queue <- list()
g$flushing <- FALSE

node_new <- function(type, fn = NULL, value = NULL, state = 0L) {
  g$ids <- g$ids + 1L
  node <- new.env(hash = FALSE, parent = emptyenv())
  node$id <- g$ids
  node$type <- type
  node$fn <- fn
  node$value <- value
  node$state <- state
  node$sources <- list()
  node$observers <- list()
  node$observer_ids <- integer()
  node
}

track <- function(node) {
  reader <- g$reader
  if (is.null(reader)) {
    return()
  }
  i <- reader$cursor + 1L
  if (
    is.null(reader$fresh) &&
      i <= length(reader$sources) &&
      identical(reader$sources[[i]], node)
  ) {
    reader$cursor <- i
  } else {
    reader$fresh[[length(reader$fresh) + 1L]] <- node
  }
}

unsubscribe <- function(source, id) {
  i <- match(id, source$observer_ids)
  if (!is.na(i)) {
    source$observers[[i]] <- NULL
    source$observer_ids <- source$observer_ids[-i]
  }
}

run_node <- function(node) {
  prev <- g$reader
  g$reader <- node
  node$cursor <- 0L
  node$fresh <- NULL
  node$state <- 0L
  value <- tryCatch(node$fn(), error = identity, finally = g$reader <- prev)
  cursor <- node$cursor
  old <- node$sources
  if (cursor < length(old)) {
    for (s in old[(cursor + 1L):length(old)]) {
      unsubscribe(s, node$id)
    }
    old <- old[seq_len(cursor)]
  }
  if (!is.null(node$fresh)) {
    for (s in node$fresh) {
      n <- length(s$observers) + 1L
      s$observers[[n]] <- node
      s$observer_ids[[n]] <- node$id
    }
    old <- c(old, node$fresh)
    node$fresh <- NULL
  }
  node$sources <- old
  if (node$type == "memo" && !identical(value, node$value)) {
    node$value <- value
    for (o in node$observers) {
      if (o$state == 1L) o$state <- 2L
    }
  }
}

refresh <- function(node) {
  stack <- list(node)
  pos <- 1L
  while (n <- length(stack)) {
    top <- stack[[n]]
    if (top$state == 1L) {
      i <- pos[[n]]
      if (i > length(top$sources)) {
        top$state <- 0L
      } else {
        s <- top$sources[[i]]
        pos[[n]] <- i + 1L
        if (s$state != 0L) {
          stack[[n + 1L]] <- s
          pos[[n + 1L]] <- 1L
        }
        next
      }
    } else if (top$state == 2L) {
      run_node(top)
    }
    stack[[n]] <- NULL
    pos <- pos[-n]
  }
}

mark <- function(node) {
  level <- node$observers
  state <- 2L
  while (length(level)) {
    nxt <- vector("list", length(level))
    for (i in seq_along(level)) {
      o <- level[[i]]
      old <- o$state
      if (old < state) {
        o$state <- state
      }
      if (old == 0L) {
        if (o$type == "effect") {
          g$queue[[length(g$queue) + 1L]] <- o
        } else {
          nxt[[i]] <- o$observers
        }
      }
    }
    level <- unlist(nxt, recursive = FALSE)
    state <- 1L
  }
}

flush <- function() {
  g$flushing <- TRUE
  on.exit(g$flushing <- FALSE)
  while (length(g$queue)) {
    queue <- g$queue
    g$queue <- list()
    for (e in queue) {
      refresh(e)
    }
  }
}

r_sig <- function(x) {
  node <- node_new("signal", value = x)
  function() {
    track(node)
    node$value
  }
}
r_set <- function(s, x) {
  node <- environment(s)$node
  if (!identical(node$value, x)) {
    node$value <- x
    mark(node)
    if (!g$flushing) flush()
  }
}
r_memo <- function(f) {
  node <- node_new("memo", fn = f, state = 2L)
  function() {
    track(node)
    if (node$state != 0L) {
      refresh(node)
    }
    node$value
  }
}
r_effect <- function(f) {
  node <- node_new("effect", fn = f, state = 2L)
  refresh(node)
  node
}
