// A quick-access card: the capture small, with what can be done to it.
import { el, iconButton, invoke, isControl, listen, picture, query, ready, t } from "./common.js";

const ROOM = 30;
const id = query.get("id");
const settings = await invoke("settings");
let { item, uploading, revision } = await invoke("item_state", { id });
const isRecording = item.ending !== "png";
const isGif = item.ending === "gif";
document.body.classList.toggle("right", settings.overlaySide === "right");

const act = (action, keep = false) => invoke("item_action", { id, action, keep });
const stop = (run) => (event) => (event.stopPropagation(), run(event));

async function close(action = "close") {
  card.classList.add("leaves");
  setTimeout(() => act(action), 430);
}

const image = el("img", { alt: item.name, draggable: false });
const show = () => (image.src = picture(`${isGif ? "item" : "thumbnail"}/${id}?${revision}`));
const corner = (where, name, label, run) => iconButton(`button.corner.${where}`, name, label, stop(run), 13);
const buttons = el("div.buttons", {},
  el("div.words", {},
    el("button.word", { title: t("card.copyTip"), onclick: stop(() => (act("copy"), close())) }, t("common.copy")),
    el("button.word", { title: t("card.saveTip"), onclick: stop((event) => act(event.altKey ? "saveOther" : "save")) }, t("common.saveShort"))),
  corner("nw", "close", t("card.closeTip"), () => close()),
  isRecording ? corner("ne", "preview", t("card.previewTip"), () => act("preview")) : corner("ne", "pin", t("common.pinToScreen"), () => act("pin")),
  isGif ? null : isRecording ? corner("sw", "trim", t("card.trimTip"), () => act("annotate")) : corner("sw", "pencil", t("card.annotateTip"), () => act("annotate")),
  corner("se", "upload", t("card.uploadTip"), () => act("upload")));

const length = Math.max(1, Math.round(item.duration));
const badge = isRecording && el("div.badge.digits", {}, `${isGif ? "GIF  " : ""}${Math.floor(length / 60)}:${String(length % 60).padStart(2, "0")}`);
const card = el("div.card", { role: "group", "aria-label": item.name }, el("div.shown", {}, image), badge, buttons);
document.body.append(card);

// Everything on it grows with the card.
const fit = () => (card.style.transform = `scale(${(innerWidth - 2 * ROOM) / 210})`);
addEventListener("resize", fit);
fit();
show();

// --- the upload

const AROUND = 2 * Math.PI * 17;
const svg = (name, values) => {
  const element = document.createElementNS("http://www.w3.org/2000/svg", name);
  for (const [key, value] of Object.entries(values)) element.setAttribute(key, value);
  return element;
};
const line = svg("circle", { cx: 21, cy: 21, r: 17, "stroke-dasharray": AROUND, "stroke-dashoffset": AROUND });
const ring = svg("svg", { width: 42, height: 42 });
ring.append(svg("circle", { cx: 21, cy: 21, r: 17 }), line);
const sending = el("div.sending", { role: "status", "aria-label": t("card.uploading") }, ring, el("button", { onclick: stop(() => act("cancelUpload")) }, t("common.cancel")));

function sends(percent) {
  const isOn = percent !== null;
  card.classList.toggle("busy", isOn);
  if (isOn) {
    line.setAttribute("stroke-dashoffset", AROUND * (1 - percent / 100));
    if (!sending.isConnected) card.append(sending);
  } else sending.remove();
}
if (uploading) sends(0);
await listen("upload", ({ payload }) => payload.id === id && sends(payload.percent));
await listen("item", async ({ payload }) => {
  if (payload !== id) return;
  ({ item, revision } = await invoke("item_state", { id }));
  show();
});

// --- the pointer

let from = null;
card.addEventListener("pointerdown", (event) => event.button === 0 && !event.target.closest("button") && (from = event));
addEventListener("pointerup", () => (from = null));
addEventListener("pointermove", (event) => {
  if (!from || Math.hypot(event.clientX - from.clientX, event.clientY - from.clientY) < 5) return;
  from = null;
  act("drag", event.altKey);
});
card.addEventListener("dblclick", (event) => event.target.closest("button") || act(isGif ? "preview" : "annotate"));
addEventListener("contextmenu", () => invoke("item_menu", { id }));

// Two fingers sideways, off the screen, close it.
let swiped = 0;
addEventListener("wheel", (event) => {
  const outward = settings.overlaySide === "right" ? -event.deltaX : event.deltaX;
  swiped = Math.max(0, swiped + outward);
  if (swiped > 90) {
    swiped = -Infinity;
    close();
  }
});

addEventListener("keydown", (event) => {
  if (event.key === " ") return act("preview");
  if (event.key === "Escape") return close();
  if (!isControl(event)) return;
  const action = { c: "copy", s: "save", w: "close", e: "annotate", u: "upload", p: "pin" }[event.key.toLowerCase()];
  if (action === "close") close();
  else if (action) act(action);
});

await image.decode().catch(() => {});
ready();
