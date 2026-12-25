# Components and their arguments

## What people want to say

| In words | The author writes | The caller writes |
| --- | --- | --- |
| Show this. | `tags$span(label)` | `badge("New")`, `badge(title)`, `badge(\() paste(n(), "new"))` |
| I need to read this. | `tone <- as_reactive(tone)`, then `tone()` in a slot | `badge("New", tone = "good")`, `tone = status` |
| Only these values. | `as_reactive(tone, \(tone) arg_match(tone, tones))` | the same |
| Tell me when it happens. | `on_confirm()` | `confirm_button("Delete", on_confirm = \() delete(id))` |
| Edit this for me. | `tags$input(bind_value = bind_value)` | `text_field("Name", bind_value = name)` |
| Put this inside. | `tags$section(class = "card", ...)` | `card(class = "wide", tags$p("Hello"))` |
| Put this at the top. | `if (!is.null(header)) tags$header(header)` | `card(header = "Hi", ...)` |

There is one function to learn, `as_reactive()`.
The rest is how tags already work: `on_` is an event, `bind_` is a signal to write to, and any other argument is a value or a function that computes one.

## A complete example

The author:

```r
badge <- function(label, tone = "neutral", ...) {
  tone <- as_reactive(tone, \(tone) arg_match(tone, c("neutral", "good", "bad")))
  tags$span(class = \() paste0("badge badge-", tone()), ..., label)
}

text_field <- function(label, bind_value = signal(""), problem = NULL, ...) {
  check_signal(bind_value)
  problem <- as_reactive(problem)

  tags$label(
    label,
    tags$input(bind_value = bind_value, ...),
    show(\() !is.null(problem()), \() tags$small(problem()))
  )
}

user_card <- function(user, ...) {
  user <- as_reactive(user, is.list)
  card(header = \() user()$name, tags$p(\() user()$email), ...)
}
```

The caller:

```r
page <- function() {
  name <- signal("")
  user <- resource(\() fetch_user(1))

  tags$main(
    text_field("Name", name, problem = \() if (!nzchar(name())) "Enter a name."),
    badge("Draft"),
    badge(name, tone = \() if (nzchar(name())) "good" else "bad"),
    suspense(user_card(user), fallback = "Loading...")
  )
}
```

[components.R](components.R) runs these, a button, a table and three basecoat components.

## `as_reactive()`

`as_reactive(x, check = NULL)` returns a function without arguments that returns the current value of `x`.

- A signal, a memo, a resource, or a function without arguments stays what it is.
- Anything else becomes a function that returns it.
- Call it in the first lines of the component, for each argument the component reads itself.
  An argument that goes straight into a tag, `show()`, or `each()` does not need it.
- After that line the argument is always a function.
  An author who forgets to call it gets an error with every caller, and not only with the first one who passes a signal.
- `check` is a function that raises an error or returns `FALSE`.
  `check_string()` and its relatives from rlang work as they are, and so does `is.data.frame`.
- chime checks a plain value at once and a reactive one on every read.
  The error is the component's:

```
Error in `badge()`:
! `tone` must be one of "neutral", "good", or "bad", not "loud".
```

An argument that never changes, such as the number of columns, is an ordinary R argument.
Check it with `check_number_whole()`, and a caller who passes a signal gets an error.

## Reads outside a slot

`user_card(user())` reads once, and the page never changes.
Today chime says nothing.
`as_reactive()` evaluates the argument while the component's body runs, so it can stop:

```
Error in `user_card()`:
! `user` would never change.
✖ `user()` reads a reactive value once.
ℹ Pass `user = user`.
```

The same rule applies to every read in the body of a component, so `tags$p(paste(count()))` is an error too.
That is the first entry in the skill's table of mistakes, and Leptos warns about it in debug builds.
A resource that is still loading is an error there already.

- `peek(count)` and `untrack()` read once on purpose, for example in `signal(peek(start))`.
  `peek()` also takes the function that `as_reactive()` returns.
