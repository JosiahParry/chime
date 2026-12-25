# a page that falls too far behind closes

    Code
      set(x, strrep("c", 100))
    Message
      ! Closed a page because its browser did not confirm its patches.
      i The option `chime.max_backlog_bytes` sets the limit.

# route_app() rejects an argument it cannot fill

    Code
      doorbell::serve(route_app(doorbell::router(), "/users/{id}", function(user_id)
        user_id), port = 0, block = FALSE)
    Condition
      Error in `doorbell::serve()`:
      ! The handler for "/users/{id}" asks for `user_id`, which nothing provides.
      i It can name `req`, `params`, `query`, `body`, `provided`, and `id`.

