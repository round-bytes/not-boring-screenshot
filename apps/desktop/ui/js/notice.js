// The notice at the top of the screen. It leaves by itself.
import { el, invoke, ready } from "./common.js";
import { icon } from "./icons.js";

const NAMES = { text: "ocr", done: "done", link: "link", failure: "failure" };
const notice = await invoke("notice_state");
if (!notice) {
  await invoke("close_me");
} else {
  const words = el("div.words", {}, el("b", {}, notice.title), notice.detail && el("span", {}, notice.detail));
  const button = notice.button && el("button.pill.main", { onclick: () => invoke("notice_open") }, notice.button);
  const box = el("div.panel.notice", { role: "status", onclick: (event) => event.target.closest("button") || leave() }, icon(NAMES[notice.icon] ?? "about", 20), words, button);
  document.body.append(box);
  let timer = 0;
  const leave = () => {
    box.classList.add("leaves");
    setTimeout(() => invoke("close_me"), 420);
  };
  const wait = () => (timer = setTimeout(leave, notice.icon === "failure" || notice.button ? 7000 : 3500));
  box.addEventListener("pointerenter", () => clearTimeout(timer));
  box.addEventListener("pointerleave", wait);
  wait();
  ready();
}
