# a page that falls too far behind closes

    Code
      set(x, strrep("c", 100))
    Message
      ! Closed a page because its browser did not confirm its patches.
      i The option `chime.max_backlog_bytes` sets the limit.

# route_app() rejects an argument it cannot fill

    Code
      route_app(doorbell::router(), "/users/{id}", function(user_id) user_id)
    Condition
      Error in `route_app()`:
      ! `app` has an argument that chime cannot fill: `user_id`.
      i Use `req`, `params`, `query`, a parameter in `path`, or a default value.
      i Read a parameter that `doorbell::mount()` adds from `params`.

