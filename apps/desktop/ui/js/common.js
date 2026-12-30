// What every page needs: the texts, the app's commands and small elements.
import { icon } from "./icons.js";

export const { invoke, convertFileSrc } = window.__TAURI__.core;
export const { listen, emit } = window.__TAURI__.event;
export const query = new URLSearchParams(location.search);

const texts = await (await fetch("strings.json")).json();

/** The text for `key`, its {placeholders} filled from `values`. */
export function t(key, values = {}) {
  let text = texts[key];
  if (text === undefined) return key;
  if (typeof text === "object") text = Number(values.count) === 1 ? text.one : text.other;
  return text.replace(/\{(\w+)\}/g, (all, name) => values[name] ?? all);
}

/** The address of a picture the app serves, such as `item/<id>`. */
export const picture = (path) => convertFileSrc("", "nbs") + path;

/** An element: `el("button.pill", { title, onclick }, child, …)`. */
export function el(what, values = {}, ...children) {
  const [tag, ...classes] = what.split(".");
  const element = document.createElement(tag || "div");
  element.classList.add(...classes);
  for (const [name, value] of Object.entries(values)) {
    if (value === undefined || value === null || value === false) continue;
    if (name.startsWith("on")) element.addEventListener(name.slice(2), value);
    else if (name === "style") Object.assign(element.style, value);
    else if (name in element && name !== "list") element[name] = value;
    else element.setAttribute(name, value === true ? "" : value);
  }
  element.append(...children.flat(Infinity).filter((child) => child !== null && child !== undefined && child !== false));
  return element;
}

/** A button with an icon, named for screen readers. */
export const iconButton = (what, name, label, onclick, size = 16) => el(what, { title: label, "aria-label": label, onclick }, icon(name, size));

/** Shows the window once its page is drawn. */
export async function ready(focus = false) {
  await document.fonts.ready;
  await new Promise((done) => setTimeout(done, 30));
  await invoke("ready", { focus });
}

/** Tells the app's own log what went wrong. */
export function report(error) {
  console.error(error);
  invoke("page_failed", { message: String(error?.stack ?? error) });
}
addEventListener("error", (event) => report(event.error ?? event.message));
addEventListener("unhandledrejection", (event) => report(event.reason));

export const isControl = (event) => event.ctrlKey || event.metaKey;

/** Fills a range's track up to its knob. */
export function paintRange(range) {
  range.style.setProperty("--part", `${((range.value - range.min) / (range.max - range.min)) * 100}%`);
}

let open = null;
export const closeMenu = () => {
  open?.remove();
  open = null;
};
addEventListener("pointerdown", (event) => open && !open.contains(event.target) && closeMenu(), true);
addEventListener("blur", closeMenu);

/**
 * A drop-down list under `anchor`. Entries: null for a line, or
 * { text, icon, isOn, keys, run }; or one element to show as it is.
 */
export function showMenu(anchor, entries) {
  const wasOpen = open?.anchor === anchor;
  closeMenu();
  if (wasOpen) return;
  const rows = entries instanceof Element ? [entries] : entries.map((entry) => {
    if (!entry) return el("hr");
    const mark = el("span.mark", {}, entry.isOn ? icon("done", 13) : entry.icon ? icon(entry.icon, 14) : "");
    return el("button", { onclick: () => (closeMenu(), entry.run()), role: "menuitem" }, mark, entry.element ?? entry.text, entry.keys && el("span.keys", {}, entry.keys));
  });
  open = el("div.menu", { role: "menu" }, rows);
  open.anchor = anchor;
  document.body.append(open);
  const at = anchor.getBoundingClientRect();
  const { width, height } = open.getBoundingClientRect();
  const below = at.bottom + 6 + height <= innerHeight;
  open.style.left = `${Math.max(6, Math.min(at.left, innerWidth - width - 6))}px`;
  open.style.top = `${below ? at.bottom + 6 : Math.max(6, at.top - 6 - height)}px`;
}

/** The annotations' own Inter; css/base.css has the other weights. */
const inter = new FontFace("Inter", `url("${picture("font")}")`, { weight: "600" });
document.fonts.add(inter);
inter.load().catch(report);
addEventListener("contextmenu", (event) => event.preventDefault());
// Nothing on a page is dragged by the browser: the app drags files itself.
addEventListener("dragstart", (event) => event.preventDefault());
