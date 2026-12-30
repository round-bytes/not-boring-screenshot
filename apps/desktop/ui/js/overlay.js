// The frozen screen on which the user chooses what to capture.
import { closeMenu, el, emit, iconButton, invoke, listen, picture, query, ready, showMenu, t } from "./common.js";
import { Frame, rounded } from "./frame.js";
import { icon } from "./icons.js";

const display = Number(query.get("display"));
const state = await invoke("overlay_state", { display });
const settings = await invoke("settings");
const { width, height } = state.display;
// Display pixels to one of the page. The page is drawn before its window is
// shown and has its size.
let k = devicePixelRatio;
const { purpose } = state;
const ADJUSTS = ["allInOne", "scrolling", "record"];
const adjusts = ADJUSTS.includes(purpose);

const screenImage = el("img", { id: "screen", src: picture(`frozen/${display}`), alt: "" });
document.body.append(screenImage);

const place = (element, { x, y, w, h }) => Object.assign(element.style, { left: `${x / k}px`, top: `${y / k}px`, width: `${w / k}px`, height: `${h / k}px` });
const cancel = () => invoke("overlay_cancel");
let finished = false;
const finish = (choice, values = {}) => {
  if (finished) return;
  finished = true;
  invoke("overlay_finish", { display, choice, area: null, window: null, plain: false, ...values });
};

// --- the pointer's lines and magnifier

const across = el("div.hair.across", { hidden: true });
const down = el("div.hair.down", { hidden: true });
const lens = el("canvas", { width: 133, height: 133 });
const glass = el("div", { id: "glass", hidden: true }, lens, el("i"));
const size = el("div.size.digits");
document.body.append(across, down, glass, size);
const ZOOM = 7;

function followPointer(event) {
  const shows = settings.crosshairMode === "always" || (settings.crosshairMode === "command" && (event.ctrlKey || event.metaKey));
  const inFrame = Boolean(frame);
  across.hidden = down.hidden = !shows || inFrame || picksWindow;
  across.style.top = `${event.clientY}px`;
  down.style.left = `${event.clientX}px`;
  glass.hidden = !settings.showMagnifier || inFrame || picksWindow;
  if (!glass.hidden) {
    const right = event.clientX + 20 + 133 < innerWidth, below = event.clientY + 20 + 133 < innerHeight;
    glass.style.left = `${right ? event.clientX + 20 : event.clientX - 153}px`;
    glass.style.top = `${below ? event.clientY + 20 : event.clientY - 153}px`;
    const side = 133 / ZOOM;
    const context = lens.getContext("2d");
    context.imageSmoothingEnabled = false;
    context.clearRect(0, 0, 133, 133);
    context.drawImage(screenImage, Math.floor(event.clientX * k) - (side - 1) / 2, Math.floor(event.clientY * k) - (side - 1) / 2, side, side, 0, 0, 133, 133);
  }
}

// --- choosing a window

let picksWindow = purpose === "window";
const over = el("div.over", { hidden: true }, el("span"));
document.body.append(over);
const windowAt = (event) => {
  const x = event.clientX * k, y = event.clientY * k;
  return state.windows.find(({ area }) => x >= area.x && y >= area.y && x < area.x + area.w && y < area.y + area.h);
};

function pointAtWindow(event) {
  const found = picksWindow && windowAt(event);
  over.hidden = !found;
  if (!found) return;
  place(over, found.area);
  over.firstChild.textContent = found.title || found.app;
}

function setPicksWindow(on) {
  picksWindow = on;
  document.body.style.cursor = on ? "default" : "";
  if (!on) over.hidden = true;
}
setPicksWindow(picksWindow);

// --- dragging an area

const dark = el("div.dark");
let from = null;
let drawn = null;
let frame = null;
let before = null;

