/* chime: applies patches from the server and sends events to it.
 *
 * <!--c:ID--> and <!--/c:ID--> surround the content of a slot, a list, a row or
 * a boundary. data-ch gives an element its id, and data-ch-on lists its events.
 * R/page.R describes the patches. */
(() => {
  "use strict";

  const script = document.currentScript;
  const pageId = script.dataset.chimePage;
  const root = document.documentElement;

  const starts = new Map(); // id -> opening comment
  const elements = new Map(); // id -> element
  const hidden = new Map(); // boundary id -> <template>
  const listening = new Set();
  const bound = new WeakMap(); // <select> -> the values of its signal
  const edits = new WeakMap(); // input -> number of its last edit
  let edit = 0;
  let received = 0; // the last edit the server knew when it sent the patches

  // Nodes -------------------------------------------------------------------

  // An input named "id" or "attributes" hides that property of its <form>, so
  // read these from the prototypes.
  const getter = (type, name) => {
    const { get } = Object.getOwnPropertyDescriptor(type.prototype, name);
    return (node) => get.call(node);
  };
  const nodeType = getter(Node, "nodeType");
  const nodeName = getter(Node, "nodeName");
  const firstChild = getter(Node, "firstChild");
  const nextSibling = getter(Node, "nextSibling");
  const parentNode = getter(Node, "parentNode");
  const childNodes = getter(Node, "childNodes");
  const isConnected = getter(Node, "isConnected");
  const localName = getter(Element, "localName");
  const namespaceURI = getter(Element, "namespaceURI");
  const attributes = getter(Element, "attributes");
  const method = (type, name) => (node, ...args) => type.prototype[name].call(node, ...args);
  const getAttribute = method(Element, "getAttribute");
  const hasAttribute = method(Element, "hasAttribute");
  const closest = method(Element, "closest");
  const insertBefore = method(Node, "insertBefore");
  const removeChild = method(Node, "removeChild");

  // Index -------------------------------------------------------------------

  const isHidden = (node) =>
    nodeType(node) === 1 && localName(node) === "template" && hasAttribute(node, "data-ch-hidden");

  const visit = (node, found) => {
    found(node);
    for (let child = firstChild(node); child; child = nextSibling(child)) visit(child, found);
    if (isHidden(node)) visit(node.content, found);
  };

  const commentId = (node) =>
    nodeType(node) === 8 && node.data.startsWith("c:") ? node.data.slice(2) : null;

  const add = (top) =>
    visit(top, (node) => {
      const slot = commentId(node);
      if (slot) starts.set(slot, node);
      if (nodeType(node) !== 1) return;
      const id = getAttribute(node, "data-ch");
      if (id) elements.set(id, node);
      if (isHidden(node)) hidden.set(getAttribute(node, "data-ch-hidden"), node);
      applyValue(node);
      for (const spec of eventSpecs(node)) listen(spec[0]);
    });

  const forget = (top) =>
    visit(top, (node) => {
      const slot = commentId(node);
      if (slot && starts.get(slot) === node) starts.delete(slot);
      if (nodeType(node) !== 1) return;
      const id = getAttribute(node, "data-ch");
      if (elements.get(id) === node) elements.delete(id);
      const boundary = getAttribute(node, "data-ch-hidden");
      if (hidden.get(boundary) === node) hidden.delete(boundary);
    });

  const remove = (node) => {
    forget(node);
    removeChild(parentNode(node), node);
  };

  // The nodes between two comments.
  const between = (start, end) => {
    const nodes = [];
    for (let node = nextSibling(start); node !== end; node = nextSibling(node)) nodes.push(node);
    return nodes;
  };

  const endOf = (id) => {
    const text = "/c:" + id;
    const start = starts.get(id);
    let node = start;
    while (node && !(nodeType(node) === 8 && node.data === text)) node = nextSibling(node);
    if (start && !node) {
      console.error(
        `chime cannot update slot ${id}, because the browser moved a part of it. ` +
          "Check for a <tr> directly in a <table>, or a block element in a <p>.",
        parentNode(start)
      );
    }
    return node;
  };

  // Patches -----------------------------------------------------------------

  // An SVG child must be parsed inside an <svg>, or it becomes an HTML element.
  const parse = (html, parent) => {
    const template = document.createElement("template");
    const svg = namespaceURI(parent) === "http://www.w3.org/2000/svg" && localName(parent) !== "foreignObject";
    template.innerHTML = svg ? `<svg>${html}</svg>` : html;
    if (!svg) return template.content;
    const content = document.createDocumentFragment();
    content.append(...template.content.firstChild.childNodes);
    return content;
  };

  // Reuse an old node when it is the same type of node with the same identity,
  // so inputs keep their focus, cursor and scroll position.
  const matches = (a, b) =>
    nodeType(a) === nodeType(b) &&
    nodeName(a) === nodeName(b) &&
    (nodeType(a) === 8 ? a.data === b.data : identity(a) === identity(b));

  const identity = (node) => (nodeType(node) === 1 && getAttribute(node, "id")) || "";

  const morphChildren = (parent, before, end, fresh) => {
    let old = before ? nextSibling(before) : firstChild(parent);
    for (const node of [...fresh]) {
      let match = old;
      // Look ahead, so one removed element does not rebuild its siblings.
      for (let i = 0; match && match !== end && !matches(match, node); i++) {
        match = i < 8 ? nextSibling(match) : null;
      }
      if (match && match !== end) {
        while (old !== match) {
          const next = nextSibling(old);
          remove(old);
          old = next;
        }
        old = nextSibling(match);
        morph(match, node);
      } else {
        insertBefore(parent, node, old);
        add(node);
      }
    }
    while (old && old !== end) {
      const next = nextSibling(old);
      remove(old);
      old = next;
    }
  };

  const morph = (old, fresh) => {
    if (nodeType(old) !== 1) {
      if (old.data !== fresh.data) old.data = fresh.data;
      if (commentId(old)) starts.set(commentId(old), old);
      return;
    }
    if (localName(old) === "script" || isHidden(old)) {
      const next = document.importNode(fresh, true);
      forget(old);
      old.replaceWith(next);
      add(next);
      return;
    }
    const oldId = getAttribute(old, "data-ch");
    if (elements.get(oldId) === old) elements.delete(oldId);
    for (const { name } of [...attributes(old)]) {
      if (!hasAttribute(fresh, name)) setAttribute(old, name, null);
    }
    for (const { name, value } of [...attributes(fresh)]) {
      if (getAttribute(old, name) !== value) setAttribute(old, name, value);
    }
    const id = getAttribute(old, "data-ch");
    if (id) elements.set(id, old);
    for (const spec of eventSpecs(old)) listen(spec[0]);
    if (localName(old) === "textarea") {
      if (old.defaultValue !== fresh.defaultValue) {
        old.defaultValue = fresh.defaultValue;
        setProperty(old, "value", fresh.defaultValue);
      }
      return;
    }
    morphChildren(old, null, null, childNodes(fresh));
    // After the children, because a <select> needs its options.
    applyValue(old);
  };

  const setAttribute = (element, name, value) => {
    if (value === null) Element.prototype.removeAttribute.call(element, name);
    else Element.prototype.setAttribute.call(element, name, value === true ? "" : value);
    if (localName(element) === "form") return;
    // The attribute only sets the first state of these.
    if (name === "value" && "value" in element && element.localName !== "li") setProperty(element, name, value ?? "");
    if (name === "checked" || name === "selected") setProperty(element, name, value !== null);
  };

  // The user changed this input after the server computed its patches. The
  // server receives that change next, so keep what the user sees.
  const isEdited = (element) => (edits.get(element) ?? 0) > received || hasTimer(element);

  const hasTimer = (element) => {
    const pending = timers.get(element);
    return !!(pending?.input || pending?.change);
  };

  const applyValue = (element) => {
    const value = getAttribute(element, "data-ch-value");
    if (value) setProperty(element, "value", JSON.parse(value));
  };

  const select = (element) => {
    const values = bound.get(element);
    for (const option of element.options) option.selected = values.includes(option.value);
  };

  // New options change the choice, so make it again.
  const selectAround = (node) => {
    const element = nodeType(node) === 1 && closest(node, "select");
    if (bound.has(element)) select(element);
  };

  const setProperty = (element, name, value) => {
    if (isEdited(element)) return;
    if (localName(element) === "select" && name === "value") {
      bound.set(element, [].concat(value));
      select(element);
    } else if (element[name] !== value) {
      element[name] = value;
    }
  };

  const patchList = (id, order, added) => {
    const start = starts.get(id);
    const end = endOf(id);
    if (!end) return;
    const parent = parentNode(start);
    const fresh = new Map(added);
    const keep = new Set(order);

    for (let node = nextSibling(start); node !== end; ) {
      const row = commentId(node);
      const rowEnd = endOf(row);
      const next = nextSibling(rowEnd);
      if (!keep.has(row)) {
        between(node, rowEnd).forEach(remove);
        remove(node);
        removeChild(parentNode(rowEnd), rowEnd);
      }
      node = next;
    }
    let cursor = nextSibling(start);
    order.forEach((row, i) => {
      if (fresh.has(row)) {
        const content = parse(fresh.get(row), parent);
        const nodes = [...content.childNodes];
        insertBefore(parent, content, cursor);
        nodes.forEach(add);
        return;
      }
      const first = starts.get(row);
      const last = endOf(row);
      if (first === cursor) {
        cursor = nextSibling(last);
        return;
      }
      // When the next row is already in place, the one at the cursor moved away.
      const blocker = commentId(cursor);
      const blockerEnd = endOf(blocker);
      if (blockerEnd && nextSibling(blockerEnd) === first) {
        const moved = [cursor, ...between(cursor, blockerEnd), blockerEnd];
        cursor = nextSibling(last);
        moved.forEach((node) => insertBefore(parent, node, end));
        if (cursor === end) cursor = moved[0];
        return;
      }
      [first, ...between(first, last), last].forEach((node) => insertBefore(parent, node, cursor));
    });
    selectAround(parent);
  };

  // Exchange the visible part of a boundary with the one in its <template>.
  const swap = (id, part) => {
    const template = hidden.get(id);
    const end = endOf(id);
    if (!end || !template || template.dataset.chShown === part) return;
    const start = starts.get(id);
    const visible = between(start, end);
    end.before(...template.content.childNodes);
    template.content.append(...visible);
    template.dataset.chShown = part;
    selectAround(parentNode(start));
  };

  const loadHead = (html) => {
    for (const node of [...parse(html, document.head).children]) {
      if (node.localName === "title") {
        document.title = node.textContent;
        continue;
      }
      const url = node.getAttribute("src") || node.getAttribute("href");
      const known = [...document.head.children].some(
        (old) => url && (old.getAttribute("src") || old.getAttribute("href")) === url
      );
      if (known) continue;
      // A script from innerHTML never runs, so copy it.
      const copy = document.createElement(node.localName);
      for (const { name, value } of node.attributes) copy.setAttribute(name, value);
      copy.textContent = node.textContent;
      copy.async = false;
      const old = elements.get(node.dataset.ch);
      if (old && document.head.contains(old)) remove(old);
      document.head.append(copy);
      add(copy);
    }
  };

  const patches = {
    h(id, html) {
      const start = starts.get(id);
      const end = endOf(id);
      if (!end) return;
      const parent = parentNode(start);
      morphChildren(parent, start, end, parse(html, nodeType(parent) === 1 ? parent : root).childNodes);
      selectAround(parent);
    },
    a(id, name, value) {
      const element = elements.get(id);
      if (element) setAttribute(element, name, value);
    },
    p(id, name, value) {
      const element = elements.get(id);
      if (element) setProperty(element, name, value);
    },
    l: patchList,
    w: swap,
    d: loadHead,
  };

  // Moving a focused element blurs it, so put the focus and the cursor back.
  const keepFocus = (change) => {
    const active = document.activeElement;
    let cursor = null;
    try {
      cursor = [active.selectionStart, active.selectionEnd, active.selectionDirection];
    } catch {}
    change();
    if (!active || active === document.body || active === document.activeElement || !isConnected(active)) return;
    active.focus({ preventScroll: true });
    if (cursor && cursor[0] !== null) {
      try {
        active.setSelectionRange(...cursor);
      } catch {}
    }
  };

  // Events ------------------------------------------------------------------

  const eventSpecs = (element) =>
    (getAttribute(element, "data-ch-on") || "").split(" ").filter(Boolean).map((spec) => spec.split(":"));

  const timers = new WeakMap(); // element -> { event type: timer }
  const ownData = new Set(["ch", "chOn", "chValue", "chHidden", "chShown"]);

  const chosen = (select) => [...select.selectedOptions].map((option) => option.value);

  // An SVG element has a dataset too. A <form> can hide its own.
  const dataset = (element) =>
    localName(element) === "form" ? getter(HTMLElement, "dataset")(element) : element.dataset;

  const describe = (event, element) => {
    const target = "value" in event.target ? event.target : element;
    const out = {
      type: event.type,
      value: null,
      checked: typeof target.checked === "boolean" ? target.checked : null,
      key: event.key ?? null,
      alt: !!event.altKey,
      ctrl: !!event.ctrlKey,
      meta: !!event.metaKey,
      shift: !!event.shiftKey,
      data: {},
    };
    if (localName(target) === "select" && target.multiple) {
      out.value = chosen(target);
    } else if (typeof target.value === "string" && target.type !== "file") {
      out.value = target.value;
    }
    for (const [name, value] of Object.entries(dataset(element))) {
      if (!ownData.has(name)) out.data[name] = value;
    }
    if (event.type === "submit") {
      out.form = {};
      const data = new FormData(event.target, event.submitter);
      for (const name of new Set(data.keys())) {
        const values = data.getAll(name).filter((value) => typeof value === "string");
        out.form[name] = values.length === 1 ? values[0] : values;
      }
    }
    return out;
  };

  const handle = (event) => {
    for (let element = event.target; element && nodeType(element) === 1; element = parentNode(element)) {
      // This listener sees events that do not bubble. They belong to the target.
      if (!event.bubbles && element !== event.target) break;
      const spec = eventSpecs(element).find((spec) => spec[0] === event.type);
      if (!spec) continue;
      const [type, ...flags] = spec;
      const handler = getAttribute(element, "data-ch") + ":" + type;
      if (flags.includes("p")) event.preventDefault();

      const delay = flags.find((flag) => flag[0] === "d");
      const message = () => ({ type: "event", handler, event: describe(event, element) });
      const pending = timers.get(element) || {};
      timers.set(element, pending);
      if (delay) {
        clearTimeout(pending[type]?.timer);
        const flush = () => {
          delete pending[type];
          send(message());
        };
        pending[type] = { flush, timer: setTimeout(flush, Number(delay.slice(1))) };
      } else {
        send(message());
      }
      if (flags.includes("s")) {
        event.stopPropagation();
        break;
      }
    }
  };

  // These events end an input, so send what it delayed first. Their handlers
  // then see the current value. An event never ends its own delay.
  const flushDelayed = (event) => {
    const ends = ["click", "submit", "change", "blur", "focusout"].includes(event.type) || event.key === "Enter";
    if (!ends) return;
    for (const element of document.querySelectorAll("[data-ch-on*=':d']")) {
      for (const [type, { flush, timer }] of Object.entries(timers.get(element) || {})) {
        if (type === event.type) continue;
        clearTimeout(timer);
        flush();
      }
    }
  };

  const countEdit = ({ type, target }) => {
    if (type !== "input" && type !== "change") return;
    if (!eventSpecs(target).some((spec) => spec[0] === type)) return;
    edits.set(target, ++edit);
    if (bound.has(target)) bound.set(target, chosen(target));
  };

  // Some events do not bubble, so listen while they travel down.
  const listen = (type) => {
    if (listening.has(type)) return;
    listening.add(type);
    document.addEventListener(
      type,
      (event) => {
        if (nodeType(event.target) !== 1) return;
        countEdit(event);
        flushDelayed(event);
        handle(event);
      },
      { capture: true, passive: false }
    );
  };

  // Connection --------------------------------------------------------------

  const socketUrl = new URL("socket", script.src);
  socketUrl.protocol = socketUrl.protocol.replace("http", "ws");
  socketUrl.search = "";

  let socket = null;
  let ready = false;
  let seq = 0;
  let attempts = 0;
  let unanswered = false; // whether a ping waits for a reply
  let unconfirmed = 0;
  const queue = [];

  const status = (value) => root.setAttribute("data-chime", value);

  const send = (message) => {
    message.seq = seq;
    message.edit ??= edit;
    unconfirmed = 0;
    if (ready && socket.readyState === WebSocket.OPEN) socket.send(JSON.stringify(message));
    else if (queue.length < 100) queue.push(message);
  };

  const receive = (text) => {
    const message = JSON.parse(text);
    unanswered = false;
    if (message.gone) return reload();
    if (!Array.isArray(message) || message[0] <= seq) return;
    seq = message[0];
    received = message[2];
    keepFocus(() => {
      for (const [op, ...args] of message[1]) {
        try {
          patches[op](...args);
        } catch (error) {
          console.error("chime could not apply a patch", op, args, error);
        }
      }
    });
    root.dispatchEvent(new CustomEvent("chime:patch"));
    // The server stores patches until a message from here confirms them.
    unconfirmed += text.length;
    if (unconfirmed > 100000) send({ type: "ping" });
  };

  const showClosed = () => {
    const box = document.createElement("div");
    box.className = "chime-closed";
    box.setAttribute("role", "alert");
    box.textContent = "This page stopped working. Reload it to try again.";
    Object.assign(box.style, {
      position: "fixed",
      inset: "auto 0 0 0",
      padding: "1em",
      background: "#fff",
      color: "#000",
      borderTop: "1px solid",
      textAlign: "center",
      zIndex: 2147483647,
    });
    document.body.append(box);
  };

  // The server closed the page. Load it again, but not in a loop.
  const reload = () => {
    status("closed");
    socket = null;
    const last = Number(sessionStorage.getItem("chime-reload") || 0);
    if (Date.now() - last < 5000) return showClosed();
    sessionStorage.setItem("chime-reload", String(Date.now()));
    location.reload();
  };

  // A browser hides why a socket failed. The script passes the same checks on
  // the server, so its status tells whether this visitor may still be here.
  const isRefused = async () => {
    try {
      const response = await fetch(script.src, { cache: "no-store", redirect: "manual" });
      return response.type === "opaqueredirect" || (response.status >= 400 && response.status < 500);
    } catch {
      return false;
    }
  };

  const connect = () => {
    const current = new WebSocket(socketUrl);
    socket = current;
    current.onopen = () => {
      current.send(JSON.stringify({ type: "hello", page: pageId, seq }));
      unanswered = false;
      attempts = 0;
      ready = true;
      status("connected");
      queue.splice(0).forEach(send);
    };
    current.onmessage = (event) => receive(event.data);
    current.onclose = async () => {
      if (socket !== current) return;
      if (!ready && (await isRefused())) return reload();
      ready = false;
      status("reconnecting");
      const delay = Math.min(10000, 250 * 2 ** attempts++);
      setTimeout(connect, delay * (0.75 + Math.random() / 2));
    };
  };

  // The ping confirms patches, and finds a connection that died in silence. A
  // background tab runs this once a minute, so count replies and not seconds.
  setInterval(() => {
    if (!ready) return;
    if (unanswered) return socket.close();
    unanswered = true;
    send({ type: "ping" });
  }, 20000);

  add(document.head);
  add(document.body);
  status("connecting");
  connect();
})();
