// Measures the same app in chime and Shiny, in headless Chromium.
// Usage: node dev/shiny/measure.mjs
import { spawn } from "node:child_process";
import { globSync, mkdtempSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";

const chrome =
  process.env.CHROME ??
  globSync(join(homedir(), "Library/Caches/ms-playwright/chromium_headless_shell-*/*/*headless*shell")).at(-1);
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const median = (x) => [...x].sort((a, b) => a - b)[Math.floor(x.length / 2)];
const children = [];

const start = (command, args, pattern) =>
  new Promise((resolve, reject) => {
    const child = spawn(command, args);
    children.push(child);
    child.log = "";
    const read = (data) => {
      child.log += data;
      const found = child.log.match(pattern);
      if (found) resolve([found[1], child]);
    };
    child.stdout.on("data", read);
    child.stderr.on("data", read);
    child.on("exit", () => reject(new Error(child.log)));
  });

// Print the size of the R heap four times a second.
const report = `report <- function() { cat("MB", sum(gc(full = TRUE)[, 2]), "\\n"); later::later(report, 0.25) }; report();`;
const apps = {
  chime: `${report} library(chime); run_app <- function(...) chime::run_app(..., port = 8461, block = TRUE); source("dev/shiny/chime.R", local = TRUE)`,
  shiny: `${report} shiny::runApp(source("dev/shiny/shiny.R")$value, port = 8462, launch.browser = FALSE)`,
};
const pattern = { chime: /Serving on <?(http[^\s>]+)/, shiny: /Listening on (\S+)/ };

const [debuggerUrl] = await start(
  chrome,
  ["--remote-debugging-port=0", "--no-first-run", `--user-data-dir=${mkdtempSync(join(tmpdir(), "chime-"))}`, "about:blank"],
  /DevTools listening on (\S+)/
);
const ws = new WebSocket(debuggerUrl);
await new Promise((resolve) => (ws.onopen = resolve));
let id = 0;
const waiting = new Map();
const listeners = new Map();
ws.onmessage = ({ data }) => {
  const message = JSON.parse(data);
  if (message.id) waiting.get(message.id)(message.result);
  else listeners.get(message.sessionId)?.(message);
};
const cdp = (method, params = {}, sessionId) =>
  new Promise((resolve) => {
    waiting.set(++id, resolve);
    ws.send(JSON.stringify({ id, method, params, sessionId }));
  });

// The time and the traffic until the table shows its first rows.
const open = async (url) => {
  const { browserContextId } = await cdp("Target.createBrowserContext");
  const { targetId } = await cdp("Target.createTarget", { url: "about:blank", browserContextId });
  const { sessionId } = await cdp("Target.attachToTarget", { targetId, flatten: true });
  const page = { bytes: 0, requests: 0, frames: 0, count: 0, close: () => cdp("Target.disposeBrowserContext", { browserContextId }) };
  listeners.set(sessionId, ({ method, params }) => {
    if (method === "Network.loadingFinished") {
      page.bytes += params.encodedDataLength;
      page.requests++;
    }
    if (method === "Network.webSocketFrameReceived") {
      page.frames += params.response.payloadData.length;
      page.count++;
    }
  });
  await cdp("Network.enable", {}, sessionId);
  await cdp("Page.enable", {}, sessionId);
  await cdp("Page.addScriptToEvaluateOnNewDocument", {
    source: `new MutationObserver((_, o) => { if (document.querySelector("tbody td")) { window.shown = performance.now(); o.disconnect(); } }).observe(document, { childList: true, subtree: true });`,
  }, sessionId);
  await cdp("Page.navigate", { url }, sessionId);
  page.run = async (expression) => (await cdp("Runtime.evaluate", { expression, returnByValue: true, awaitPromise: true }, sessionId)).result.value;
  while (!(await page.run("window.shown"))) await sleep(5);
  page.shown = await page.run("window.shown");
  return page;
};

// From the change of the select to the new number in the page.
const update = `(async () => {
  const select = document.querySelector("select"), times = [];
  for (let i = 0; i < 120; i++) {
    const old = document.querySelector("#count").textContent, start = performance.now();
    select.value = ["6", "8", "4"][i % 3];
    select.dispatchEvent(new Event("change", { bubbles: true }));
    while (document.querySelector("#count").textContent === old) await new Promise((r) => { const c = new MessageChannel(); c.port1.onmessage = r; c.port2.postMessage(0); });
    times.push(performance.now() - start);
    await new Promise((r) => setTimeout(r, 30));
  }
  return times.slice(20).sort((a, b) => a - b);
})()`;

const heap = async (child) => {
  child.log = "";
  await sleep(700);
  return Number(child.log.match(/MB ([\d.]+) \n(?![\s\S]*MB [\d.]+ \n)/)[1]);
};

const results = {};
try {
  for (const name of Object.keys(apps)) {
    const [url, child] = await start("Rscript", ["-e", apps[name]], pattern[name]);
    // Shiny prints its address just before it listens.
    await sleep(500);
    const first = await (await fetch(url)).text();
    (await open(url)).close();
    const pages = [];
    for (let i = 0; i < 15; i++) {
      pages.push(await open(url));
      await sleep(100);
      pages.at(-1).close();
    }
    const page = await open(url);
    await sleep(500);
    const loaded = [page.bytes, page.requests];
    [page.frames, page.count] = [0, 0];
    const times = await page.run(update);
    const updated = [page.frames, page.count];
    const before = await heap(child);
    const tabs = await Promise.all(Array.from({ length: 30 }, () => open(url)));
    const after = await heap(child);
    results[name] = {
      "rows in the first HTML": /<td>/.test(first),
      "requests to load the page": loaded[1],
      "kB to load the page": Math.round(loaded[0] / 1000),
      "ms until the table shows": Math.round(median(pages.map((page) => page.shown))),
      "ms per update, median": Number(times[50].toFixed(1)),
      "ms per update, p95": Number(times[95].toFixed(1)),
      "messages per update": Number((updated[1] / 120).toFixed(1)),
      "bytes per update": Math.round(updated[0] / 120),
      "R heap per open tab, kB": Math.round(((after - before) * 1024) / tabs.length),
    };
    child.kill("SIGKILL");
  }
  console.table(Object.fromEntries(Object.keys(results.chime).map((what) => [what, { chime: results.chime[what], Shiny: results.shiny[what] }])));
} catch (error) {
  console.error(error);
  process.exitCode = 1;
} finally {
  children.forEach((child) => child.kill("SIGKILL"));
  process.exit();
}
