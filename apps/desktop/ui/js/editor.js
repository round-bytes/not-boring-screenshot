// The annotation editor: its bars, tools and keys around the canvas.
import { closeMenu, el, iconButton, invoke, isControl, listen, paintRange, ready, showMenu, t } from "./common.js";
import { BackgroundPanel, anyColor, color, hex, START } from "./background.js";
import { Canvas } from "./canvas.js";
import { icon } from "./icons.js";

const COLORS = [["000000", "black"], ["F83442", "red"], ["FE8C00", "orange"], ["FCE00C", "yellow"], ["3ED651", "green"], ["31CEBF", "teal"], ["007AFF", "blue"], ["8A50FE", "purple"], ["FB3169", "pink"], ["FFFFFF", "white"]];
const WIDTHS = [1, 3, 7, 10, 15, 25];
const FONTS = [10, 13, 16, 20, 24, 30, 36, 48, 72, 96, 144, 216, 288];
const TOOLS = [["select", "move", "move", "v"], ["rectangle", "rectangle", "rectangle", "r"], ["filledRectangle", "filledRectangle", "filledRectangle", "f"], ["ellipse", "ellipse", "ellipse", "e"], ["line", "line", "line", "l"], ["arrow", "arrow", "arrow", "a"], ["text", "text", "text", "t"], ["redaction", "redaction", "redaction", "p"], ["spotlight", "spotlight", "spotlight", "h"], ["counter", "counter", "counter", "c"], ["pencil", "pencil", "draw", "d"], ["highlighter", "highlighter", "highlighter", "m"]];
const OPTIONS = {
  rectangle: ["color", "width"], ellipse: ["color", "width"], line: ["color", "width"], filledRectangle: ["color"], arrow: ["color", "width", "arrow"],
  pencil: ["color", "width", "lock"], highlighter: ["color", "width", "lock"], text: ["color", "font", "text"], counter: ["color", "width", "counter"],
  redaction: ["redaction", "strength"], spotlight: ["form", "dimming"],
};
const ARROWS = [["tapered", "Standard"], ["fancy", "Fancy"], ["curved", "Curved"], ["double", "Double"]];
const LETTERS = [["plain", "Plain"], ["rounded", "Rounded"], ["monospaced", "Monospaced"], ["outlined", "Outlined"], ["boxed", "Boxed"], ["rounded_boxed", "RoundedBoxed"], ["monospaced_boxed", "MonospacedBoxed"]];
const COUNTERS = [["numbers", "numbers"], ["upper_letters", "capitalLetters"], ["lower_letters", "smallLetters"], ["roman", "romanNumerals"]];
const FORMS = [["rounded_rect", "editor.roundedRectangle"], ["rect", "tool.rectangle"], ["ellipse", "tool.ellipse"]];
const RATIOS = [[1, 1], [4, 3], [5, 4], [3, 2], [16, 9], [9, 16]];

const label = window.__TAURI__.window.getCurrentWindow().label;
let settings = await invoke("settings");
let state = null;
let copied = null;

const top = el("header.bar.top");
const main = el("main");
const view = el("div", { id: "view" });
const foot = el("footer.bar.foot");
document.body.append(top, main, foot);

async function send(op) {
  const answer = await invoke("editor_do", { op });
  if (answer.copied) copied = answer.copied;
  const before = state && look(state);
  state = answer.state;
  await canvas.show(state);
  if (before !== look(state)) bars();
  panel.show(state, settings);
  if (answer.textEdit) type(answer.textEdit);
  return answer;
}
/** What the bars show: they are made again only when it changes. */
const look = (s) => JSON.stringify([s.tool, s.optionsTool, s.style, s.redaction, s.spotlightForm, s.spotlightStrength, s.drawsOver, s.selected, s.crop, s.cropAspect, s.snapping, s.canRevert, s.outputScale, s.canvasFill, Boolean(s.background), s.finalSize]);
const style = (changes) => send({ op: "style", style: { ...state.style, ...changes } });

// --- questions

