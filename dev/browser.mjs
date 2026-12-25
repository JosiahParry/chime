// Drives the examples in headless Chromium over the DevTools protocol.
// Usage: node dev/browser.mjs [path to a Chromium binary]
import { spawn } from "node:child_process";
import { globSync, mkdtempSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";

const chrome =
  process.argv[2] ??
  globSync(join(homedir(), "Library/Caches/ms-playwright/chromium_headless_shell-*/*/*headless*shell")).at(-1);
const shots = process.env.SHOTS;
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const children = [];
let failures = 0;
const check = (what, ok, detail = "") => {
  if (!ok) failures++;
  console.log(`${ok ? "ok  " : "FAIL"} ${what}${ok ? "" : ` ${JSON.stringify(detail)}`}`);
};

const until = async (test, ms = 15000) => {
  for (const end = Date.now() + ms; Date.now() < end; await sleep(20)) {
    const value = await test();
    if (value) return value;
  }
  return false;
};

const start = (command, args, pattern) =>
  new Promise((resolve, reject) => {
    const child = spawn(command, args);
    children.push(child);
    let out = "";
    const read = (data) => {
      out += data;
      const found = out.match(pattern);
      if (found) resolve(found[1]);
    };
    child.stdout.on("data", read);
    child.stderr.on("data", read);
    child.on("exit", () => reject(new Error(out)));
  });

// Run an example that has its own router on a free port.
const serveRouter = (name) =>
  start(
    "Rscript",
    [
      "-e",
      `serve <- function(app, ...) { s <- doorbell::serve(app, port = 0, block = FALSE); cat("URL:", s$url(), "\\n"); while (TRUE) later::run_now(1) }; source("inst/examples/${name}.R", local = TRUE)`,
    ],
    /URL: (\S+)/
  );

// Run an example on a free port.
const serve = (name) =>
  start(
    "Rscript",
    [
      "-e",
      `library(chime); run_app <- function(...) { s <- chime::run_app(..., port = 0, block = FALSE); cat("URL:", s$url(), "\\n"); while (TRUE) later::run_now(1) }; source("inst/examples/${name}.R", local = TRUE)`,
    ],
    /URL: (\S+)/
  );

const debuggerUrl = await start(
  chrome,
  ["--remote-debugging-port=0", "--no-first-run", `--user-data-dir=${mkdtempSync(join(tmpdir(), "chime-"))}`, "about:blank"],
  /DevTools listening on (\S+)/
);
const ws = new WebSocket(debuggerUrl);
await new Promise((resolve) => (ws.onopen = resolve));
let id = 0;
const waiting = new Map();
const consoleErrors = [];
ws.onmessage = ({ data }) => {
  const message = JSON.parse(data);
  if (message.id) waiting.get(message.id)(message);
  if (message.method === "Runtime.exceptionThrown") consoleErrors.push(message.params.exceptionDetails.text);
  if (message.method === "Runtime.consoleAPICalled" && message.params.type === "error") consoleErrors.push(message.params.args.map((a) => a.value ?? a.description).join(" "));
};
const cdp = (method, params = {}, sessionId) =>
  new Promise((resolve) => {
    waiting.set(++id, (message) => resolve(message.result ?? message));
    ws.send(JSON.stringify({ id, method, params, sessionId }));
  });

const open = async (url, { setup = "", ready = "connected" } = {}) => {
  const { targetId } = await cdp("Target.createTarget", { url: "about:blank" });
  const { sessionId } = await cdp("Target.attachToTarget", { targetId, flatten: true });
  const call = (method, params) => cdp(method, params, sessionId);
  await call("Runtime.enable");
  await call("Page.enable");
  if (setup) await call("Page.addScriptToEvaluateOnNewDocument", { source: setup });
  await call("Page.navigate", { url });
  const run = async (expression) => {
    const { result, exceptionDetails } = await call("Runtime.evaluate", { expression, returnByValue: true, awaitPromise: true });
    if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? expression);
    return result.value;
  };
  const page = {
    call,
    run,
    text: (selector) => run(`document.querySelector(${JSON.stringify(selector)})?.textContent`),
    click: async (selector) => {
      const point = await run(`(() => { const r = document.querySelector(${JSON.stringify(selector)}).getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]; })()`);
      for (const type of ["mousePressed", "mouseReleased"]) {
        await call("Input.dispatchMouseEvent", { type, x: point[0], y: point[1], button: "left", clickCount: 1 });
      }
    },
    type: async (text) => {
      for (const key of text) await call("Input.dispatchKeyEvent", { type: "char", text: key });
    },
    press: async (key, code, vk) => {
      for (const type of ["keyDown", "keyUp"]) {
        await call("Input.dispatchKeyEvent", { type, key, code, windowsVirtualKeyCode: vk, text: type === "keyDown" && key === "Enter" ? "\r" : undefined });
      }
    },
    shot: async (name) => {
      if (!shots) return;
      const { data } = await call("Page.captureScreenshot", {});
      writeFileSync(join(shots, `${name}.png`), Buffer.from(data, "base64"));
    },
  };
  await until(() => run(`document.documentElement?.dataset.chime === ${JSON.stringify(ready)}`));
  return page;
};

