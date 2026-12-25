# State for the R process.
the <- new.env(parent = emptyenv())

# Pages with patches to send, by page id.
the$outgoing <- list()

# Resources the running slot or memo has read, or `NULL` outside of one.
the$reads <- NULL

# Pages by id.
# An environment would turn each random id into a symbol, and R never frees one.
the$pages <- utils::hashtab()

# Folders of HTML dependencies the server may read, by library name.
the$libraries <- list()

# Every value a view can read is a function with an S7 class.
Reactive <- new_class("Reactive", parent = class_function)

Signal <- new_class(
  "Signal",
  parent = Reactive,
  properties = list(node = class_any, equal = class_any)
)

Memo <- new_class(
  "Memo",
  parent = Reactive,
  properties = list(node = class_any)
)

# Calling an S7 constructor costs about 30 times more than creating the node,
# so chime copies the attributes of an object the constructor made.
signal_attributes <- attributes(Signal(
  function() NULL,
  node = NULL,
  equal = NULL
))
memo_attributes <- attributes(Memo(function() NULL, node = NULL))

node <- function(x) attr(x, "node", exact = TRUE)

is_reactive <- function(x) inherits(x, "chime::Reactive")

Effect <- new_class("Effect", properties = list(scope = class_any))

Root <- new_class(
  "Root",
  properties = list(value = class_any, scope = class_any)
)
