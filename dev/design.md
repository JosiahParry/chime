# Design

## Overview

1. A visitor requests a page. chime creates an owner, calls the app function in it, and sends the HTML.
2. The browser opens a WebSocket and names the page by its id.
3. The browser sends events. chime runs the handler in a batch, then the effects that follow from it.
4. Each effect that renders a slot compares the new HTML with the old, and adds a patch if they differ.
5. chime sends all patches of the batch as one message.

## Decisions

| Question | Decision | Reason |
| --- | --- | --- |
| Graph | The `reactive_graph` crate | See [research.md](research.md). |
| Reading a value | `count()` | Signals work wherever a function does, as in Leptos. |
| Writing a value | `set(x, value)`, `update(x, fn)` | A write looks different from a read. `update()` is the generic in stats, so nothing masks it. |
| Components | Functions that run once | Only slots run again. A component needs no memoisation, so `memo()` has no component variant. |
| Markup | htmltools tags, written by chime's own renderer | Users know the tags, and existing packages such as basecoat work. The renderer is three times faster than htmltools and knows about slots. |
| Slots | Comments around the content | A slot can contain text, table rows, or nothing without an extra element. |
| Patches | HTML for slots, single attributes, single properties | The browser morphs new HTML into the old elements, which keeps focus and input. |
| Lists | `lapply()` in a slot | Plain R. A change builds every row again, and the browser keeps the elements that match. |
| Waiting | Reading an unloaded resource stops the slot | No `NULL` checks in components. The condition is not an error, so `try()` does not catch it. |
| `await()` helper | Left out | `suspense(\() f(x()))` is as short, and coro exports the name. |
| Values never echoed | A binding skips the value the browser sent | The cursor stays in place while someone types. |
| Sign-in | doorbell's layers and sessions | One guard covers the page and its socket. chime adds only `reload_pages()`. |

## Owners

Every signal, memo, and effect belongs to the owner that is active when it is created.
R only has handles.
When R collects a handle, the node stays until its owner ends.
Values created at the top level of a script belong to a root owner that never ends, so apps can share a signal between pages.

`reactive_graph` keeps a reference to every child owner until the parent ends.
chime puts each scope in a shell, cleans the shell when the scope ends, and uses it again.
Without this, every slot update would cost about 600 bytes for as long as the page is open.

Each `effect()`, `resource()`, and `action()` has a scope too, so `dispose()` frees everything they captured.
Page and handler ids are keys of a `utils::hashtab()`.
An environment would turn each id into a symbol, and R never frees one.

A slot renders new content in a new scope and disposes of the old scope after success.
A slot that starts to wait or fails therefore leaves the page as it was.

## Failures

R conditions cannot pass through Rust.
Every function chime gives to Rust catches its conditions and returns a `chime_failure`.
`raise()` signals the condition again on the R side.

A pending read is a condition and not an error, so R would exit if nothing caught it.
`throw()` signals it, and raises an error when no slot, memo, or effect can wait.

An effect that runs more than 100 times in a flush is a cycle.
chime stops that effect, sends the error to its boundary, and runs the others.
After an interrupt, an effect follows its old sources again.

A rendering error goes to the nearest `error_boundary()`.
Without one, chime logs it and shows "Something went wrong.", so visitors never see the message.

## Waiting

A slot tells the nearest `suspense()` which resources it read.
A cached memo runs no code, so each memo stores the resources of its last run and reports them on every read.
chime records reads only while a slot or a memo runs, because a record keeps the component alive.

## Page life

- The id has 192 random bits from openssl and appears only in the page's HTML.
- A page without a socket lives for 30 seconds (`chime.grace_seconds`).
  A reload or a lost connection inside that time continues where it was.
- The server numbers its messages and keeps them until the browser confirms them.
  After a reconnect it sends the rest.
- When the backlog passes one million bytes, or ten million for a connected browser, chime ends the page and the browser reloads.
  The largest message does not count, so one patch can have any size.
  The backlog is what the browser has not confirmed, because chime must store that for a reconnect.
  `ws$buffered()` counts only what is still in doorbell, so it cannot replace this.
- At the limit of `chime.max_pages`, a new page replaces the oldest one that never had a socket.
- After two reloads in five seconds the browser stops and shows a message.
- A connected browser that sends nothing for ten minutes loses its page (`chime.silent_seconds`). An open tab sends a ping at least once a minute.

## Protocol

Server messages are JSON arrays, `[seq, ops, edit]`.

| Op | Meaning |
| --- | --- |
| `["h", id, html]` | Replace the content of a slot. |
| `["a", id, name, value]` | Set or remove an attribute. |
| `["p", id, name, value]` | Set a property of an input. |
| `["w", id, part]` | Show the content or the fallback of a boundary. |
| `["d", html]` | Add tags to the `<head>`. |

`{"gone":true}` tells the browser to reload, and `{"pong":true}` answers a ping.

The browser sends `hello`, `event`, and `ping`.
Each names the last message it applied.

The browser numbers the edits of bound inputs and sends the last number with every message.
`edit` returns the last number that R received.
The browser keeps the text of an input with a newer edit, so a slow answer never removes what the user typed.

`data-ch-on` lists the events of an element, such as `input:b:d300`.
`p` prevents the default, `s` stops the propagation, `d300` waits 300 ms, and `b` marks a binding.
New HTML sets the state of a bound input even when its attributes stay the same, because another signal may own the element now.

The browser closes a socket when a ping gets no reply before the next one.
It counts replies and not seconds, because a background tab runs its timers once a minute.

A slot that renders again reuses its ids, so an old click could reach a new handler.
chime therefore stores the message after which each handler is visible, and runs the one the user saw.

## Security

- chime escapes all text and attribute values.
  `htmltools::HTML()` is the only way around it.
- URLs that start with `javascript:` become `#`.
- An event can only name a handler that the page rendered.
- The socket accepts the page's own host, and those in the option `chime.origins`.
  `doorbell::route_websocket(origins = )` compares with a fixed list, and chime learns its host from each request.
- Every server answers `/_chime`, without the layers of the app.
  When a browser names its page, chime runs the layers of that page's route, on the first connection and on every later one.
  A refusal makes the browser load the page again, which shows the sign-in page.
- An open socket outlives a sign-out until `reload_pages()` closes it.
- A socket that does not send `hello` in five seconds closes, and `hello` can have 1000 bytes.
- chime rejects JSON with more than 32 levels before yyjsonr reads it.
  yyjsonr recurses for every level, and a full C stack ends R.
- Options limit the number of open pages, the message size, and the backlog.

## Gaps

- chime does not wait for resources before the first response, so search engines see fallbacks.
- State stays in one R process.
  A restart ends every open page, and the browser reloads.
- No client-side navigation between pages, no file uploads over the socket, no CSRF token for plain forms.
- The first read of a chain of more than about 200 lazy memos is an error. Read them as you build them, and the limit does not apply.