- Slots, memos, effects and event handlers can read as before.
- `\() user_card(user())` is correct: the slot follows `user` and renders the whole card again.
- The function from `as_reactive("New")` raises the same error in the body.
  The author sees the mistake on the first run, with a plain value.
- `render_html(page)` applies the rule. `render_html(invoice(total()))` does not, because an email needs one read.

## Functions that are the value

The name and the arguments of a function say what it does.

| Argument | A function there | Example |
| --- | --- | --- |
| `on_...` | runs when something happens | `on_select = \(row) open(row$id)` |
| takes an argument | belongs to the component, which calls it | `format = \(x) round(x, 1)` |
| anything else | computes the value | `label = \() paste(n(), "new")` |

- The author uses `check_function(format)` and leaves out `as_reactive()`.
- `as_reactive()` rejects a function with arguments, so `badge("New", tone = toupper)` is an error.
- A formatter can read signals. chime calls it in a slot, and the slot follows them.
- `debounce()` and `prevent_default()` work on an `on_` argument that reaches a tag.
  A component that calls `on_confirm()` itself checks it with `check_function()`, which rejects them.

## Two-way values

An argument that starts with `bind_` takes a signal, as on a tag.
The caller sees at the call which arguments the component writes to.

- `check_signal(bind_value)` names the component: "Error in `text_field()`: `bind_value` must be a signal, not a <chime::Memo> object."
- `bind_value = signal("")` as a default gives each field its own signal when the caller does not want the value.
  R evaluates the default on every call.
- The check must come first. It evaluates the default in the component, so the signal does not belong to a slot.

## Children, named content and attributes

`...` goes into the root tag.
htmltools reads unnamed arguments as children and named ones as attributes, so `card(class = "wide", on_click = open, tags$p("Hello"))` needs no code.

- chime joins two classes, and both can be functions.
- Two handlers of the same event both run, the component's and the caller's.
- Name an argument that the caller may replace: `button <- function(..., type = "button")`.
- Say in the documentation where `...` goes when it is not the root. In `text_field()` it goes to the `<input>`.
- When the attributes and the children belong in different tags, let a tag separate them:

```r
card <- function(...) {
  body <- tags$section(...)
  bc_card(!!!body$attribs, bc_card_body(body$children))
}
```

An optional argument is `NULL`.
`is.null(header)` decides once whether the header exists.
Content that comes and goes needs `show()`.

R evaluates arguments late, so in `theme(toolbar())` the toolbar finds a context that `theme()` provides before it uses `...`.

## Data that is not there yet

A component does not know whether an argument is a resource.

| State | What happens | Who decides |
| --- | --- | --- |
| Loading | The slot that reads it waits. | the caller, with `suspense()` |
| Failed | The read raises the error of the fetch. | the caller, with `error_boundary()` |
| Loading again | The slots keep the old value. | the caller: `suspense()` shows the fallback, `transition()` the old content |

`as_reactive()` keeps the class of a resource, so `is_pending(user)` still works in a component made for resources.

## Existing packages

A basecoat function takes plain values and checks them.
Call it in a slot when it needs a reactive one.

```r
badge <- function(..., variant = "default") {
  variant <- as_reactive(variant)
  view(\() bc_badge(..., variant = variant()))
}
```

- The slot renders the whole element, and the browser morphs it into the old one. An input keeps its focus and text.
- Arguments that basecoat passes on to a tag, such as `disabled` in `bc_button()`, are reactive without a wrapper.
- basecoat's own checks run on each change.
- Never read the bound signal in that slot. `bind_value` updates the input without rendering it.

## Cost

| Median time | |
| --- | ---: |
| `as_reactive(x)` with a plain value | 0.7 µs |
| `as_reactive(x, check_string)` | 5 µs |
| 1000 rows in `each()`, badge with a plain class | 140 ms |
| 1000 rows, badge with `as_reactive()`, a check and `class = \() ...` | 215 ms |