function ask({ title, detail, field, value = "", buttons }) {
  return new Promise((answer) => {
    const input = field && el("input", { type: "text", value, "aria-label": field, maxLength: 60 });
    const done = (result) => (box.close(), box.remove(), answer(result));
    const choices = buttons ?? [[t("common.cancel"), null], [t("common.save"), () => input.value.trim(), true]];
    const box = el("dialog", { oncancel: () => done(null) }, el("b", {}, title), detail && el("p", {}, detail), input,
      el("div.row", {}, choices.map(([text, result, isMain]) => el(`button.pill${isMain ? ".main" : ""}`, { onclick: () => done(typeof result === "function" ? result() : result) }, text))));
    box.addEventListener("keydown", (event) => {
      event.stopPropagation();
      if (event.key === "Enter") (event.preventDefault(), box.querySelector(".main").click());
    });
    document.body.append(box);
    box.showModal();
    input?.select();
  });
}

const canvas = new Canvas(view, send);
const panel = new BackgroundPanel({ send, label, ask });
main.append(panel.element, view, canvas.overlay);

// --- typing on the picture

let typing = null;

function type({ id, x, y, text, style: own }) {
  const area = el("textarea", { id: "typing", value: text, spellcheck: false, "aria-label": t("tool.text"), rows: 1 });
  const fit = () => {
    const size = own.font_size * state.scale * canvas.zoom;
    const at = canvas.position(x, y);
    const family = own.text_style.startsWith("mono") ? "ui-monospace, Consolas, monospace" : "";
    Object.assign(area.style, { left: `${at.x}px`, top: `${at.y}px`, fontSize: `${size}px`, fontFamily: family, color: `#${hex(own.color)}`, width: "10px", height: "10px" });
    area.style.width = `${area.scrollWidth + size}px`;
    area.style.height = `${area.scrollHeight}px`;
  };
  area.addEventListener("input", fit);
  area.addEventListener("keydown", (event) => {
    event.stopPropagation();
    if (event.key === "Escape" || (event.key === "Enter" && isControl(event))) (event.preventDefault(), commit());
  });
  typing = { area, id, x, y, restyle: (next) => ((own = next), fit()) };
  main.append(area);
  fit();
  setTimeout(() => (area.focus(), area.select()), 0);
}

async function commit() {
  if (!typing) return false;
  const { area, id, x, y } = typing;
  typing = null;
  area.remove();
  await send({ op: "commitText", id: id ?? null, x, y, text: area.value });
  return true;
}
// A click beside the text only ends it.
canvas.onbeforedown = commit;

// --- the bars

const pill = (name, text, run, more = "") => iconButton(`button.pill.square${more}`, name, text, run, 16);

function option(text, content, menu, wide = "") {
  return el(`button.pill.option${wide}`, { title: text, "aria-label": text, onclick: (event) => menu(event.currentTarget) }, content, el("span.chevron", {}, icon("chevron", 9)));
}
const choice = (list, now, key, run) => list.map(([value, name]) => ({ text: t(key(name)), isOn: now === value, run: () => run(value) }));

function slider(text, value, { min = 0, max = 1, step = 0.01 }, run) {
  const range = el("input", { type: "range", min, max, step, "aria-label": text });
  range.value = value;
  paintRange(range);
  range.addEventListener("input", () => (paintRange(range), run(Number(range.value))));
  return el("div.slide", {}, text, range);
}

function palette(anchor) {
  const now = hex(state.style.color);
  const set = (value) => {
    style({ color: value });
    typing?.restyle({ ...state.style, color: value });
    closeMenu();
  };
  const dots = [...COLORS.map(([value, name]) => [value, t(`color.${name}`)]), ...settings.favoriteColors.map((value) => [value, `#${value}`])];
  showMenu(anchor, el("div.palette", {}, dots.map(([value, name]) => el(`button${value === now ? ".on" : ""}`, { title: name, "aria-label": name, style: { background: `#${value}` }, onclick: () => set(color(value)) })),
    el("button.any", { title: t("color.chooseAny") }, el("input.under", { type: "color", value: `#${now}`, "aria-label": t("color.chooseAny"), onchange: (event) => set(color(event.target.value.slice(1))) }))));
}