function areaBetween(a, b, isSquare) {
  let w = Math.abs(b.x - a.x), h = Math.abs(b.y - a.y);
  if (isSquare) w = h = Math.min(w, h);
  return { x: b.x < a.x ? a.x - w : a.x, y: b.y < a.y ? a.y - h : a.y, w, h };
}

const at = (event) => ({ x: Math.max(0, Math.min(event.clientX * k, width)), y: Math.max(0, Math.min(event.clientY * k, height)) });
let last = null;
let moving = false;

addEventListener("pointerdown", (event) => {
  if (event.button === 2) return cancel();
  if (event.button !== 0 || event.target.closest(".floating, .menu, .frame")) return;
  emit("overlay-claimed", display);
  if (picksWindow) {
    const found = windowAt(event);
    if (found && purpose === "record") return adjust(found.area);
    if (found) finish("window", { window: found.index, plain: event.shiftKey });
    return;
  }
  // Outside the frame a new one is drawn; a click alone keeps the old one.
  before = frame?.area ?? null;
  if (frame) leaveFrame();
  from = last = at(event);
});

addEventListener("pointermove", (event) => {
  followPointer(event);
  pointAtWindow(event);
  if (!from) return;
  const now = at(event);
  // With Space held the area moves along.
  if (moving) {
    from = { x: from.x + now.x - last.x, y: from.y + now.y - last.y };
  }
  last = now;
  drawn = rounded(areaBetween(from, now, event.shiftKey));
  if (!dark.isConnected) screenImage.after(dark);
  dark.className = `dark ${adjusts ? "half" : "tint"}`;
  document.getElementById("all-dark")?.remove();
  place(dark, drawn);
  size.replaceChildren(String(drawn.w), el("br"), String(drawn.h));
  Object.assign(size.style, { left: `${Math.min(event.clientX + 12, innerWidth - 40)}px`, top: `${Math.min(event.clientY + 10, innerHeight - 30)}px` });
});

addEventListener("pointerup", () => {
  if (!from) return;
  from = null;
  size.replaceChildren();
  if (!drawn || drawn.w < 4 || drawn.h < 4) {
    drawn = null;
    dark.remove();
    if (before) return adjust(before);
    if (adjusts) darken();
    return;
  }
  if (adjusts) return adjust(drawn);
  const reads = purpose.startsWith("text");
  finish(reads ? "text" : purpose === "selfTimer" ? "timer" : "area", { area: drawn });
});

function darken() {
  if (!document.getElementById("all-dark")) screenImage.after(el("div", { id: "all-dark" }));
}

// --- the frame and its panels

const floating = el("div.floating");
let fields = [];

function sizeFields() {
  const field = (name, label) => {
    const input = el("input.digits", { type: "number", min: 1, "aria-label": label, onfocus: () => input.select() });
    input.addEventListener("change", () => {
      const value = Math.max(1, Number(input.value) || 1);
      const { w, h } = frame.area;
      if (name === "w") frame.resize(value, frame.ratio ? value / frame.ratio : h);
      else frame.resize(frame.ratio ? value * frame.ratio : w, value);
    });
    input.name = name;
    return input;
  };
  fields = [field("w", t("editor.width")), field("h", t("editor.height"))];
  return [fields[0], el("span", {}, "×"), fields[1]];
}

const wholeScreen = () => frame.set({ x: 0, y: 0, w: width, h: height });

function ratioMenu(anchor) {
  const ratios = [[1, 1], [4, 3], [5, 4], [3, 2], [16, 9], [9, 16]];
  const same = (value) => Math.abs(frame.ratio - value) < 1e-6;
  showMenu(anchor, [
    { text: t("editor.freeform"), isOn: !frame.ratio, run: () => frame.setRatio(0) },
    null,
    ...ratios.map(([w, h]) => ({ text: w === h ? t("allInOne.squareRatio", { ratio: "1:1" }) : `${w}:${h}`, isOn: same(w / h), run: () => frame.setRatio(w / h) })),
  ]);
}