`as_reactive()` adds no signals, memos, or effects, for any argument.
The difference in the last row is mostly the effect that keeps `class` current, 0.04 ms per row.
It exists for a plain value too, because chime cannot know what the function will read.
A row of `each()` receives a plain item, so a component made for rows can leave `as_reactive()` out.

A function runs once for every slot that reads it.
An author with several slots can write `rows <- memo(as_reactive(rows))`.

## Decisions

| Question | Decision | Reason |
| --- | --- | --- |
| Reading an argument | `tone()` after `as_reactive(tone)` | The same as reading any other value in chime. |
| Name | `as_reactive()` | `as_` functions in R accept many types and return one. The documentation already says "reactive value". |
| Definition of a component | A plain function | Arguments, defaults, help pages and `...` work already. |
| Checks | A function with one argument | rlang's checks fit, and no type language is needed. |
| A read in the body | An error | A warning on the server's console is easy to miss, and `peek()` is the way out. |
| A plain value in the body | The same error | Otherwise the bug appears with the first caller who has a signal. |
| Functions as values | Name and arguments decide | Both are visible at the call. |
| Two-way arguments | `bind_` | Tags use it. |
| Named content | Ordinary arguments | R has named arguments. |
| Loading and errors | The caller's boundaries | The component stays the same for a list and for a resource. |

## Rejected

| Idea | Reason |
| --- | --- |
| `read(x)` in each slot, like `toValue()` in Vue | The shortest version. A forgotten `read()` works until someone passes a signal, checks have no place, and R evaluates the argument inside the slot. |
| Evaluate `badge(paste(n()))` again on each change, through the expression | `tags$p(paste(n()))` would still not update. It also breaks when a component passes its argument on. |
| `component(function(...) ...)`, like `#[component]` | It hides the arguments from help and autocomplete, to save one line. |
| A type for each argument, `prop_string()` | A second type system next to rlang's checks. |
| `prop()` as the name | `S7::prop()` exists, and R users say argument. |
| A signal for each plain value | One graph node per argument and row. |
| Solid's getters and `splitProps()` | R's arguments are lazy but evaluate once, so an active binding would hide a function call. `...` separates the rest already. |
| Leptos's `Callback` and `Children` types | R functions and tags need no wrapper. |
| `slot()` for named content | It exists in methods, and a named argument is enough. |

## What changes in chime

| File | Change |
| --- | --- |
| `R/as-reactive.R` | New: `as_reactive()`, exported. |
| `R/graph.R` | `the$body`, `mark_body()` and `stop_body_read()`. `settle()` turns the flag off while effects run. |
| `R/signal.R` | A read stops when the flag is on. `untrack()` turns it off. New method of `peek()` for a function. |
| `R/memo.R` | A read stops when the flag is on. `peek()` turns it off. |
| `R/effect.R` | `start_effect()` turns the flag off. |
| `R/page.R` | `open_page()` turns the flag on for `content()`. |
| `R/view.R` | `render_html()` turns it on when `x` is a function. |
| `R/render.R` | `combine_attributes()` keeps handlers and bindings apart, and joins styles with a semicolon. |
| `R/blocks.R` | Export `check_signal()`. |
| `R/events.R` | `bind_input()` says "must be a signal" for a plain value too. |
| `R/owner.R` | `log_error()` prints the component of the error. The help of `provide_context()` says that arguments run before the component, which holds only when it uses them before it provides the value. |
| `tests/testthat/` | `test-app.R` and `test-resource.R` each expect "still loading" for a read in the body. |
| `inst/skills/chime/SKILL.md` | A section on components, and a new rule 2. |

With these changes made in a running session, no other test of chime failed because of its behavior, and the four examples render.

## Gaps

- An argument used only inside a slot, without `as_reactive()`, still goes stale: in `\(x) tags$p(\() x)` the slot evaluates `x()` once and follows it, and R keeps the first value.
- A component called in a slot can read in its body, because the slot follows the read. If it reads a signal it created, it starts over on each change.
- A wrong value that arrives later replaces the slot with "Something went wrong." or the nearest fallback. A wrong attribute keeps its old value, and chime logs the error.
