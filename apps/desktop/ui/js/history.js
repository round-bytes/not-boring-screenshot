// The strip of past captures.
import { el, iconButton, invoke, isControl, listen, picture, ready, showMenu, t } from "./common.js";
import { icon } from "./icons.js";

const FILTERS = [["All", () => true], ["Screenshots", (i) => i.ending === "png"], ["Videos", (i) => i.ending === "mp4"], ["Gifs", (i) => i.ending === "gif"]];
let filter = 0;
let chosen = 0;
let all = [];
let days = 7;

const strip = el("div.strip", { role: "dialog", "aria-label": t("history.title") });
const list = el("div.items", { role: "listbox" });
document.body.append(strip);
const close = () => invoke("close_me");
const act = (item, action, keep = true) => invoke("item_action", { id: item.id, action, keep });
const since = new Intl.RelativeTimeFormat("en", { numeric: "auto" });

function ago(created) {
  const seconds = created - Date.now() / 1000;
  for (const [unit, length] of [["day", 86400], ["hour", 3600], ["minute", 60]]) {
    if (-seconds >= length) return since.format(Math.ceil(seconds / length), unit);
  }
  return since.format(0, "second");
}

const shown = () => all.filter(FILTERS[filter][1]);

function entry(item, index) {
  let from = null;
  const pic = el("div.pic", {}, el("img", { src: picture(`thumbnail/${item.id}`), alt: item.name, draggable: false }), item.ending !== "png" && el("span.kind", {}, item.ending === "gif" ? "GIF" : "MP4"));
  const box = el(`div.entry${index === chosen ? ".on" : ""}`, { role: "option", title: item.name, onclick: () => choose(index), ondblclick: () => act(item, "restore") },
    pic, el("small", {}, ago(item.created)),
    el("button.pill.main.restore", { onclick: () => act(item, "restore") }, icon("restore", 13), t("history.restore")));
  pic.addEventListener("pointerdown", (event) => (from = event));
  pic.addEventListener("pointerup", () => (from = null));
  pic.addEventListener("pointermove", (event) => {
    if (!from || Math.hypot(event.clientX - from.clientX, event.clientY - from.clientY) < 5) return;
    from = null;
    act(item, "drag");
  });
  box.addEventListener("contextmenu", () => (choose(index), invoke("item_menu", { id: item.id })));
  return box;
}

function choose(index) {
  const items = shown();
  chosen = Math.max(0, Math.min(index, items.length - 1));
  [...list.children].forEach((child, i) => child.classList.toggle("on", i === chosen));
  list.children[chosen]?.scrollIntoView({ inline: "nearest", behavior: "smooth" });
}

function ask() {
  const box = el("div.ask", {}, el("div", {}, el("b", {}, t("history.clearQuestion")), el("p", {}, t("history.clearDetail"))),
    el("button.pill", { onclick: () => box.remove() }, t("history.keep")),
    el("button.pill.main", { onclick: () => invoke("history_clear") }, t("history.clear")));
  strip.append(box);
}

function show() {
  const items = shown();
  const chips = el("div.chips", {}, FILTERS.map(([name], index) => el(`button${index === filter ? ".on" : ""}`, { onclick: () => ((filter = index), (chosen = 0), show()) }, t(`history.filter${name}`))));
  const more = iconButton("button.more", "more", t("history.more"), (event) => showMenu(event.currentTarget, [
    { text: t("history.clearEllipsis"), run: ask },
    { text: t("menu.settings"), run: () => (invoke("run_action", { action: "settings" }), close()) },
  ]), 20);
  let body = list;
  if (items.length) list.replaceChildren(...items.map(entry));
  else {
    const [title, note] = days === 0 ? ["history.off", "history.offNote"] : all.length ? ["history.emptyFiltered", null] : ["history.empty", "history.emptyNote"];
    body = el("div.empty", {}, el("b", {}, t(title)), note && el("span", {}, t(note)));
  }
  strip.replaceChildren(chips, more, body);
}

async function load() {
  ({ items: all, days } = await invoke("history_items"));
  show();
}
await load();
await listen("history", load);
await listen("item", load);
list.addEventListener("wheel", (event) => Math.abs(event.deltaY) > Math.abs(event.deltaX) && (list.scrollLeft += event.deltaY), { passive: true });

let opened = false;
addEventListener("focus", () => (opened = true));
addEventListener("blur", () => opened && setTimeout(() => document.hasFocus() || close(), 250));
addEventListener("keydown", (event) => {
  const item = shown()[chosen];
  if (event.key === "Escape") return close();
  if (event.key === "ArrowLeft") return choose(chosen - 1);
  if (event.key === "ArrowRight") return choose(chosen + 1);
  if (!item) return;
  if (event.key === "Enter") return act(item, "restore");
  if (event.key === "Delete") return act(item, "delete");
  if (event.key === " ") return act(item, "preview");
  if (isControl(event) && event.key === "c") act(item, "copy");
});
ready(true);