const ratioButton = () => iconButton("button", "crop", t("editor.aspectRatio"), (event) => ratioMenu(event.currentTarget), 15);

function allInOnePanels() {
  const mode = (name, label, run) => el("button", { onclick: run }, icon(name, 17), t(label));
  const capture = (choice) => () => finish(choice, { area: frame.area });
  const ratio = ratioButton();
  ratio.append(icon("chevron", 10));
  return [
    el("div.panel.modes", {},
      mode("area", "allInOne.area", capture("area")),
      mode("fullscreen", "allInOne.fullscreen", capture("fullscreen")),
      mode("window", "allInOne.window", () => (leaveFrame(), setPicksWindow(true))),
      mode("scrolling", "allInOne.scrolling", capture("scrolling")),
      mode("timer", "allInOne.timer", capture("timer")),
      el("hr"),
      el("button", { onclick: capture("text") }, icon("ocr", 17), "OCR"),
      mode("camera", "settings.tab.recording", () => showPanels("record"))),
    el("div.panel.sizes", {}, sizeFields(), iconButton("button", "expand", t("allInOne.wholeScreen"), wholeScreen, 15), el("hr"), ratio),
  ];
}

const change = (name) => async (event) => {
  const button = event.currentTarget;
  settings[name] = !settings[name];
  button.classList.toggle("on", settings[name]);
  await invoke("change_settings", { values: { [name]: settings[name] } });
};

function recordPanels() {
  const choice = (name, picture, label) => {
    const text = t(label);
    return el(`button${settings[name] ? ".on" : ""}`, { title: text, "aria-label": text, onclick: change(name) }, icon(picture, 16));
  };
  const options = (event) => showMenu(event.currentTarget, [
    { text: t("recording.menuShowCountdown"), isOn: settings.showRecordingCountdown, run: () => flip("showRecordingCountdown") },
    { text: t("recording.menuDimScreen"), isOn: settings.dimScreenWhileRecording, run: () => flip("dimScreenWhileRecording") },
    null,
    { text: t("recording.recordWindow"), run: () => (leaveFrame(), setPicksWindow(true)) },
  ]);
  const flip = (name) => {
    settings[name] = !settings[name];
    invoke("change_settings", { values: { [name]: settings[name] } });
  };
  return [el("div.record", {},
    el("div.panel.grid", {},
      iconButton("button", "advanced", t("recording.options"), options, 16),
      el("div.middle", {}, sizeFields(), iconButton("button", "expand", t("allInOne.wholeScreen"), wholeScreen, 14)),
      ratioButton(),
      el("div.choices", {},
        choice("showCursorInRecordings", "move", "recording.menuShowCursor"),
        choice("highlightClicks", "pointer", "settings.recording.highlightClicks"),
        choice("showRecordingControls", "stop", "settings.recording.showControls"))),
    el("div.panel.start", {},
      el("button", { onclick: () => finish("recordGif", { area: frame.area }) }, el("span.badge", {}, "GIF"), t("recording.recordGif"), el("span.keys", {}, "Alt+↩")),
      el("button", { onclick: () => finish("recordVideo", { area: frame.area }) }, icon("camera", 17), t("recording.recordVideo"), el("span.keys", {}, "↩"))))];
}

function scrollingPanels() {
  return [
    el("button.solid-pill.main", { onclick: () => finish("scrolling", { area: frame.area }) }, icon("scrolling", 14), t("scrolling.startCapture")),
    el("button.solid-pill", { onclick: () => finish("scrollingAuto", { area: frame.area }) }, icon("restart", 14), t("scrolling.autoScroll")),
  ];
}

let panels = purpose;
function showPanels(name) {
  panels = name;
  fields = [];
  closeMenu();
  const make = { allInOne: allInOnePanels, record: recordPanels, scrolling: scrollingPanels }[name];
  floating.className = "floating row";
  floating.replaceChildren(...make());
  document.body.append(floating);
  frame.onchange(frame.area);
}