const MAKERS = {
  color: () => option(t("common.color"), el("span.dot", { style: { background: `#${hex(state.style.color)}` } }), palette),
  width: () => option(t("editor.strokeWidth"), icon("line", 15), (anchor) => showMenu(anchor, WIDTHS.map((width) => ({ element: el("span.width", { style: { height: `${Math.min(width, 18)}px` } }), isOn: state.style.stroke_width === width, run: () => style({ stroke_width: width }) })))),
  arrow: () => option(t("editor.arrowStyle"), icon("arrow", 15), (anchor) => showMenu(anchor, choice(ARROWS, state.style.arrow_style, (name) => `editor.arrow${name}`, (value) => style({ arrow_style: value })))),
  font: () => option(t("editor.fontSize"), el("span.digits", {}, String(state.style.font_size)), (anchor) => showMenu(anchor, FONTS.map((size) => ({ text: String(size), isOn: state.style.font_size === size, run: () => style({ font_size: size }) }))), ".wide"),
  text: () => option(t("editor.textStyle"), icon("text", 15), (anchor) => showMenu(anchor, choice(LETTERS, state.style.text_style, (name) => `editor.text${name}`, (value) => style({ text_style: value })))),
  counter: () => option(t("editor.numbering"), icon("counter", 16), (anchor) => showMenu(anchor, [
    ...choice(COUNTERS, state.style.counter_style, (name) => `editor.${name}`, (value) => style({ counter_style: value })),
    null,
    { text: `${t("editor.startingNumber")} ${state.counterNumber}`, run: async () => {
      const number = await ask({ title: t("editor.startingNumber"), field: t("editor.startingNumber"), value: String(state.counterNumber) });
      if (Number(number) >= 1) send({ op: "counterNumber", number: Math.min(9999, Math.round(Number(number))) });
    } },
  ])),
  lock: () => pill(state.drawsOver ? "locked" : "unlocked", t(state.drawsOver ? "editor.lockClosedHint" : "editor.lockOpenHint"), () => send({ op: "drawsOver", on: !state.drawsOver }), state.drawsOver ? ".on" : ""),
  redaction: () => option(t("editor.redactionStyle"), t(`tool.${state.redaction}`), (anchor) => showMenu(anchor, ["pixelate", "secureBlur", "blur", "blackOut"].map((name) => ({ text: t(`tool.${name}`), isOn: state.redaction === name, run: () => send({ op: "redaction", style: name }) }))), ".wide"),
  strength: () => state.redaction !== "blackOut" && option(t("editor.strength"), icon("advanced", 15), (anchor) => showMenu(anchor, slider(t("editor.strength"), state.style.effect_strength, {}, (value) => style({ effect_strength: value })))),
  form: () => option(t("editor.spotlightShape"), icon("spotlight", 15), (anchor) => showMenu(anchor, choice(FORMS, state.spotlightForm, (name) => name, (value) => send({ op: "spotlightForm", form: value })))),
  dimming: () => option(t("editor.dimming"), icon("advanced", 15), (anchor) => showMenu(anchor, slider(t("editor.dimming"), state.spotlightStrength, { min: 0.2, max: 0.9 }, (value) => send({ op: "spotlightStrength", strength: value })))),
};

const setTool = async (tool) => (await commit(), send({ op: "tool", tool }));

