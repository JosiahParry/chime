# The crate or plain R

chime binds [`reactive_graph`](https://crates.io/crates/reactive_graph) 0.2.16.
The crate does not make chime faster.
It wins on ownership and on having settled the hard cases already.

## Numbers

Run `Rscript dev/bench.R` with chime installed.
The machine is an Apple silicon Mac with R 4.6.
`dev/graph.R` is a push-pull graph in plain R with the same behavior: lazy memos, no glitches, `identical()` checks, errors kept as values.
It has no owners, contexts, disposal checks or S7 classes, so it does less work per call than chime.

| Median time in µs | chime | plain R graph |
| --- | ---: | ---: |
| Read a signal | 0.37 | 0.29 |
| Read a clean memo | 0.78 | 0.37 |
| Write a signal nobody reads | 7.3 | 1.9 |
| Write, 1 memo, 1 effect | 20 | 17 |
| Write, 1000 memos, 1 effect | 7,530 | 7,030 |
| Write, chain of 100 memos | 844 | 754 |
| Write, 1000 effects | 6,900 | 10,760 |

The first spike called the crate without R-level error handling.
The chain took 85 µs there, against 331 µs with one `tryCatch()` per memo and 704 µs in plain R.
The finished package needs a `tryCatch()` with two classes in every memo, because `R_tryEval()` drops the condition (see [extendr.md](extendr.md), bug 1).
That and calling the R closure take nearly all the time, and both versions pay it.
S7 dispatch in `set()` accounts for most of the 7 µs of a write.

Rendering costs more than the graph.

| Median time | |
| --- | ---: |
| Update one text slot, up to the socket | 0.17 ms |
| Click in Chromium to the patched page, on localhost | 0.40 ms (95th percentile 0.50 ms) |
| Change 1 of 1000 keyed rows | 18 ms |
| Reverse 1000 keyed rows | 18 ms |
| Render a counter component | 0.31 ms |
| Render a table of 1000 rows | 149 ms |
| The same table with `as.character()` from htmltools | 482 ms |
| R memory for an open counter page | 13 kB |

The memory figure leaves out what Rust allocates.

## What decided it

**Leaks.**
A Rust node stores an R closure, and the closure refers to the node.
R's garbage collector cannot see the cycle, so 1000 of 1000 abandoned memos stayed alive in the spike, and 0 of 1000 in plain R.

This is the strongest argument against the crate.
Owners remove it: every node belongs to a page, slot, or effect, and chime drops it when that owner ends.
Pages need owners in either version, because a closed tab must stop its effects at once and not at the next `gc()`.

**Semantics.**
`Owner`, `on_cleanup()`, contexts, arena handles and disposal of nested scopes come with the crate and its tests.
In plain R chime would own that code.

**Installation.**
doorbell needs a Rust toolchain already, so the crate adds compile time and no new requirement.
A clean release build takes 13 seconds.
The crate needs rustc 1.88.

**Depth.**
The first read of a chain of lazy memos recurses through Rust and R.
chime reads about 200 memos deep, and then R reports that evaluation is nested too deeply.
The spike without error handling reached 800, and the plain R graph failed at 500.
Later updates of a chain do not recurse this way.

## What chime does not use

- `Effect` needs an async executor.
  R already has an event loop.
- `ImmediateEffect` runs during the write.
  Without a batch it saw `(3, 10)` between `(2, 10)` and `(3, 20)`.
- `ArcAsyncDerived` and `Suspense` need futures. chime's resources are promises, which any R package can produce.

chime implements the crate's `ReactiveNode` and `Subscriber` traits for its own effect, in `src/rust/src/effect.rs`.
Marking an effect puts it in a queue, and `flush_effects()` runs the queue in creation order after the write.

## Threads

The crate asks for `Send + Sync` values.
chime wraps R objects in `send_wrapper::SendWrapper`, which needs no `unsafe` and panics on use from another thread.
The graph only runs on R's thread.
