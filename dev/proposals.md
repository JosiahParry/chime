# Open proposals

Nothing here is in the package.
Each proposal ran as a prototype against the full tests.

## 1. What should a view of a view do?

Today `view("a", view("b"))` and `view("a", "b")` give the same HTML.
Nesting does not change what runs again.
A function decides that:

| When `a` changes | `view(\() a(), inner())` | `view(\() view(a(), inner()))` |
| --- | --- | --- |
| `inner()` runs again | no | yes |
| Signals of `inner()` | keep their values | start again |
| The browser gets | the new number | the whole slot |

`tagList()` renders the same HTML as `view()`.
`view()` differs in two ways:

- It prints. `print(tagList(\() x()))` is an error.
- It always gives a complete, live page. See proposal 3.

### Option A: leave it

No work, and no surprise for anyone who knows `tagList()`.

### Option B: a context for each child

A value from `provide_context()` reaches the components that come after it.

```r
A <- function() { provide_context("theme", "dark"); "A " }
B <- function() paste("B sees", use_context("theme", "nothing"))

view(A(), B())
# today:  A B sees dark
# option: A B sees nothing
```

```r
view <- function(...) {
  View(content = lapply(enquos(...), function(child) {
    open_scope(function() eval_tidy(child))$value
  }))
}
```

- All 324 checks pass.
- It covers direct arguments only.
  In `view(tags$div(A(), B()))`, `B()` still sees "dark", because htmltools runs both.
- Each child costs a scope.
  1000 rows of `view(tags$li(i))` take 106 ms and not 65 ms.
  One view with two tags takes 270 µs and not 200 µs.

### Option C: keep an inner view when the slot around it runs again

chime would have to know that two calls of `inner()` are the same component with the same arguments.
That needs keys and a comparison of arguments, as in React.
A function around only the part that changes already does it.

### Recommendation

Option A.
Option B works in `view(A(), B())` and not in `view(tags$div(A(), B()))`, and a rule with that exception is harder to learn than today's rule.
A component that must keep its context to itself can use `\() A()`, which works at any depth.

## 2. A handler that builds its page after a promise

```r
route_get("/", \() then(find_user(), \(user) board(user)))
```

`board()` runs after the handler returned, so chime does not know its visit.
Its signals and effects never end.
After 1000 visits, all their effects still ran, on every change of a shared signal, and R had 14.5 MB more in use.
`provide_context()` stops with an error there for the same reason.
`then(find_user(), \(user) view(\() board(user)))` is correct today, and the help says so, but nothing warns about the first form.

A promise domain can continue the visit in every callback.

```r
wrap_handler <- function(handler, route) {
  function(req) {
    ...
    domain <- promises::new_promise_domain(resume, resume)
    value <- promises::with_promise_domain(domain, handler(req))
    ...
  }
}
```

`resume()` enters the scope of the visit, runs the callback, and leaves the scope.
Shiny keeps its session the same way.

- After 1000 visits, no effect was left.
- `provide_context()` works in the callback, and other visitors do not see the value.
- A route that does not use chime takes 0.08 ms and not 0.07 ms.
- Only the checks that expect the error from `provide_context()` fail, and one that counts the page of that test.

Recommendation: do it.
The form that everybody writes first becomes the correct one.

## 3. A page without anything live loses its title and styles

```r
route_get("/", \() tagList(tags$head(tags$title("Home"), bc_deps()), tags$p("Hi")))
```

chime leaves this page to doorbell, which writes `<p>Hi</p>`.
The title and the stylesheet are gone, without a message.
`view()` around the same tags gives a complete page, but it also opens a socket.
`inst/examples/pages.R` does that.

Proposal: when tags contain a `<head>` or an HTML dependency, write the complete page without the script.
Other tags stay as they are, because an app may send a fragment.

Recommendation: do it.
A `<head>` in a fragment has no other meaning, and pages without a socket cost nothing after the response.

## 4. Smaller gaps

- An upload needs a route, a key for each page, and ten lines of JavaScript.
  `inst/examples/upload.R` shows them.
  An `on_upload` event could send the file to a route of chime.
- `bind_value` with a `Date` signal turns the value into a string after the first edit.
  Numbers keep their type.
- `tags$html(class = ...)` loses its attributes, except `lang`.
  Themes such as basecoat's dark mode need a class there.
