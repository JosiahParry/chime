/* Sends the files somebody chooses to an `on_upload` handler. chime adds this
 * file to a page with its first `on_upload`. */
(() => {
  "use strict";

  // The files go over HTTP, because a large one would hold up the socket.
  document.addEventListener("change", ({ target }) => {
    if (target.type !== "file" || !target.files.length) return;
    const element = target.closest("[data-ch-on~='upload'], [data-ch-on*='upload:']");
    if (!element) return;
    const { src, dataset } = document.querySelector("script[data-chime-page]");
    const id = encodeURIComponent(element.dataset.ch);
    for (const file of target.files) {
      const path = `upload/${dataset.chimePage}/${id}?name=${encodeURIComponent(file.name)}`;
      fetch(new URL(path, src), { method: "POST", body: file });
    }
  });
})();
