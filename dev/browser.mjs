// Drives the examples in headless Chromium over the DevTools protocol.
// Usage: node dev/browser.mjs [suite ...]
// Each suite runs in its own process and browser. CHROME is the path of another
// Chromium, and SHOTS a directory for screenshots.
import { spawn } from "node:child_process";
import { globSync, mkdtempSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";

const chrome =
  process.env.CHROME ??
  globSync(join(homedir(), "Library/Caches/ms-playwright/chromium_headless_shell-*/*/*headless*shell")).at(-1);
const shots = process.env.SHOTS;
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const alone = process.env.SUITE_ALONE !== "0";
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

// Run an app on a free port.
const serve = (path) =>
  start(
    "Rscript",
    [
      "-e",
      `serve <- function(app, ...) { s <- doorbell::serve(app, port = 0, block = FALSE); cat("URL:", s$url(), "\\n"); while (TRUE) later::run_now(1) }; source("${path}", local = TRUE)`,
    ],
    /URL: (\S+)/
  );

// Run the nth block of code in a guide on a free port.
const serveGuide = (guide, n) => start("Rscript", ["dev/serve-guide.R", guide, n], /URL: (\S+)/);

let ws;
let id = 0;
const waiting = new Map();
const consoleErrors = [];
const connect = async () => {
  const debuggerUrl = await start(
    chrome,
    ["--remote-debugging-port=0", "--no-first-run", `--user-data-dir=${mkdtempSync(join(tmpdir(), "chime-"))}`, "about:blank"],
    /DevTools listening on (\S+)/
  );
  ws = new WebSocket(debuggerUrl);
  await new Promise((resolve) => (ws.onopen = resolve));
  ws.onmessage = ({ data }) => {
    const message = JSON.parse(data);
    if (message.id) waiting.get(message.id)(message);
    if (message.method === "Runtime.exceptionThrown") consoleErrors.push(message.params.exceptionDetails.text);
    if (message.method === "Runtime.consoleAPICalled" && message.params.type === "error") consoleErrors.push(message.params.args.map((a) => a.value ?? a.description).join(" "));
  };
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
  if (ready) await until(() => run(`document.documentElement?.dataset.chime === ${JSON.stringify(ready)}`));
  return page;
};


const body = (page) => page.run("document.body.innerText");
const button = (page, text) => page.run(`[...document.querySelectorAll("button")].find((b) => (b.ariaLabel ?? b.textContent).trim() === ${JSON.stringify(text)}).click()`);
const fill = async (page, selector, text) => {
  await page.run(`document.querySelector(${JSON.stringify(selector)}).select()`);
  await page.click(selector);
  await page.run(`document.querySelector(${JSON.stringify(selector)}).select()`);
  await page.type(text);
};

const noErrors = () => check("no errors in the browser console", consoleErrors.length === 0, consoleErrors);

// Examples with a router of their own.
const urls = {};

const suites = {
  counter: async () => {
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
    if (alone) console.log(`     click to patched DOM: median ${latency[0].toFixed(2)} ms, p95 ${latency[1].toFixed(2)} ms`);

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

    // The page is gone, and it reloaded a moment ago.
    const closed = await open(urls.counter, {
      ready: "closed",
      setup: `sessionStorage.setItem("chime-reload", String(Date.now())); { const send = WebSocket.prototype.send; WebSocket.prototype.send = function (x) { return send.call(this, x.replace(/"page":"[0-9a-f]+"/, '"page":"0"')); }; }`,
    });
    check("a page that cannot reload says so", await until(() => closed.run(`!!document.querySelector(".chime-closed[role=alert]")`)));
  },

  todo: async () => {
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
  },

  dashboard: async () => {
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
  },

  basecoat: async () => {
    const basecoat = await open(urls.basecoat);
    check("the stylesheet loads", await basecoat.run(`getComputedStyle(document.querySelector(".btn")).display !== "inline-block"`));
    await basecoat.click("input");
    await basecoat.type("Ada");
    await until(() => basecoat.run(`!document.querySelector(".btn").disabled`));
    await basecoat.click(".btn");
    check("a basecoat form adds a member", await until(async () => /Ada/.test(await basecoat.run("document.body.innerText"))));
    await basecoat.shot("basecoat");
  },

  "sign-in": async () => {
    const signIn = async (page, email, password = "tulip") => {
      await page.click("input[name=email]");
      await page.type(email);
      await page.click("input[name=password]");
      await page.type(password);
      await page.click("button");
    };
    const at = (page, path) => until(() => page.run(`location.pathname + location.search === ${JSON.stringify(path)} && document.readyState === "complete" && document.documentElement.dataset.chime === ${path.startsWith("/sign-in") ? "undefined" : `"connected"`}`));
    const ann = await open(urls["sign-in"], { ready: null });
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
    const second = await open(urls["sign-in"]);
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
  },

  form: async () => {
    const form = await open(urls.form);
    check("a form starts without messages", !/Enter/.test(await body(form)));
    await fill(form, "#email", "ada");
    await form.click("#name");
    check("leaving a field shows its message", await until(async () => /Enter an email address/.test(await body(form))), await body(form));
    check("the field is marked invalid", await form.run(`document.querySelector("#email").getAttribute("aria-invalid") === "true"`));
    await form.shot("form");
    await fill(form, "#email", "ada@example.com");
    await fill(form, "#name", "Ada");
    await fill(form, "#guests", "4");
    check("correct fields enable the button", await until(() => form.run(`!document.querySelector("button").disabled`)));
    await form.click("button");
    check("the button shows the work", await until(async () => /Saving/.test(await body(form))));
    check("the form saves", await until(async () => /Booked for Ada and 4/.test(await body(form))), await body(form));
  },

  table: async () => {
    const table = await open(urls.table);
    const cells = (n) => table.run(`[...document.querySelectorAll("tbody tr")].map((r) => r.children[${n}].textContent)`);
    check("a table shows one page", (await cells(0)).length === 8);
    await button(table, "Next");
    check("Next shows the second page", await until(async () => /page 2 of 4/.test(await body(table))));
    await table.click("th:nth-child(3) button");
    await until(async () => (await cells(2))[0] === "52");
    await table.click("th:nth-child(3) button");
    check("a header sorts both ways", await until(async () => (await cells(2))[0] === "335"), await cells(2));
    await fill(table, "input", "merc");
    check("a search filters the rows", await until(async () => /7 cars, page 1 of 1/.test(await body(table))), await body(table));
    await table.shot("table");
    await fill(table, "input", "' OR 1=1 --");
    check("a search is never SQL", await until(async () => /0 cars/.test(await body(table))), await body(table));
  },

  "live-chart": async () => {
    const chart = await open(urls["live-chart"]);
    const points = (page = chart) => page.run(`document.querySelector("polyline").getAttribute("points")`);
    const other = await open(urls["live-chart"]);
    const before = await points();
    check("a chart follows the data", await until(async () => (await points()) !== before));
    check("two tabs show the same data", await until(async () => (await points()) === (await points(other))));
    await chart.shot("live-chart");
    await button(chart, "Pause");
    await until(async () => /Continue/.test(await body(chart)));
    const held = await points();
    await sleep(1200);
    check("Pause stops one tab only", held === (await points()) && held !== (await points(other)));
  },

  board: async () => {
    const [one, two] = [await open(urls.board), await open(urls.board)];
    await one.click("input");
    await one.type("Sand it");
    await one.press("Enter", "Enter", 13);
    check("a task reaches the other visitor", await until(() => two.run(`document.querySelector("section:nth-of-type(1)").innerText.includes("Sand it")`)));
    await button(two, "Move on Sand it");
    check("a move reaches the first one", await until(() => one.run(`document.querySelector("section:nth-of-type(2)").innerText.includes("Sand it")`)));
    await one.shot("board");
  },

  chat: async () => {
    const [ann1, bo] = [await open(urls.chat), await open(urls.chat)];
    for (const [page, name] of [[ann1, "Ann"], [bo, "Bo"]]) {
      await page.click("input");
      await page.type(name);
      await page.press("Enter", "Enter", 13);
      await until(async () => /Here now/.test(await body(page)));
    }
    check("the room lists both people", await until(async () => /Here now: Ann, Bo/.test(await body(ann1))), await body(ann1));
    for (let i = 1; i <= 12; i++) {
      await ann1.click("input");
      await ann1.type(`Hello ${i} <i>`);
      await ann1.press("Enter", "Enter", 13);
      await until(() => ann1.run(`document.querySelector("input").value === ""`));
    }
    check("messages reach the other person, escaped", await until(async () => /Hello 12 <i>/.test(await body(bo))), await body(bo));
    check("the newest message is in view", await bo.run(`(() => { const l = document.querySelector("ol"), r = l.firstElementChild?.getBoundingClientRect() ?? {}, b = l.getBoundingClientRect(); return r.bottom <= b.bottom + 1 && r.top >= b.top; })()`));
    await bo.shot("chat");
  },

  events: async () => {
    const [one, two] = [await open(urls.events), await open(urls.events)];
    await one.click("input");
    await one.type("Tea <b>");
    await one.press("Enter", "Enter", 13);
    const first = (page) => page.text("tbody tr td");
    for (const [name, page] of Object.entries({ "the window that ordered": one, "the other window": two })) {
      check(`${name} shows the order`, await until(async () => (await first(page)) === "Tea <b>"), await body(page));
      check(`${name} shows an alert`, await until(async () => /New order: Tea <b>/.test(await page.text("[role=alert]"))), await body(page));
    }
    const response = await fetch(new URL("/orders", urls.events), { method: "POST", headers: { "Content-Type": "application/json" }, body: '{"item":"Milk"}' });
    check("another program can order", response.ok, response.status);
    check("and every window shows it", (await until(async () => (await first(one)) === "Milk")) && (await until(async () => (await first(two)) === "Milk")), await body(two));
    const late = await open(urls.events);
    check("a new window has the earlier orders and no alert", (await late.run(`document.querySelectorAll("tbody tr").length`)) === 2 && (await late.run(`document.querySelector("[role=alert]") === null`)), await body(late));
    await two.shot("events");
  },
  theme: async () => {
    const theme = await open(urls.theme);
    const color = () => theme.run(`getComputedStyle(document.querySelector(".app")).backgroundColor`);
    check("the theme follows the computer first", (await color()) === "rgb(255, 255, 255)", await color());
    await theme.run(`(() => { const s = document.querySelector("select"); s.value = "dark"; s.dispatchEvent(new Event("change", { bubbles: true })); })()`);
    check("a choice changes the theme", await until(async () => (await color()) === "rgb(27, 27, 31)"), await color());
    await theme.shot("theme");
  },

  "slow-work": async () => {
    const slow = await open(urls["slow-work"]);
    check("slow work shows a fallback", /Simulating/.test(await body(slow)));
    await button(slow, "Clicked 0 times");
    check("the page answers during slow work", (await until(async () => /Clicked 1 times/.test(await body(slow)), 1000)) && /Simulating/.test(await body(slow)));
    check("the result arrives", await until(async () => /The mean is/.test(await slow.run(`document.querySelector("main").innerText`))));
    await slow.shot("slow-work");
  },

  upload: async () => {
    const upload = await open(urls.upload);
    await upload.run(`(() => {
      const rows = ["name,age", ...Array.from({ length: 50000 }, (_, i) => "person " + i + "," + i)];
      const files = new DataTransfer();
      files.items.add(new File([rows.join("\\n")], "people.csv", { type: "text/csv" }));
      document.querySelector("#file").files = files.files;
    })()`);
    await upload.click("button");
    check("an upload reaches its page", await until(async () => /people.csv has 50000 rows/.test(await body(upload))), await body(upload));
    check("the bar is full", (await upload.run(`document.querySelector("progress").value`)) === 1);
    await upload.shot("upload");
  },

  pages: async () => {
    const pages = await open(urls.pages);
    check("a page has its title and style", (await pages.run("document.title")) === "Species" && (await pages.run(`document.styleSheets.length > 0`)));
    await pages.click("a[href='/species/versicolor']");
    await until(() => pages.run(`location.pathname === "/species/versicolor" && document.documentElement.dataset.chime === "connected"`));
    await button(pages, "Vote (0)");
    check("a vote counts", await until(async () => /Vote \(1\)/.test(await body(pages))));
    await pages.shot("pages");
    await pages.click("a[href='/votes']");
    check("votes stay on the next page", await until(async () => /versicolor: 1/.test(await body(pages).catch(() => ""))));
  },

  ricochet: async () => {
    const ricochet = await open(urls.ricochet);
    await ricochet.click("button");
    check("the ricochet page knows its visitor", await until(async () => /Hello, Ada[\s\S]*clicked 1 times/.test(await body(ricochet))), await body(ricochet));
  },

  dom: async () => {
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


    // Bo's name stayed in the box of the next form.
    await dom.run(`document.querySelector(".steps").scrollIntoView()`);
    await dom.click(".steps textarea");
    await dom.type("text");
    await dom.click(".steps input[type=checkbox]");
    await dom.click(".steps input");
    await dom.type("Bo");
    await dom.press("Enter", "Enter", 13);
    await until(async () => (await dom.text("#second")) === "Second: ");
    check("a new component gets empty inputs", await dom.run(`(() => { const [a, b, c] = document.querySelectorAll(".steps input, .steps textarea"); return a.value === "" && !b.checked && c.value === ""; })()`));
    await dom.type("x");
    check("and its own signal", await until(async () => (await dom.text("#second")) === "Second: x"), await dom.text("#second"));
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
    const large = await open(urls.dom + "/large");
    check("a patch over the limit reaches a new page", await until(() => large.run(`document.querySelector("#large")?.textContent.length === 1200000`)));

    noErrors();

    const split = await open(urls.dom + "/split");
    await split.click("button");
    check("a slot the parser split logs an error", await until(() => consoleErrors.some((text) => text.includes("cannot update slot"))), consoleErrors);
  },
};

// The code in the guides does what the text says.
suites.guides = async () => {
  const has = (page, pattern) => until(async () => pattern.test(await body(page)));
  const [tab, all, search, lock, cart, fit, user] = await Promise.all([
    serveGuide("state", 1),
    serveGuide("state", 2),
    serveGuide("state", 3),
    serveGuide("state", 4),
    serveGuide("state", 5),
    serveGuide("slow-code", 2),
    serveGuide("slow-code", 3),
  ]);

  const [tab1, tab2] = [await open(tab), await open(tab)];
  await tab1.click("button");
  check("a signal in a component belongs to one tab", (await has(tab1, /Clicked 1/)) && /Clicked 0/.test(await body(tab2)));

  const [all1, all2] = [await open(all), await open(all)];
  await all1.click("button");
  check("a signal outside belongs to all", await has(all2, /Clicked 1/));

  const find = await open(search);
  await find.click("input");
  await find.type("ber");
  check("a component follows a signal from another", await until(() => find.run(`document.querySelectorAll("li").length === 4`)));

  const save = await open(lock);
  await save.click("button");
  check("a component follows a signal from the context", await until(() => save.run(`document.querySelectorAll("button")[1].disabled`)));

  const [cart1, cart2] = [await open(cart), await open(cart)];
  await cart1.click("button");
  check("two tabs share the cart of a visitor", await has(cart2, /In your cart: 1/), await body(cart2));

  const model = await open(fit);
  await model.click("button");
  check("an action shows its work", await has(model, /Fitting/));
  check("and its result", await has(model, /R squared: 0.83/), await body(model));

  const profile = await open(`${user}/users/7`);
  await profile.click("button");
  check("a handler that waits serves a live page", await has(profile, /User 7[\s\S]*Likes: 1/), await body(profile));
  noErrors();
};

// htmlwidgets draw again when a slot changes, also on a page that had none.
suites.widgets = async () => {
  const count = (page, selector) => page.run(`document.querySelectorAll(${JSON.stringify(selector)}).length`);
  const drawn = (page, selector, n) => until(async () => (await count(page, selector)) === n);
  const hasPart = (page) => page.run(`!!document.querySelector("script[src*='widgets.js']:not([src*='htmlwidgets.js'])")`);

  const all = await open(urls.widgets);
  check("a plotly chart draws in a slot", await drawn(all, "#chart .point", 3));
  check("a DT table draws in a slot", await drawn(all, "#table tbody tr", 3));
  check("a mapgl map draws in a slot", await drawn(all, "#map canvas", 1));
  await all.run(`document.querySelector("#still .js-plotly-plot").mark = true`);
  await all.click("button");
  check("the chart changes", await drawn(all, "#chart .point", 5), await count(all, "#chart .point"));
  check("the table changes", await drawn(all, "#table tbody tr", 5), await count(all, "#table tbody tr"));
  check("the map draws again", await drawn(all, "#map canvas", 1), await count(all, "#map canvas"));
  check("a widget that did not change stays", await all.run(`document.querySelector("#still .js-plotly-plot").mark === true`));
  await all.shot("widgets");

  for (const [path, selector, n] of [["chart", ".point", 4], ["table", "tbody tr", 4], ["map", "canvas", 1]]) {
    const late = await open(`${urls.widgets}/${path}`);
    check(`a page without a widget does not load widgets.js (${path})`, !(await hasPart(late)));
    await late.click("button");
    check(`the first widget of an open page draws (${path})`, await drawn(late, `#late ${selector}`, n), await count(late, `#late ${selector}`));
  }
};

// on_upload sends the files somebody chooses. The browser opens real files here.
suites.on_upload = async () => {
  const folder = mkdtempSync(join(tmpdir(), "chime-files-"));
  const file = (name, text) => {
    writeFileSync(join(folder, name), text);
    return join(folder, name);
  };
  const choose = async (page, selector, files) => {
    const { result } = await page.call("Runtime.evaluate", { expression: `document.querySelector(${JSON.stringify(selector)})` });
    await page.call("DOM.setFileInputFiles", { files, objectId: result.objectId });
  };
  const shows = (page, selector, text) => until(async () => (await page.text(selector)) === text);
  const hasPart = (page) => page.run(`!!document.querySelector("script[src*='/upload.js']")`);

  const page = await open(urls.on_upload);
  const rows = ["name,age", ...Array.from({ length: 50000 }, (_, i) => `person ${i},${i}`)];
  await choose(page, "#csv", [file("people.csv", rows.join("\n"))]);
  check("a file reaches its handler", await shows(page, "#rows", "50000 rows"), await page.text("#rows"));
  const progress = () => page.run(`document.querySelector("[role=progressbar]").getAttribute("aria-valuenow")`);
  check("the progress bar is full", (await progress()) === "100", await progress());
  await choose(page, "#csv", [file("two.csv", "x\n1\n2")]);
  check("a second file does too", await shows(page, "#rows", "2 rows"), await page.text("#rows"));
  await choose(page, "#many", [file("a.txt", "a"), file("é b.txt", "b")]);
  check("a handler around the input gets every file", await shows(page, "#names", "a.txt, é b.txt"), await page.text("#names"));
  await page.shot("on_upload");

  const failWith = (status) => page.run(`{ const real = window.fetch; window.fetch = (url, options) => { window.fetch = real; return ${status ? `Promise.resolve(new Response("", { status: ${status} }))` : "Promise.reject(new TypeError())"}; }; }`);
  await failWith(null);
  await choose(page, "#csv", [file("lost.csv", "x\n1")]);
  check("on_upload_error learns of a lost connection", await shows(page, "#names", "lost.csv failed"), await page.text("#names"));
  await failWith(413);
  await choose(page, "#csv", [file("large.csv", "x\n1")]);
  check("and of a refusal", await shows(page, "#names", "large.csv failed 413"), await page.text("#names"));
  const problem = () => page.run(`document.querySelector("#many").validationMessage`);
  await failWith(500);
  await choose(page, "#many", [file("c.txt", "c")]);
  check("without a handler the input shows a message", await until(async () => (await problem()) === "c.txt did not upload. Choose it again."), await problem());
  await choose(page, "#many", [file("c.txt", "c")]);
  check("the same file can go again", await until(async () => /^c.txt,/.test(await page.text("#names")) && (await problem()) === ""), await page.text("#names"));

  const late = await open(`${urls.on_upload}/late`);
  check("a page without an on_upload does not load upload.js", !(await hasPart(late)));
  await late.click("button");
  await until(() => hasPart(late));
  await until(() => late.run(`!!document.querySelector("#file")`));
  await choose(late, "#file", [file("five.txt", "12345")]);
  check("an input that arrives later uploads too", await shows(late, "#size", "5"), await late.text("#size"));
};

const [suite, more] = process.argv.slice(2);
if (suite && !more) {
  try {
    if (!suites[suite]) throw new Error(`There is no suite "${suite}".`);
    const example = suite === "upload" ? "inst/skills/chime/upload.R" : `inst/examples/${suite}.R`;
    const own = { dom: "dev/browser-app.R", widgets: "dev/widgets-app.R", on_upload: "dev/upload-app.R" }[suite];
    if (suite !== "guides") urls[suite] = await (own ? start("Rscript", [own], /URL: (\S+)/) : serve(example));
    await connect();
    await suites[suite]();
    if (suite !== "dom" && suite !== "guides") noErrors();
  } catch (error) {
    failures++;
    console.error(error);
  } finally {
    children.forEach((child) => child.kill("SIGKILL"));
    process.exit(failures ? 1 : 0);
  }
}

// Several suites at once, four at a time.
const names = suite ? process.argv.slice(2) : Object.keys(suites);
const failed = [];
await Promise.all(
  Array.from({ length: 4 }, async () => {
    while (names.length) {
      const name = names.shift();
      const child = spawn(process.execPath, [process.argv[1], name], { env: { ...process.env, SUITE_ALONE: "0" } });
      let out = "";
      child.stdout.on("data", (data) => (out += data));
      child.stderr.on("data", (data) => (out += data));
      const code = await new Promise((resolve) => child.on("exit", resolve));
      if (code) failed.push(name);
      console.log(`${name}\n${out}`);
    }
  })
);
console.log(failed.length ? `Failed: ${failed.join(", ")}` : "All suites passed.");
process.exit(failed.length ? 1 : 0);