function bars() {
  // A list or slider that is open keeps the button it hangs from.
  if (document.querySelector(".menu .slide")) return;
  if (state.tool === "crop") return cropBars();
  const options = OPTIONS[state.optionsTool ?? state.tool] ?? [];
  top.replaceChildren(
    pill("crop", `${t("editor.crop")} (K)`, () => setTool("crop")),
    pill("addPicture", t("editor.addScreenshot"), addPicture),
    pill("background", `${t("background.title")} (B)`, () => toggleBackground(), panel.element.hidden ? "" : ".on"),
    el("div.gap"),
    el("div.strip", { role: "toolbar", "aria-label": t("editor.tools") }, TOOLS.map(([tool, picture, name, key]) => el(`button${state.tool === tool ? ".on" : ""}`, { title: `${t(`tool.${name}`)} (${key.toUpperCase()})`, "aria-label": t(`tool.${name}`), "aria-pressed": String(state.tool === tool), onclick: () => setTool(tool) }, icon(picture, 16)))),
    el("div.gap"),
    ...options.map((name) => MAKERS[name]()).filter(Boolean),
    el("div.space"),
    el("button.pill", { onclick: () => leave("saveAs") }, t("editor.saveAs")),
    el("button.pill.main", { title: t("editor.doneHint"), onclick: () => leave("done") }, t("common.done")));
  const drag = el("button.pill.dragme", { title: t("editor.dragMeHint"), "aria-label": t("editor.dragMeLabel"), onpointerdown: async (event) => event.button === 0 && ((await commit()), invoke("editor_drag")) }, icon("grip", 12), t("editor.dragMe"), icon("grip", 12));
  foot.replaceChildren(zoomPill(), drag, el("div.space"),
    pill("share", t("common.upload"), () => leave("upload")),
    pill("pin", t("common.pinToScreen"), () => leave("pin")),
    pill("copy", t("common.copy"), () => leave("copy")));
}

const zoomText = el("span.digits");
canvas.onzoom = () => (zoomText.textContent = `${canvas.percent}%`);
const zoomPill = () => option(t("editor.zoom"), zoomText, (anchor) => showMenu(anchor, [
  { text: t("mainMenu.zoomToFit"), isOn: canvas.fits, keys: "Ctrl+0", run: () => canvas.setPercent(null) },
  { text: t("mainMenu.zoomIn"), keys: "Ctrl++", run: () => canvas.setPercent(canvas.percent * 1.25) },
  { text: t("mainMenu.zoomOut"), keys: "Ctrl+−", run: () => canvas.setPercent(canvas.percent / 1.25) },
  null,
  ...[50, 100, 200, 400].map((percent) => ({ text: `${percent}%`, isOn: !canvas.fits && canvas.percent === percent, run: () => canvas.setPercent(percent) })),
]), ".wide");

