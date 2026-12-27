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

test_that("HTML() in a script or style stays as it is", {
  expect_match(
    render_html(tags$script(HTML("a => b && c"), list(HTML("x > 'y'")))),
    "<script>a => b && cx > 'y'</script>",
    fixed = TRUE
  )
  expect_match(
    render_html(tags$style(HTML("ul > li {}"), "<b>")),
    "<style>ul > li {}&lt;b&gt;</style>",
    fixed = TRUE
  )
  expect_error(render_html(tags$script(list("a", \() "b"))), "slot")
})

test_that("a promise in a view explains what to use instead", {
  later <- promises::promise_resolve("x")
  expect_error(render_html(tags$p(later)), "resource")
  expect_error(render_html(\() tags$p(\() later)), "resource")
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
  rows <- \() lapply(1:2, \(x) tags$tr(tags$td(x)))
  new_test_page(\() tags$table(rows))
  expect_match(log$text, "cannot put a <tr>", fixed = TRUE)
  log$text <- character()
  # The parser already opened a <tbody> for the first row.
  t <- new_test_page(\() tags$table(tags$tr(), rows))
  expect_match(t$body, "<td>2</td>")
  new_test_page(\() tags$table(tags$tbody(rows)))
  expect_length(log$text, 0)
  expect_match(render_html(tags$table(rows)), "<td>2</td>")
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

test_that("the title can return to an earlier one", {
  title <- signal("A")
  t <- new_test_page(\() {
    \() tagList(tags$head(tags$title(title()), tags$style("b{}")), "x")
  })
  set(title, "B")
  set(title, "A")
  html <- function(name) list("d", sprintf("<title>%s</title>", name))
  expect_identical(t$patches(), list(html("B"), html("A")))
})

test_that("text that isn't UTF-8 stops no patch", {
  name <- signal("tea")
  a <- new_test_page(\() tags$p(name))
  b <- new_test_page(\() tags$i(\() nchar(name(), "bytes")))
  # Text from a file with another encoding.
  suppressWarnings(set(name, "caf\xe9"))
  expect_identical(a$patches(), list(list("h", "1", "caf\ufffd")))
  expect_identical(b$patches(), list(list("h", "1", "4")))
})
