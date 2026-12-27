/* Draws htmlwidgets that arrive after the page loaded. chime adds this file to
 * a page with its first widget. */
(() => {
  "use strict";

  let loaded = null;

  // htmlwidgets tries each widget once, so wait for every script it needs.
  // Scripts run in the order of the <head>.
  const draw = () => {
    const scripts = document.head.querySelectorAll("script[src]");
    if (loaded === scripts[scripts.length - 1]) window.HTMLWidgets.staticRender();
  };

  const finish = ({ target }) => {
    if (target.localName !== "script") return;
    loaded = target;
    draw();
  };

  // These two events do not bubble.
  document.head.addEventListener("load", finish, true);
  document.head.addEventListener("error", finish, true);
  document.documentElement.addEventListener("chime:patch", draw);
})();