function cropBars() {
  const { crop, cropAspect, outputScale } = state;
  const isRatio = (w, h) => cropAspect.aspect === "ratio" && cropAspect.w === w && cropAspect.h === h;
  const aspectName = cropAspect.aspect === "ratio" ? `${cropAspect.w}:${cropAspect.h}` : t(cropAspect.aspect === "original" ? "settings.option.original" : "editor.freeform");
  const aspect = (name, w = 0, h = 0) => () => send({ op: "cropAspect", aspect: name, w, h });
  const field = (name, side) => {
    const input = el("input.digits", { type: "number", min: 1, value: Math.round(crop?.[side] ?? 0), "aria-label": t(name), onfocus: () => input.select() });
    input.addEventListener("change", () => send({ op: "cropSize", w: Math.round(crop.w), h: Math.round(crop.h), [side]: Math.max(1, Math.round(Number(input.value))) }));
    return input;
  };
  const [w, h] = state.finalSize;
  const scaled = (percent) => ({ text: `${percent}%`, isOn: Math.abs(outputScale - percent / 100) < 0.005, run: () => send({ op: "outputScale", scale: percent / 100 }) });
  const fill = state.canvasFill;
  top.replaceChildren(
    el("div.space"),
    pill("crop", t("editor.crop"), () => send({ op: "cancelCrop" }), ".on"),
    option(t("editor.aspectRatio"), aspectName, (anchor) => showMenu(anchor, [
      { text: t("editor.freeform"), isOn: cropAspect.aspect === "freeform", run: aspect("freeform") },
      { text: t("settings.option.original"), isOn: cropAspect.aspect === "original", run: aspect("original") },
      null,
      ...RATIOS.map(([rw, rh]) => ({ text: rw === rh ? t("allInOne.squareRatio", { ratio: "1:1" }) : `${rw}:${rh}`, isOn: isRatio(rw, rh), run: aspect("ratio", rw, rh) })),
      null,
      { text: t("editor.customRatio"), run: async () => {
        const [, rw, rh] = (await ask({ title: t("editor.customRatio").replace("…", ""), field: t("editor.aspectRatio"), value: "16:10" }))?.match(/^(\d+)\s*[:x×/]\s*(\d+)$/) ?? [];
        if (rw) aspect("ratio", Number(rw), Number(rh))();
      } },
    ]), ".wide"),
    field("editor.width", "w"),
    pill("swap", t("editor.swapSides"), () => crop && send({ op: "cropSize", w: Math.round(crop.h), h: Math.round(crop.w) })),
    field("editor.height", "h"),
    option(t("editor.canvasFill"), el("span.dot", { style: { background: `rgba(${fill.r}, ${fill.g}, ${fill.b}, ${fill.a / 255})` } }), (anchor) => showMenu(anchor, el("div.palette", {},
      [["000000", "black"], ["FFFFFF", "white"]].map(([value, name]) => el("button", { title: t(`color.${name}`), style: { background: `#${value}` }, onclick: () => (closeMenu(), send({ op: "canvasFill", color: color(value) })) })),
      el("button.clear", { title: t("settings.option.transparent"), style: { background: "conic-gradient(#fff 25%, #b8b8b8 0 50%, #fff 0 75%, #b8b8b8 0)" }, onclick: () => (closeMenu(), send({ op: "canvasFill", color: { r: 0, g: 0, b: 0, a: 0 } })) }),
      anyColor("any", "#808080", (value) => (closeMenu(), send({ op: "canvasFill", color: value })))))),
    pill("rotate", t("editor.rotateLeft"), () => send({ op: "rotate" })),
    pill("flip", t("editor.flipHint"), (event) => send({ op: "flip", vertical: event.altKey })),
    el("span", {}, t("editor.imageSizeLabel")),
    option(t("editor.imageSize"), `${w} × ${h} px`, (anchor) => showMenu(anchor, [...[100, 75, 50, 25].map(scaled), null, { text: t("editor.customEllipsis"), run: async () => {
      const percent = Number((await ask({ title: t("editor.setSize"), detail: t("editor.sizeNote", { width: Math.round(w / outputScale), height: Math.round(h / outputScale) }), field: t("editor.imageSize"), value: String(Math.round(outputScale * 100)) }))?.replace("%", ""));
      if (percent >= 5 && percent <= 100) scaled(percent).run();
    } }]), ".wide"),
    el("div.space"),
    el("button.pill", { onclick: () => send({ op: "cancelCrop" }) }, t("common.cancel")),
    el("button.pill.main", { onclick: () => send({ op: "applyCrop" }) }, t("editor.crop")));
  foot.replaceChildren(zoomPill(), el("div.gap"),
    el("label.check", { title: t("editor.snapHint") }, el("input", { type: "checkbox", checked: state.snapping, onchange: (event) => send({ op: "snapping", on: event.target.checked }) }), t("editor.snapToEdges")),
    el("div.space"),
    el("button.pill", { disabled: !state.canRevert, onclick: () => send({ op: "revert" }) }, t("editor.revert")));
}

function toggleBackground(on = panel.element.hidden) {
  panel.toggle(on);
  if (on && !state.background && settings.backgroundLastUsed) send({ op: "background", background: settings.backgroundLastUsed });
  else if (on && !state.background) send({ op: "background", background: START });
  if (settings.backgroundRememberOpen) invoke("change_settings", { values: { backgroundPanelWasOpen: on } });
  bars();
  canvas.layout();
}

