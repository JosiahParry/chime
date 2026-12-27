#' @include effect.R
NULL

#' Listen to server-sent events
#'
#' Calls a function for each event of a stream, such as a notification, an
#' alert, or a new order.
#'
#' @param source The URL of an event stream, or a [doorbell::event_channel()] in
#'   the same R process.
#' @param on_event Function. chime calls it with a list that describes the event,
#'   or without arguments if it has none. The list has these elements:
#'   * `type`: the name of the event, or `"message"`
#'   * `data`: an R object if the server sent a JSON object or array, and
#'     otherwise text
#'   * `id`: the id of the event, or `NULL`
#' @param headers Named list. Request headers for a URL, such as an API key.
#' @return A listener, invisibly. Pass it to [dispose()] to stop it.
#' @details
#' Call `listen()` at the top level of a script to read a stream once for the
#' whole app. `on_event` sets a signal, and every page that reads the signal
#' follows it. The listener runs until R stops.
#'
#' Call it in the body of a component to read a stream for one page, such as the
#' alerts of one user. It stops when the page closes. Each page then has a
#' connection of its own to a URL.
#'
#' chime renders once for the events that arrive together, so a burst does not
#' slow the pages down.
#'
#' Events arrive in order. If `on_event` returns a promise, the next event waits
#' for it. An error in `on_event` goes to the R console, and the next event still
#' arrives.
#'
#' doorbell connects again when a connection ends. See [doorbell::read_events()].
#' @export
#' @examples
#' orders <- signal(list())
#' shop <- doorbell::event_channel()
#'
#' listener <- listen(shop, \(event) {
#'   update(orders, \(x) c(x, list(event$data$item)))
#' })
#'
#' shop$publish(list(item = "tea"))
#' while (length(orders()) == 0) later::run_now(0.1)
#' orders()
#'
#' dispose(listener)
#'
#' \dontrun{
#' listen(
#'   "https://api.example.com/orders",
#'   \(event) update(orders, \(x) c(x, list(event$data$item))),
#'   headers = list(Authorization = paste("Bearer", Sys.getenv("API_KEY")))
#' )
#' }
listen <- function(source, on_event, headers = list()) {
  check_function(on_event)
  takes_event <- length(formals(args(on_event))) > 0L
  is_closed <- FALSE
  report <- function(cnd) {
    # Work that ends after the page closed finds its signals gone.
    if (!is_closed || !is_disposal(cnd)) {
      log_error(cnd, "`listen()`")
    }
  }

  opened <- open_scope(function() {
    reader <- doorbell::read_events(
      source,
      function(event) {
        value <- tryCatch(
          if (takes_event) on_event(event) else on_event(),
          chime_pending = function(cnd) {
            report(catch_cnd(abort_pending(), "error"))
          },
          error = report
        )
        if (promises::is.promising(value)) {
          promises::catch(promises::as.promise(value), report)
        }
      },
      headers = headers,
      # `run` handles the events that arrived together. The rest of a batch also
      # comes here after the listener stopped, and doorbell then skips it.
      around = function(run) {
        if (!is_closed) {
          tryCatch(
            run_in(opened$scope, function() untrack(batch(run()))),
            error = report
          )
        }
      }
    )
    on_cleanup(function() {
      is_closed <<- TRUE
      reader$close()
    })
  })
  invisible(Effect(scope = opened$scope))
}
