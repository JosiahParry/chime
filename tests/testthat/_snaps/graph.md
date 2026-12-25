# a cycle is an error, and the graph still works afterwards

    Code
      effect(function() set(x, x() + 1))
    Condition
      Error:
      ! An effect keeps changing a value it reads.

# reading a disposed value is an error

    Code
      x()
    Condition
      Error in `signal_read()`:
      ! This value was disposed of with the owner that created it.

---

    Code
      set(x, 2)
    Condition
      Error in `signal_peek()`:
      ! This value was disposed of with the owner that created it.

# functions check their input

    Code
      memo(1)
    Condition
      Error in `memo()`:
      ! `fn` must be a function, not the number 1.
    Code
      effect("a")
    Condition
      Error in `effect()`:
      ! `fn` must be a function, not the string "a".
    Code
      update(signal(1), 2)
    Condition
      Error in `update()`:
      ! `fn` must be a function, not the number 2.
    Code
      use_context(1)
    Condition
      Error in `use_context()`:
      ! `key` must be a single string, not the number 1.

# only signals can be set

    Code
      set(total, 2)
    Condition
      Error in `method(set, chime::Memo)`:
      ! You can read a memo, but not set it.
      i Change a signal that it reads instead.
    Code
      update(total, function(x) x)
    Condition
      Error in `update()`:
      ! You can read a memo, but not set it.
      i Change a signal that it reads instead.
    Code
      set(save, 2)
    Condition
      Error in `method(set, chime::Action)`:
      ! You can read an action, but not set it.
      i Call `dispatch()` to run it instead.