async function addPicture(event) {
  const { items } = await invoke("history_items");
  const add = (from) => async () => (await invoke("editor_add", { from })) && send({ op: "look" });
  const others = items.filter((item) => item.ending === "png" && `editor-${item.id}` !== label).slice(0, 8);
  showMenu(event.currentTarget ?? event.target, [
    { text: t("editor.fromFile"), icon: "file", run: add("object") },
    { text: t("mainMenu.paste"), icon: "copy", run: add("paste") },
    others.length ? null : undefined,
    ...others.map((item) => ({ text: item.name, icon: "wallpaper", run: add(item.id) })),
  ].filter((entry) => entry !== undefined));
}

async function leave(action) {
  await commit();
  if (state.background && state.background.fill.type !== "image") invoke("change_settings", { values: { backgroundLastUsed: state.background } });
  const isDone = await invoke("editor_leave", { action }).catch((error) => ask({ title: t("alert.captureFailed"), detail: String(error), buttons: [[t("common.ok"), null, true]] }));
  if (isDone && action !== "done" && action !== "discard") send({ op: "look" });
  return isDone;
}

async function close() {
  await commit();
  if (!state.changed) return leave("discard");
  if (document.querySelector("dialog")) return;
  const answer = await ask({ title: t("editor.saveQuestion"), detail: t("editor.saveQuestionDetail"), buttons: [[t("editor.dontSave"), "discard"], [t("common.cancel"), null], [t("common.saveShort"), "done", true]] });
  if (answer) leave(answer);
}
await listen("close-asked", close);
await listen("settings", ({ payload }) => {
  settings = payload;
  if (state) panel.show(state, settings);
});

// --- the keys

const STEPS = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] };
addEventListener("keydown", async (event) => {
  if (event.target.matches("input, select, textarea") || document.querySelector("dialog")) return;
  const key = event.key.toLowerCase();
  const does = (run) => (event.preventDefault(), run());
  if (isControl(event)) {
    const shifted = event.shiftKey;
    const commands = {
      z: () => send({ op: shifted ? "redo" : "undo" }), y: () => send({ op: "redo" }),
      c: () => (shifted || !state.selected ? leave("copy") : send({ op: "copy" })),
      v: async () => (copied ? send({ op: "paste", json: copied }) : (await invoke("editor_add", { from: "paste" })) && send({ op: "look" })),
      x: async () => state.selected && ((await send({ op: "copy" })), send({ op: "delete" })),
      d: () => send({ op: "duplicate" }), s: () => leave(shifted ? "saveAs" : "save"), u: () => leave("upload"),
      i: async () => (await invoke("editor_add", { from: "object" })) && send({ op: "look" }),
      w: close, enter: () => leave("done"), 0: () => canvas.setPercent(null), 1: () => canvas.setPercent(100),
      "+": () => canvas.setPercent(canvas.percent * 1.25), "=": () => canvas.setPercent(canvas.percent * 1.25), "-": () => canvas.setPercent(canvas.percent / 1.25),
    };
    if (commands[key]) does(commands[key]);
    return;
  }
  if (event.altKey) return;
  const step = STEPS[event.key];
  if (step && (state.selected || state.tool === "crop")) return does(() => send({ op: "nudge", dx: step[0] * (event.shiftKey ? 10 : 1), dy: step[1] * (event.shiftKey ? 10 : 1) }));
  if (key === "delete" || key === "backspace") return does(() => send({ op: "delete" }));
  if (key === "escape") return does(() => send({ op: state.tool === "crop" ? "cancelCrop" : "clearSelection" }));
  if (key === "enter" && state.tool === "crop") return does(() => send({ op: "applyCrop" }));
  if (key === "=" || key === "-") return does(() => send({ op: "stepSize", up: key === "=" }));
  if (key === "b") return does(() => toggleBackground());
  if (key === "k") return does(() => setTool("crop"));
  const tool = TOOLS.find((entry) => entry[3] === key);
  if (tool) does(() => setTool(tool[0]));
});

await send({ op: "look" });
bars();
if (state.background || (settings.backgroundRememberOpen && settings.backgroundPanelWasOpen)) {
  panel.show(state, settings);
  panel.toggle(true);
  bars();
}
ready(true);
