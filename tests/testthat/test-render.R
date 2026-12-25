library(htmltools)

test_that("static markup matches htmltools", {
  tag <- tags$div(
    class = "a",
    class = "b",
    id = NULL,
    hidden = NA,
    tags$br(),
    "x < y",
    1.5,
    NULL,
    list("a", tags$b("c"))
  )
  expect_identical(
    as.character(render_html(tag)),
    "<div class=\"a b\" hidden><br>x &lt; y1.5a<b>c</b></div>"
  )
})

test_that("chime escapes text, attributes and slots", {
  bad <- "<script>alert('\"&')</script>"
  safe <- "&lt;script&gt;alert(&#39;&quot;&amp;&#39;)&lt;/script&gt;"
  html <- render_html(tags$p(title = bad, bad, \() bad, signal(bad)))
  expect_identical(
    as.character(html),
    paste0("<p title=\"", safe, "\">", safe, safe, safe, "</p>")
  )
  expect_identical(as.character(render_html(HTML("<b>"))), "<b>")
})

test_that("chime rejects script URLs and invalid names", {
  html <- render_html(tags$a(href = " java\nscript:alert(1)", "x"))
  expect_identical(as.character(html), "<a href=\"#\">x</a>")
  html <- render_html(tags$a(href = \() "JAVASCRIPT:alert(1)"))
  expect_identical(as.character(html), "<a href=\"#\"></a>")
  expect_snapshot(error = TRUE, {
    render_html(tag("div", list("a onload" = "x")))
    render_html(tag("b><script", list()))
  })
})

test_that("logical attributes add or remove themselves", {
  html <- render_html(tags$input(
    disabled = TRUE,
    required = FALSE,
    `aria-busy` = FALSE,
    `data-x` = TRUE
  ))
  expect_identical(
    as.character(html),
    "<input disabled aria-busy=\"false\" data-x=\"true\">"
  )
})

test_that("components, views and signals print", {
  counter <- function(start) {
    count <- signal(start)
    view(tags$button(on_click = \() set(count, count() + 1), "Add"), count)
  }
  expect_snapshot({
    counter(3)
    signal("a")
    tags$div(counter(1))
  })
})

test_that("a script cannot contain a slot", {
  expect_snapshot(error = TRUE, render_html(tags$script(\() "x")))
})

test_that("a slot sends only its own patch", {
  a <- signal(1)
  b <- signal("x")
  t <- new_test_page(\() tags$div(tags$p(a), tags$p(b, class = \() b())))
  expect_match(t$body, "<p><!--c:1-->1<!--/c:1--></p>", fixed = TRUE)
  set(a, 2)
  expect_identical(t$patches(), list(list("h", "1", "2")))
  set(b, "y")
  expect_identical(
    t$patches(),
    list(list("a", "2", "class", "y"), list("h", "3", "y"))
  )
})

test_that("a slot whose HTML stays the same sends nothing", {
  n <- signal(1)
  t <- new_test_page(\() tags$div(\() tags$b(if (n() > 0) "yes" else "no")))
  set(n, 2)
  expect_null(t$patches())
})

test_that("a slot patches again after a nested slot changed the browser", {
  outer <- signal(1)
  inner <- NULL
  t <- new_test_page(\() {
    tags$div(\() {
      outer()
      inner <<- signal(0)
      tags$b(inner)
    })
  })
  set(inner, 5)
  expect_length(t$patches(), 1)
  # The new inner signal is 0 again, but the browser shows 5.
  set(outer, 2)
  expect_identical(
    t$patches(),
    list(list("h", "1", "<b><!--c:1.1-->0<!--/c:1.1--></b>"))
  )
})

test_that("show() ignores changes that keep the condition", {
  n <- signal(0)
  built <- 0
  t <- new_test_page(\() {
    show(
      \() n() > 5,
      \() {
        built <<- built + 1
        "big"
      },
      fallback = "small"
    )
  })
  expect_match(t$body, "small")
  set(n, 6)
  set(n, 7)
  expect_identical(t$patches(), list(list("h", "1", "big")))
  expect_identical(built, 1)
})

test_that("each() leaves unchanged rows alone", {
  items <- signal(list(list(id = 1, x = "a"), list(id = 2, x = "b")))
  calls <- character()
  t <- new_test_page(\() {
    tags$ul(each(
      items,
      \(item) {
        calls <<- c(calls, item$x)
        tags$li(item$x)
      },
      key = \(item) item$id
    ))
  })
  calls <- character()

  set(
    items,
    list(list(id = 2, x = "b"), list(id = 1, x = "A"), list(id = 3, x = "c"))
  )
  expect_setequal(calls, c("A", "c"))
  ops <- t$patches()
  names(ops) <- vapply(ops, `[[`, "", 1)
  expect_identical(ops$h[[3]], "<li>A</li>")
  expect_identical(unlist(ops$l[[3]]), c("1.2", "1.1", "1.3"))
  expect_identical(ops$l[[4]][[1]][[1]], "1.3")

  set(items, list())
  expect_identical(t$patches(), list(list("l", "1", list(), list())))
})

test_that("each() accepts data frames and vectors, and rejects repeated keys", {
  df <- data.frame(id = 1:2, name = c("x", "y"))
  html <- render_html(each(\() df, \(row) tags$i(row$name)))
  expect_identical(as.character(html), "<i>x</i><i>y</i>")
  expect_identical(as.character(render_html(each(\() 1:3, \(x) x))), "123")
  expect_snapshot(
    error = TRUE,
    render_html(each(\() c("a", "a"), \(x) x, key = \(x) x))
  )
})