/** Under the frame, or above it, or inside at its foot; a recording's panel
 *  is in its middle while there is room. */
function placePanels({ x, y, w, h }) {
  const { offsetWidth: pw, offsetHeight: ph } = floating;
  const gap = panels === "scrolling" ? 19 : 37;
  const middle = (x + w / 2) / k, top = y / k, foot = (y + h) / k;
  let place = foot + gap;
  if (panels === "record" && h / k > ph + 60 && w / k > pw + 40) place = (top + foot - ph) / 2;
  else if (place + ph > innerHeight - 8) place = top - gap - ph >= 8 ? top - gap - ph : foot - ph - 24;
  floating.style.left = `${Math.max(8, Math.min(middle - pw / 2, innerWidth - pw - 8))}px`;
  floating.style.top = `${Math.max(8, Math.min(place, innerHeight - ph - 8))}px`;
}

function adjust(area) {
  setPicksWindow(false);
  document.getElementById("all-dark")?.remove();
  leaveFrame();
  dark.className = `dark ${purpose === "scrolling" ? "quarter" : "half"}`;
  screenImage.after(dark);
  frame = new Frame({
    k, width, height,
    onchange: (now) => {
      place(dark, now);
      for (const field of fields) if (document.activeElement !== field) field.value = now[field.name];
      if (floating.isConnected) placePanels(now);
    },
  });
  floating.before?.(frame.element);
  document.body.append(frame.element);
  frame.set(area);
  showPanels(purpose);
  document.querySelector(".say")?.remove();
}

function leaveFrame() {
  frame?.element.remove();
  floating.remove();
  dark.remove();
  frame = null;
}

// Another display has the area now.
await listen("overlay-claimed", ({ payload }) => {
  if (payload === display) return;
  leaveFrame();
  if (adjusts) darken();
});

if (adjusts) {
  if (state.last && state.active) {
    const [x, y, w, h] = state.last;
    if (x + w <= width && y + h <= height) adjust({ x, y, w, h });
  }
  if (!frame) {
    if (purpose === "allInOne" && state.active) adjust({ x: width * 0.3, y: height * 0.3, w: width * 0.4, h: height * 0.35 });
    else darken();
  }
  if (purpose === "scrolling" && !frame && state.active) document.body.append(el("div.panel.say", {}, t("scrolling.selectArea")));
}

addEventListener("keydown", (event) => {
  if (event.key === "Escape") {
    if (from) {
      from = drawn = null;
      dark.remove();
      size.replaceChildren();
      return;
    }
    return cancel();
  }
  if (event.target.matches("input") && event.key !== "Enter") return;
  if (event.key === " ") {
    event.preventDefault();
    if (from) moving = true;
    else if (!frame && !adjusts) setPicksWindow(!picksWindow);
    else if (panels === "record") (leaveFrame(), setPicksWindow(true));
    return;
  }
  if (!frame) return;
  if (event.key === "Enter") {
    document.activeElement?.blur();
    const choice = panels === "record" ? (event.altKey ? "recordGif" : "recordVideo") : panels === "scrolling" ? "scrolling" : "area";
    return finish(choice, { area: frame.area });
  }
  const step = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] }[event.key];
  if (!step) return;
  event.preventDefault();
  const by = event.shiftKey ? 10 : 1;
  const { x, y, w, h } = frame.area;
  frame.set({ x: Math.max(0, Math.min(x + step[0] * by, width - w)), y: Math.max(0, Math.min(y + step[1] * by, height - h)), w, h });
});
addEventListener("keyup", (event) => event.key === " " && (moving = false));

function measure() {
  if (innerWidth < 200) return;
  k = width / innerWidth;
  if (!frame) return;
  frame.k = k;
  frame.set(frame.area);
}
addEventListener("resize", measure);
measure();

await screenImage.decode().catch(() => {});
await ready(state.active);
