# a failing handler leaves the page working

    Code
      t$act("1")
    Message
      x Error in `on_click`.
        broken

# a binding needs a signal

    Code
      render_html(tags$input(bind_value = function() 1))
    Condition
      Error in `bind_input()`:
      ! `bind_value` must be a signal, not a function.
    Code
      render_html(tags$input(bind_text = signal(1)))
    Condition
      Error in `bind_input()`:
      ! Use `bind_value` or `bind_checked`, not `bind_text`.
    Code
      render_html(tags$button(on_click = "alert(1)"))
    Condition
      Error:
      ! `on_click` must be a function, not the string "alert(1)".

