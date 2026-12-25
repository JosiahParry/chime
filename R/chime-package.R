#' @keywords internal
"_PACKAGE"

## usethis namespace: start
#' @import rlang
#' @importFrom S7 class_any class_function method method<- new_class new_generic
#' @importFrom S7 S7_dispatch
#' @importFrom htmltools as.tags
#' @importFrom stats update
## usethis namespace: end
NULL

.onLoad <- function(libname, pkgname) {
  S7::methods_register()
  root_enter()
  doorbell::register_pages("/_chime", page_routes(), wrap_handler)
}
