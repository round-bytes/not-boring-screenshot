// Beside an area that is being scrolled: the picture so far, and Done.
import { el, invoke, listen, picture, ready, t } from "./common.js";
import { icon } from "./icons.js";

const image = el("img.so-far", { alt: "", hidden: true });
const hint = el("div.hint", { role: "status" }, t("scrolling.hintScroll"));
const end = (keep) => () => invoke("scrolling_end", { keep });
document.body.append(image, hint, el("div.row", {},
  el("button.solid-pill", { onclick: end(false) }, icon("close", 13), t("common.cancel")),
  el("button.solid-pill.main", { onclick: end(true) }, icon("done", 13), t("common.done"))));

let length = 0;
let loading = false;
await listen("scrolling", ({ payload }) => {
  hint.textContent = t(payload.hint);
  if (payload.length === length || loading) return;
  length = payload.length;
  loading = true;
  const next = new Image();
  next.onload = () => {
    image.src = next.src;
    image.hidden = false;
    loading = false;
  };
  next.onerror = () => (loading = false);
  next.src = picture(`scrolling/${length}`);
});
addEventListener("keydown", (event) => {
  if (event.key === "Escape") end(false)();
  if (event.key === "Enter") end(true)();
});
ready();
