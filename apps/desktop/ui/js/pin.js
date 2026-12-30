// A capture pinned over the other windows.
import { el, iconButton, invoke, isControl, listen, picture, ready, t } from "./common.js";
import { icon } from "./icons.js";

let pin = await invoke("pin_state");
const settings = await invoke("settings");
const { id } = pin;
const own = window.__TAURI__.window.getCurrentWindow();

const image = el("img", { src: picture(`item/${id}`), alt: "", draggable: false });
const zoom = el("button.zoom.digits", { title: t("pin.sizeTip"), onclick: () => change({ zoom: 1 }) });
const tools = el("div.tools", {},
  iconButton("button.round.x", "close", t("pin.closeTip"), () => invoke("pin_close"), 12),
  zoom,
  iconButton("button.round.lock", "unlocked", t("pin.lockTip"), () => change({ locked: true }), 12),
  el("button.drag", { title: t("pin.dragTip"), onpointerdown: (event) => (event.stopPropagation(), invoke("item_action", { id, action: "drag", keep: true })) }, icon("grip", 11), icon("file", 14), icon("grip", 11)));
const looks = [["pinRoundedCorners", "rounded"], ["pinShadow", "shadow"], ["pinBorder", "border"]];
const box = el("div.pin", {}, image, el("div.edge"), tools);
document.body.append(box);

function show() {
  zoom.textContent = `${Math.round(pin.zoom * 100)}%`;
  box.style.opacity = pin.opacity;
  tools.hidden = pin.locked;
  box.classList.toggle("small", innerWidth < 220 || innerHeight < 130);
}
async function change(values) {
  pin = (await invoke("pin_change", { zoom: null, opacity: null, locked: null, ...values })) ?? pin;
  show();
}
function wear(values) {
  for (const [name, look] of looks) box.classList.toggle(look, values[name]);
}
wear(settings);
show();
addEventListener("resize", show);
await listen("settings", ({ payload }) => wear(payload));
await listen("pins", async () => {
  pin = (await invoke("pin_state")) ?? pin;
  show();
});

box.addEventListener("pointerdown", (event) => event.button === 0 && !event.target.closest("button") && own.startDragging());
box.addEventListener("dblclick", (event) => event.target.closest("button") || invoke("item_action", { id, action: "annotate", keep: true }));
addEventListener("contextmenu", () => invoke("pin_menu"));
let waiting = false;
addEventListener("wheel", (event) => {
  if (waiting) return;
  waiting = true;
  setTimeout(() => (waiting = false), 30);
  const up = event.deltaY < 0;
  if (event.altKey) change({ opacity: pin.opacity + (up ? 0.05 : -0.05) });
  else change({ zoom: pin.zoom * (up ? 1.08 : 1 / 1.08) });
});
addEventListener("keydown", (event) => {
  if (event.key === "Escape") invoke("pin_close");
  if (isControl(event) && event.key.toLowerCase() === "c") invoke("item_action", { id, action: "copy", keep: true });
});
await image.decode().catch(() => {});
ready();