test_that("a removed row disposes of its effects", {
  items <- signal(1:2)
  closed <- 0
  t <- new_test_page(\() {
    each(items, key = identity, \(x) {
      on_cleanup(\() closed <<- closed + 1)
      x
    })
  })
  set(items, 2L)
  expect_identical(closed, 1)
  close_page(t$page)
  expect_identical(closed, 2)
})

test_that("an error boundary shows the error and tries again", {
  broken <- signal(TRUE)
  t <- new_test_page(\() {
    error_boundary(
      \() tags$p(\() if (peek(broken)) stop("bad <query>") else "fine"),
      fallback = \(error, retry) {
        tags$button(on_click = retry, conditionMessage(error))
      }
    )
  })
  expect_match(t$body, "bad &lt;query&gt;</button>", fixed = TRUE)
  set(broken, FALSE)
  id <- regmatches(
    t$body,
    regexpr("(?<=data-ch=\")[^\"]+", t$body, perl = TRUE)
  )
  t$act(id)
  last <- t$patches()
  expect_match(last[[length(last)]][[3]], "fine")
})

test_that("an error after the first render reaches the boundary", {
  n <- signal(0)
  t <- new_test_page(\() {
    error_boundary(
      tags$p(\() if (n() > 0) stop("late") else "ok"),
      fallback = \(error) conditionMessage(error)
    )
  })
  set(n, 1)
  last <- t$patches()
  expect_identical(last[[length(last)]], list("h", "1", "late"))
})

test_that("without a boundary the browser does not see the message", {
  expect_snapshot({
    t <- new_test_page(\() tags$p(\() stop("password=hunter2")))
  })
  expect_match(t$body, "Something went wrong")
  expect_no_match(t$body, "hunter2")
  expect_error(render_html(tags$p(\() stop("seen"))), "seen")
})

test_that("a function in an HTML event attribute is an error", {
  expect_snapshot(error = TRUE, {
    render_html(tags$button(onclick = \() stop("ran")))
  })
  expect_error(
    render_html(tags$button(onclick = debounce(\() stop("ran")))),
    "on_click"
  )
  expect_match(render_html(tags$button(onclick = "go()")), "go()", fixed = TRUE)
})

test_that("the script URL check ignores the case of the attribute", {
  expect_no_match(render_html(tags$a(HREF = "javascript:x")), "javascript")
})

test_that("a slot cannot put a row directly in a table", {
  log <- local_log()
  row <- \(x) tags$tr(tags$td(x))
  new_test_page(\() tags$table(each(1:2, row)))
  expect_match(log$text, "cannot put a <tr>", fixed = TRUE)
  log$text <- character()
  # The parser already opened a <tbody> for the first row.
  t <- new_test_page(\() tags$table(tags$tr(), each(1:2, row)))
  expect_match(t$body, "<td>2</td>")
  new_test_page(\() tags$table(tags$tbody(each(1:2, row))))
  expect_length(log$text, 0)
  expect_match(render_html(tags$table(each(1:2, row))), "<td>2</td>")
})

test_that("tags for the head reach an open page once", {
  n <- signal(0)
  t <- new_test_page(\() {
    tags$div(\() {
      n()
      if (n() > 0) tags$head(tags$style("b{}"))
    })
  })
  for (i in 1:5) {
    set(n, i)
  }
  expect_identical(t$patches(), list(list("d", "<style>b{}</style>")))
  expect_length(t$page$head, 1)
})

test_that("each() rejects keys that are empty or missing", {
  expect_snapshot(error = TRUE, {
    render_html(each("", identity, key = identity))
    render_html(each(1, identity, key = \(x) NULL))
    render_html(each(NA, identity, key = identity))
  })
})

test_that("each() accepts a list that never changes", {
  html <- render_html(each(list("a", "b"), \(x) tags$i(x)))
  expect_identical(as.character(html), "<i>a</i><i>b</i>")
  expect_snapshot(error = TRUE, each(new.env(), identity))
})

test_that("a failing each() shows the error, then recovers", {
  log <- local_log()
  items <- signal(1:2)
  t <- new_test_page(\() {
    each(\() if (is.null(items())) stop("bad") else items(), \(x) x)
  })
  set(items, NULL)
  ops <- t$patches()
  expect_length(ops, 1)
  expect_match(ops[[1]][[3]], "Something went wrong")

  set(items, 7L)
  expect_identical(
    t$patches(),
    list(list("h", "1", "<!--c:1.3-->7<!--/c:1.3-->"))
  )
  set(items, 7:8)
  expect_identical(t$patches()[[1]][[1]], "l")

  t <- new_test_page(\() each(\() stop("bad"), identity))
  expect_identical(log$text, c("bad", "bad"))
  expect_match(t$body, "Something went wrong")
})

test_that("large and small numbers stay readable", {
  html <- render_html(tags$p(`data-n` = 1e5, 1e5, " ", 0.00001, " ", 1e20))
  expect_identical(
    as.character(html),
    "<p data-n=\"100000\">100000 0.00001 1e+20</p>"
  )
})

test_that("a static select marks its option", {
  html <- render_html(tags$select(
    bind_value = signal("b"),
    tags$option("a"),
    \() tags$option("b"),
    tags$option(value = "c", "b")
  ))
  expect_identical(
    as.character(html),
    paste0(
      "<select><option>a</option><option selected>b</option>",
      "<option value=\"c\">b</option></select>"
    )
  )
})

test_that("repeated styles join into one", {
  colour <- signal("red")
  t <- new_test_page(\() {
    tags$p(style = "margin: 0;", style = \() paste0("color: ", colour()))
  })
  expect_match(t$body, "style=\"margin: 0; color: red\"", fixed = TRUE)
  set(colour, "blue")
  expect_identical(
    t$patches(),
    list(list("a", "1", "style", "margin: 0; color: blue"))
  )
})
