/* Sends the files somebody chooses to an `on_upload` handler. chime adds this
 * file to a page with its first `on_upload`. */
(() => {
  "use strict";

  // Tell the app, or the user if the app does not listen. The browser reports the
  // same file again only after the input forgets it.
  const fail = (input, file, status) => {
    input.value = "";
    const detail = { file: { name: file.name, type: file.type, size: file.size }, status };
    input.dispatchEvent(new CustomEvent("upload_error", { bubbles: true, detail }));
    if (input.closest("[data-ch-on*='upload_error']")) return;
    input.setCustomValidity(`${file.name} did not upload. Choose it again.`);
    input.reportValidity();
  };

  // The files go over HTTP, because a large one would hold up the socket.
  document.addEventListener("change", ({ target }) => {
    if (target.type !== "file") return;
    target.setCustomValidity("");
    if (!target.files.length) return;
    const element = target.closest("[data-ch-on~='upload'], [data-ch-on*='upload:']");
    if (!element) return;
    const { src, dataset } = document.querySelector("script[data-chime-page]");
    const id = encodeURIComponent(element.dataset.ch);
    for (const file of target.files) {
      const path = `upload/${dataset.chimePage}/${id}?name=${encodeURIComponent(file.name)}`;
      fetch(new URL(path, src), { method: "POST", body: file }).then(
        ({ ok, status }) => ok || fail(target, file, status),
        () => fail(target, file, null)
      );
    }
  });
})();