try {
  const names = ["counter", "todo", "dashboard", "basecoat"];
  const urls = Object.fromEntries(await Promise.all([...names.map(async (name) => [name, await serve(name)]), (async () => ["dom", await start("Rscript", ["dev/browser-app.R"], /URL: (\S+)/)])(), (async () => ["signIn", await serveRouter("sign-in")])()]));

  const counter = await open(urls.counter);
  check("counter renders on the server", (await counter.text("strong")) === "0");
  check("reset starts disabled", await counter.run(`document.querySelector("button").disabled`));
  await counter.click("button:nth-of-type(2)");
  check("a click patches the count", await until(async () => (await counter.text("strong")) === "1"));
  check("an attribute patch enables reset", !(await counter.run(`document.querySelector("button").disabled`)));
  for (let i = 0; i < 9; i++) await counter.click("button:nth-of-type(2)");
  check("ten fast clicks all count", await until(async () => (await counter.text("strong")) === "10"), await counter.text("strong"));
  check("show() adds its content", (await counter.text("main")).includes("a lot of clicks"));
  const latency = await counter.run(`(async () => {
    const times = [], out = document.querySelector("strong"), button = document.querySelector("button:nth-of-type(2)");
    for (let i = 0; i < 200; i++) {
      const start = performance.now(), patched = new Promise((r) => document.documentElement.addEventListener("chime:patch", r, { once: true }));
      button.click(); await patched; times.push(performance.now() - start);
    }
    times.sort((a, b) => a - b); return [times[100], times[190]];
  })()`);
  console.log(`     click to patched DOM: median ${latency[0].toFixed(2)} ms, p95 ${latency[1].toFixed(2)} ms`);

  const todo = await open(urls.todo);
  await todo.click("#draft");
  await todo.type("Milk <b>");
  check("typing enables the button", await until(() => todo.run(`!document.querySelector("form button").disabled`)));
  check("typing keeps the focus", await todo.run(`document.activeElement.id === "draft"`));
  await todo.press("Enter", "Enter", 13);
  check("submit adds an escaped row", await until(async () => (await todo.text("#todo-3 span")) === "Milk <b>"), await todo.text("ul"));
  check("submit clears the input", await until(() => todo.run(`document.querySelector("#draft").value === ""`)));
  check("submit keeps the focus", await todo.run(`document.activeElement.id === "draft"`));
  await todo.run(`document.querySelector("#todo-3").mark = 1`);
  await todo.click("#todo-1 button");
  check("remove deletes one row", await until(async () => !(await todo.text("#todo-1"))));
  check("the other rows keep their elements", await todo.run(`document.querySelector("#todo-3").mark === 1`));
  await todo.click("#todo-2 input");
  check("a checkbox changes its row", await until(() => todo.run(`document.querySelector("#todo-2").className === "done"`)));
  await todo.run(`(() => { const s = document.querySelector("select"); s.value = "done"; s.dispatchEvent(new Event("change", { bubbles: true })); })()`);
  check("a select filters the list", await until(() => todo.run(`document.querySelectorAll("li").length === 1`)));
  await todo.shot("todo");

  const dashboard = await open(urls.dashboard);
  check("fallbacks show first", /Loading.*Counting/s.test(await dashboard.run("document.body.innerText")));
  check("the table arrives", await until(async () => /5\.01/.test(await dashboard.run("document.body.innerText"))));
  check("the total arrives", await until(async () => /150 rows/.test(await dashboard.run("document.body.innerText"))));
  await dashboard.run(`(() => { const s = document.querySelector("select"); s.value = "virginica"; s.dispatchEvent(new Event("change", { bubbles: true })); })()`);
  check("a transition dims the old table", await until(() => dashboard.run(`document.querySelector(".busy")?.innerText.includes("5.01")`)));
  check("then shows the new one", await until(async () => /6\.59/.test(await dashboard.run("document.body.innerText"))));
  await dashboard.click("button");
  check("suspense shows its fallback again", await until(async () => /Counting/.test(await dashboard.run("document.body.innerText"))));
  await dashboard.shot("dashboard");

  const basecoat = await open(urls.basecoat);
  check("the stylesheet loads", await basecoat.run(`getComputedStyle(document.querySelector(".btn")).display !== "inline-block"`));
  await basecoat.click("input");
  await basecoat.type("Ada");
  await until(() => basecoat.run(`!document.querySelector(".btn").disabled`));
  await basecoat.click(".btn");
  check("a basecoat form adds a member", await until(async () => /Ada/.test(await basecoat.run("document.body.innerText"))));
  await basecoat.shot("basecoat");

  const signIn = async (page, email, password = "tulip") => {
    await page.click("input[name=email]");
    await page.type(email);
    await page.click("input[name=password]");
    await page.type(password);
    await page.click("button");
  };
  const at = (page, path) => until(() => page.run(`location.pathname + location.search === ${JSON.stringify(path)} && document.readyState === "complete" && document.documentElement.dataset.chime === ${path.startsWith("/sign-in") ? "undefined" : `"connected"`}`));
  const ann = await open(urls.signIn);
  check("a visitor lands on the sign-in page", await at(ann, "/sign-in"), await ann.run("location.href"));
  await signIn(ann, "ann@example.com", "rose");
  check("a wrong password shows a message", (await at(ann, "/sign-in?wrong=1")) && /Wrong email/.test(await ann.run("document.body.innerText")));
  await signIn(ann, "ann@example.com");
  check("the right one opens the page", (await at(ann, "/")) && /Signed in as Ann/.test(await ann.run("document.body.innerText")), await ann.run("document.body.innerText"));
  check("scripts can't read the session", (await ann.run("document.cookie")) === "");
  check("an admin sees the button", await ann.run(`document.querySelector("#clear") !== null`));
  await ann.click("input[aria-label=Notice]");
  await ann.type("Tea at four");
  await ann.press("Enter", "Enter", 13);
  check("a member posts a notice", await until(async () => /Ann: Tea at four/.test(await ann.run("document.body.innerText"))));
  await ann.shot("sign-in");
  const second = await open(urls.signIn);
  check("another tab is signed in too", (await at(second, "/")) && /Tea at four/.test(await second.run("document.body.innerText")));
  await ann.click("form[action='/sign-out'] button");
  check("signing out leaves the page", await at(ann, "/sign-in"));
  check("and signs the other tab out", await at(second, "/sign-in"), await second.run("location.href + document.documentElement.dataset.chime"));
  await signIn(second, "bo@example.com");
  check("another user does not get the admin button", (await at(second, "/")) && (await second.run(`document.querySelector("#clear") === null`)));
  // The session ends while the tab is offline.
  await second.run(`(() => { const send = WebSocket.prototype.send; WebSocket.prototype.send = function (x) { window.socket = this; return send.call(this, x); }; })()`);
  await second.click("input[aria-label=Notice]");
  await second.type("x");
  await until(() => second.run("!!window.socket"));
  await second.call("Network.enable");
  await second.call("Network.clearBrowserCookies");
  // The page reloads itself at most once in five seconds.
  await sleep(5000);
  await second.run("window.socket.close()");
  check("a lost session leads back to the sign-in page", await at(second, "/sign-in"), await second.run("location.href + document.documentElement.dataset.chime"));

  // dev/browser-app.R covers what the examples do not.
  const dom = await open(urls.dom);
  await dom.click("#inside");
  await dom.type("abcdef");
  await until(async () => (await dom.text("#echo")) === "abcdef");
  await dom.run(`document.querySelector("#inside").setSelectionRange(2, 4)`);
  await dom.run(`document.querySelector("#rerender").dispatchEvent(new MouseEvent("click", { bubbles: true }))`);
  check("a slot renders again around an input", await until(async () => (await dom.text("#runs")) === "2"), await dom.text("#runs"));
  check(
    "the input keeps focus, cursor and text",
    await dom.run(`(() => { const e = document.activeElement; return e.id === "inside" && e.selectionStart === 2 && e.selectionEnd === 4 && e.value === "abcdef"; })()`)
  );
  await dom.run(`document.querySelector("#row-3 input").focus()`);
  await dom.run(`document.querySelector("#reverse").dispatchEvent(new MouseEvent("click", { bubbles: true }))`);
  const order = () => dom.run(`[...document.querySelectorAll("tr")].map((e) => e.id.slice(4)).join("")`);
  check("rows of a table move", await until(async () => (await order()) === "54321"), await order());
  check("a moved row keeps the focus", await dom.run(`document.activeElement.closest("tr")?.id === "row-3"`));
  const random = async () => {
    for (let i = 0; i < 40; i++) {
      await dom.run(`(async () => { const p = new Promise((r) => document.documentElement.addEventListener("chime:patch", r, { once: true })); document.querySelector("#shuffle").click(); await Promise.race([p, new Promise((r) => setTimeout(r, 300))]); })()`);
      const [seen, wanted] = [await order(), await dom.text("#order")];
      if (seen !== wanted) return [seen, wanted];
    }
    return true;
  };
  const shuffled = await random();
  check("40 random list changes match the server", shuffled === true, shuffled);
  await dom.click("#grow");
  check("a slot inside an svg makes svg elements", await until(() => dom.run(`[...document.querySelectorAll("circle")].length === 2 && document.querySelectorAll("circle")[1] instanceof SVGCircleElement`)));
  await dom.click("#stopped");
  await dom.click("#link");
  check("prevent_default() keeps the page", await until(async () => (await dom.text("#log")) === "inner link"), await dom.text("#log"));
  await dom.click("#search");
  await dom.type("quick");
  await dom.press("Enter", "Enter", 13);
  check("a key sends delayed input first", await until(async () => (await dom.text("#found")) === "quick"), await dom.text("#found"));
  check("debounce() sends one event", (await dom.text("#searches")) === "1", await dom.text("#searches"));

  const send = (selector, type, init = "{}") =>
    dom.run(`document.querySelector(${JSON.stringify(selector)}).dispatchEvent(new Event(${JSON.stringify(type)}, ${init}))`);
  for (let i = 0; i < 10; i++) {
    await send("#typed", "keydown", "{ bubbles: true }");
    await sleep(20);
  }
  await until(async () => (await dom.text("#keys")) !== "0");
  check("debounce() delays keydown", (await dom.text("#keys")) === "1", await dom.text("#keys"));

  await dom.run(`document.querySelector("#around").scrollIntoView()`);
  for (const id of ["found", "left", "right", "left", "right"]) {
    const point = await dom.run(`(() => { const r = document.querySelector("#${id}").getBoundingClientRect(); return [r.x + 5, r.y + 5]; })()`);
    await dom.call("Input.dispatchMouseEvent", { type: "mouseMoved", x: point[0], y: point[1] });
  }
  await until(async () => (await dom.text("#entered")) !== "0");
  await sleep(200);
  check("on_mouseenter ignores children", (await dom.text("#entered")) === "1", await dom.text("#entered"));

  await dom.click("#data");
  check("event$data keeps names that start with ch", await until(async () => (await dom.text("#names")) === "choice chX"), await dom.text("#names"));

  await dom.click("#describe");
  check("a tag in the head updates", await until(() => dom.run(`document.querySelector("meta[name=description]").content === "second"`)));
  check("a slot adds a tag to the head", await until(() => dom.run(`[...document.head.querySelectorAll("style")].some((e) => e.textContent.includes("#late"))`)));

  await dom.click("#clash-dataset");
  await dom.type("iris");
  await send("#round", "click", "{ bubbles: true }");
  await until(() => dom.run(`document.querySelector("#clash input").value === "1"`));
  check(
    "a form with an input named id keeps its text and focus",
    await dom.run(`(() => { const e = document.activeElement; return e.name === "dataset" && e.value === "iris"; })()`)
  );
  await dom.press("Enter", "Enter", 13);
  check("a form with inputs named like DOM properties submits", await until(async () => (await dom.text("#posted")) === "iris"), await dom.text("#posted"));

  await dom.click("#plans");
  await until(() => dom.run(`document.querySelectorAll("#plan option").length === 3`));
  check("late options keep the value of a select", await dom.run(`document.querySelector("#plan").value === "b"`));
  await dom.run(`(() => { const s = document.querySelector("#plan"); s.value = "c"; s.dispatchEvent(new Event("change", { bubbles: true })); })()`);
  await send("#plans", "click", "{ bubbles: true }");
  await until(() => dom.run(`document.querySelectorAll("#plan option").length === 6`));
  check("more options keep what the user chose", await dom.run(`document.querySelector("#plan").value === "c"`));

  await dom.click("#shout");
  for (const key of "abcdefgh") {
    await dom.type(key);
    await sleep(110);
  }
  const shouted = () => dom.run(`document.querySelector("#shout").value`);
  check("fast typing survives a server that edits the text", await until(async () => (await shouted()) === "ABCDEFGH", 3000), await shouted());

  // A dropped connection.
  await dom.call("Network.enable");
  await dom.run(`(() => { const send = WebSocket.prototype.send; WebSocket.prototype.send = function (x) { window.socket = this; return send.call(this, x); }; })()`);
  await dom.click("#grow");
  await until(() => dom.run("!!window.socket"));
  await dom.run("window.socket.close()");
  await until(() => dom.run(`document.documentElement.dataset.chime === "reconnecting"`));
  await dom.click("#grow");
  check("a click while offline arrives later", await until(() => dom.run(`document.querySelectorAll("circle").length === 4`)));
  check("the page kept its state", (await dom.text("#echo")) === "abcdef");
  // Each tick of the ping timer stands for a minute in a background tab.
  const background = await open(urls.counter, {
    setup: `(() => {
      let ahead = 0, now = Date.now, every = window.setInterval, Socket = window.WebSocket;
      Date.now = () => now() + ahead;
      window.setInterval = (run, ms) => every(() => { ahead += 60000; run(); }, ms === 20000 ? 200 : ms);
      window.sockets = 0;
      window.WebSocket = class extends Socket { constructor(...args) { super(...args); window.sockets++; } };
    })()`,
  });
  await sleep(2000);
  check("a background tab keeps its connection", (await background.run("window.sockets")) === 1, await background.run("window.sockets"));

  const large = await open(urls.dom + "/large");
  check("a patch over the limit reaches a new page", await until(() => large.run(`document.querySelector("#large")?.textContent.length === 1200000`)));

  // The page is gone, and it reloaded a moment ago.
  const closed = await open(urls.counter, {
    ready: "closed",
    setup: `sessionStorage.setItem("chime-reload", String(Date.now())); { const send = WebSocket.prototype.send; WebSocket.prototype.send = function (x) { return send.call(this, x.replace(/"page":"[0-9a-f]+"/, '"page":"0"')); }; }`,
  });
  check("a page that cannot reload says so", await until(() => closed.run(`!!document.querySelector(".chime-closed[role=alert]")`)));
  check("no errors in the browser console", consoleErrors.length === 0, consoleErrors);

  const split = await open(urls.dom + "/split");
  await split.click("button");
  check("a slot the parser split logs an error", await until(() => consoleErrors.some((text) => text.includes("cannot update slot"))), consoleErrors);
} catch (error) {
  failures++;
  console.error(error);
} finally {
  children.forEach((child) => child.kill("SIGKILL"));
  process.exit(failures ? 1 : 0);
}
