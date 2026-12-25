# extendr findings

Everything here was run against extendr commit [f9ce13a](https://github.com/extendr/extendr/tree/f9ce13add3fcf4d31373c551de995c7490a79ec9) and R 4.6 on macOS arm64.
Paths are relative to `extendr/extendr-api/src`.

The reproductions share this crate.

```rust
use extendr_api::{error::Result, prelude::*};

#[extendr]
fn call(f: Function) -> Result<Robj> {
    f.call(pairlist!())
}

struct Node(Function);

#[extendr]
fn node_new(f: Function) -> ExternalPtr<Node> {
    ExternalPtr::new(Node(f))
}

#[extendr]
fn node_run(node: ExternalPtr<Node>) -> Result<Robj> {
    node.0.call(pairlist!())
}
```

## Bugs

### 1. An R error loses its class, message and data on the way through Rust

```r
tryCatch(call(\() rlang::abort("typed", class = "my_error", data = 1)), error = identity)
```

Expected: the `my_error` condition, with its message and `data`.

Actual: R prints the original error to stderr, and the caller receives a `simpleError`.
Its message is `Evaluation error in lang!(function () rlang::abort(...)).`, so `conditionMessage()` never contains `"typed"`.

Cause: `eval_with_env()` (`robj/mod.rs:538`) calls `R_tryEval()` and returns `Error::EvalError` with the *call*.
Nothing reads the condition.

Cost for chime: every R function that Rust calls needs its own `tryCatch()`, which returns the condition as a value.
That is 3.6 µs per call with two handler classes, where a clean memo read takes 0.7 µs.

### 2. An interrupt becomes an ordinary error

```r
f <- \() {
  tools::pskill(Sys.getpid(), tools::SIGINT)
  Sys.sleep(2)
}
tryCatch(f(), interrupt = \(i) "interrupt", error = \(e) "error")
#> "interrupt"
tryCatch(call(f), interrupt = \(i) "interrupt", error = \(e) "error")
#> "error"
```

Expected: `"interrupt"` both times.

Actual: Ctrl-C arrives as `Error::EvalError`, the same variant as an R error.
Code that retries or logs errors swallows the interrupt.

Cause: `R_tryEval()` runs a top-level context, which stops an interrupt too, and `eval_with_env()` cannot tell the two apart.

### 3. Calling handlers do not see conditions from inside the call

```r
seen <- FALSE
withCallingHandlers(
  call(\() { warning("w"); 1 }),
  warning = \(w) { seen <<- TRUE; invokeRestart("muffleWarning") }
)
seen
#> FALSE
```

Expected: `TRUE`, as with a plain R call.

Actual: the handler never runs, and R prints the warning at top level.
`suppressWarnings()`, `suppressMessages()`, `testthat::expect_warning()` and progress handlers all stop at the Rust frame.

Cause: the same `R_tryEval()` call.
It clears the handler stack for the evaluation.

### 4. The error for an empty external pointer does not say what happened

```r
node <- unserialize(serialize(node_new(\() 1), NULL))
node_run(node)
#> failed to convert argument `node` from R: expected non-null pointer in
#> externalptr, instead ExternalPtr
```

Expected: a message a package user can act on, such as `This <Node> is no longer valid. It cannot be saved and loaded.`

Actual: `error.rs:184` formats the `Robj` with `{:?}`, which prints the type `ExternalPtr`.
The Rust type name is available where the check happens, in `ExternalPtr<T>`.

### 5. Doc comments on internal functions become R documentation

```rust
/// Add one.
#[extendr]
fn helper(x: i32) -> i32 { x + 1 }
```

Expected: an internal helper can have a Rust doc comment.

Actual: `write_doc()` (`metadata.rs:113`) copies every `///` line into `extendr-wrappers.R`.
roxygen2 then writes `man/helper.Rd` for a function that is not exported, and `R CMD check` complains about its undocumented arguments.
`/// @noRd` avoids it, and then rustdoc shows `@noRd`.
chime uses `//` comments instead.

Suggestion: write `#' @noRd` when the comment contains neither `@export` nor `@rdname`.

### 6. The table of protected objects grows although nothing is alive

```rust
#[extendr]
fn touch(x: List) -> i32 {
    x.values().map(|value| value.len() as i32).sum()
}
```

```r
keep <- lapply(1:32, \(k) {
  x <- lapply(1:50000, \(i) c(i, 1))
  touch(x)
  x
})
rm(keep)
gc()
# 12.5 MB more than before the loop, and no object is protected.
```

Expected: the table goes back to a size that fits the live objects.

Actual: it doubles each time it fills up, and never shrinks.
A released object keeps its slot, so the table fills with dead entries.

Cause: `garbage_collect()` (`ownership.rs`) sets `new_size = self.cur_index * 2 + EXTRA_PRESERVATION_SIZE` before it counts what is alive.
`cur_index` counts dead slots too, and equals `max_index` at that moment.

Suggestion: count the entries with `refcount != 0` first, and use that number.
In chime this is the growth that remains after 100,000 pages, 9 MB in R and about 80 MB in the process.

## Requests

The first two would have changed how chime binds `reactive_graph`.

### 1. Evaluation that keeps the condition

`Function::call()` could return the condition.
extendr already has the type for it, `conditions::RCondition`.

```rust
match f.call(pairlist!()) {
    Err(Error::Condition(cnd)) if cnd.inherits("chime_pending") => ...,
    Err(error) => return Err(error), // raises the original condition again in R
    Ok(value) => ...,
}
```

Three parts matter to a package that calls back into R:

- `Err(Error::Condition(cnd))` returned from a `#[extendr]` function raises `cnd` itself, with class and data.
- An interrupt has its own variant, and returning it interrupts R.
- Outer calling handlers keep working.

The same path would let a Rust function return any classed error.
Today `unwrap_or_throw_error()` (`error.rs:22`) turns every `Error` into a string.

### 2. R values that R's garbage collector can see

A Rust value that stores a `Function` protects it globally.
A reactive node stores an R closure, and that closure nearly always refers to the node.
R sees a root, so it never collects the pair.

```r
make <- function() {
  node <- node_new(\() node)
  invisible()
}
for (i in 1:100) make()
gc()
# 100 `Node`s are alive. With `\() 1` as the function, 0 are.
```

An R package without Rust does not have this leak, because the closure and the node are both R objects.
chime avoids it with the owners of `reactive_graph`, which drop nodes at a known time.
A crate without owners has no way out.

An external pointer already has a slot for this.
`ExternalPtr::new()` always sets it to `NULL` (`wrapper/externalptr.rs:136`).

```rust
// The R function lives as long as the pointer, and no longer.
let node = ExternalPtr::with_protected(Node::new(), f);
node.protected();       // exists today
node.set_protected(g);  // missing
```

A handle type that borrows from that slot would let Rust code call the function without protecting it.
A safe `WeakRef` would cover the other half, a cache or a registry that does not keep its R keys alive.
`Rtype::WeakRef` exists, and there is no wrapper for it.

### 3. A `Send` wrapper for R objects

`reactive_graph`, `tokio`, `rayon` and most callback registries need `Send + Sync + 'static`.
`Robj` and `Function` are neither.
chime wraps them with the `send_wrapper` crate, which panics when another thread touches the value.

An `extendr_api::OnRThread<T>` could do the same, and know which thread is R's.
Dropping one on another thread could queue the release, where `send_wrapper` panics.

### 4. `Result` in the prelude

The prelude exports `Error` and not the alias, so nearly every file starts with
`use extendr_api::{error::Result, prelude::*};`.

## Checked, and not a bug

`Ownership::protect()` allocates while it holds a mutex, so a finalizer that drops an `Robj` during that allocation could deadlock.
Filling the table past its 100,000 slots with `gctorture()` on did not reproduce it.
The run created 101,000 values and an equal number of collectable external pointers.
