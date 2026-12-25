# chime rejects script URLs and invalid names

    Code
      render_html(tag("div", list(`a onload` = "x")))
    Condition
      Error in `check_name()`:
      ! "a onload" is not a valid tag or attribute name.
    Code
      render_html(tag("b><script", list()))
    Condition
      Error in `check_name()`:
      ! "b><script" is not a valid tag or attribute name.

# components, views and signals print

    Code
      counter(3)
    Output
      <button>Add</button>3
    Code
      signal("a")
    Output
      <Signal>
      [1] "a"
    Code
      tags$div(counter(1))
    Output
      <div><button>Add</button>1</div>

# a script cannot contain a slot

    Code
      render_html(tags$script(function() "x"))
    Condition
      Error in `render_raw()`:
      ! A `<script>` element cannot contain a slot.

# without a boundary the browser does not see the message

    Code
      t <- new_test_page(function() tags$p(function() stop("password=hunter2")))

# a function in an HTML event attribute is an error

    Code
      render_html(tags$button(onclick = function() stop("ran")))
    Condition
      Error:
      ! `onclick` cannot be a function.
      i Name an event handler `on_click`.

