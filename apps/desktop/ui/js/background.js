// The Background panel.
import { el, iconButton, invoke, picture, showMenu, t, paintRange } from "./common.js";
import { icon } from "./icons.js";

const PLAIN = ["121212", "FFFFFF", "E23644", "F9861B", "F1A91F", "0A9151", "2388F6", "8A3AF1", null, "383838", "EBEBEB", "F9BEB6", "FFC669", "FBDF8F", "9CEABA", "A7D8F5", "D4B7F8"];
const RATIOS = [null, [1, 1], [4, 3], [5, 4], [3, 2], [16, 9], [9, 16]];
export const START = { fill: { type: "gradient", id: 3 }, padding: 80, inset: 0, auto_balance: false, shadow: 0.28, corners: 16, alignment: { h: "center", v: "center" }, ratio: { type: "auto" } };

export const color = (hex) => ({ r: parseInt(hex.slice(0, 2), 16), g: parseInt(hex.slice(2, 4), 16), b: parseInt(hex.slice(4, 6), 16), a: 255 });
export const hex = ({ r, g, b }) => [r, g, b].map((v) => v.toString(16).padStart(2, "0")).join("").toUpperCase();
export const anyColor = (what, value, oninput) => el(`span.${what}`, { title: t("color.chooseAny"), style: { position: "relative" } }, el("input", { type: "color", value, "aria-label": t("color.chooseAny"), onchange: (event) => oninput(color(event.target.value.slice(1))) }));

export class BackgroundPanel {
  constructor({ send, label, ask }) {
    Object.assign(this, { send, label, ask, all: false });
    this.element = el("aside.background", { "aria-label": t("background.title"), hidden: true });
  }

  /** Not while one of its sliders is held: that would let go of it. */
  show(state, settings) {
    this.state = state;
    this.settings = settings;
    if (!this.held && !this.element.hidden) this.#fill();
  }

  toggle(on) {
    this.element.hidden = !on;
    if (on) this.#fill();
  }

  #set(changes) {
    this.send({ op: "background", background: { ...START, ...(this.state.background ?? {}), ...changes } });
  }

  #fill() {
    const now = this.state.background;
    const fill = now?.fill;
    const swatch = (value, title, image) => {
      const isOn = fill && JSON.stringify(fill) === JSON.stringify(value);
      return el(`button${isOn ? ".on" : ""}`, { title, "aria-label": title, style: { backgroundImage: `url("${image}")` }, onclick: () => this.#set({ fill: value }) });
    };
    const gradients = Array.from({ length: this.all ? 20 : 10 }, (_, id) => swatch({ type: "gradient", id }, t("background.gradientName", { number: id + 1 }), picture(`gradient/${id}`)));
    const tones = ["light", "mid", "dark"].map((tone) => swatch({ type: "blurred", tone }, t("background.blurredName", { tone: t(`background.tone${tone[0].toUpperCase()}${tone.slice(1)}`) }), picture(`blurred/${this.label}/${tone}`)));
    const add = (from) => async () => (await invoke("editor_add", { from })) && this.send({ op: "look" });
    const plain = PLAIN.map((value) => {
      const next = value ? { type: "color", ...color(value) } : { type: "transparent" };
      const isOn = value ? fill?.type === "color" && hex(fill) === value : fill?.type === "transparent";
      return el(`button${value ? "" : ".clear"}${isOn ? ".on" : ""}`, { title: value ? `#${value}` : t("settings.option.transparent"), style: value ? { background: `#${value}` } : {}, onclick: () => this.#set({ fill: next }) });
    });
    const any = el("button.any", { title: t("color.chooseAny") }, el("input.under", { type: "color", "aria-label": t("color.chooseAny"), onchange: (event) => this.#set({ fill: { type: "color", ...color(event.target.value.slice(1)) } }) }));
    const heading = (key, extra) => el("h3", {}, t(key), extra);
    const scroll = this.element.scrollTop;
    this.element.replaceChildren(
      el("div.row", {},
        el("button.pill.preset", { onclick: (event) => this.#presets(event.currentTarget) }, t("background.presetsEllipsis"), icon("chevron", 11)),
        iconButton("button", "add", t("background.savePreset"), () => this.#keep(), 17)),
      el(`button.none${now ? "" : ".on"}`, { onclick: () => this.send({ op: "background", background: null }) }, t("common.none")),
      heading("background.gradients", el("button", { onclick: () => ((this.all = !this.all), this.#fill()) }, t(this.all ? "background.showLess" : "background.showMore"))),
      el("div.swatches", {}, gradients),
      heading("background.wallpapers"),
      el("div.swatches", {},
        el(`button${fill?.type === "image" ? ".on" : ""}`, { title: t("editor.desktopPicture"), style: { backgroundImage: `url("${picture("wallpaper")}")` }, onclick: add("wallpaper") }),
        el("button.more", { title: t("background.addImage"), onclick: add("background") }, icon("add", 14))),
      heading("background.blurred"),
      el("div.swatches", {}, tones),
      heading("background.plainColor"),
      el("div.colors", {}, plain, any),
      el("hr"),
      heading("background.padding"), this.#slider("padding", 300, 1),
      el("div.pair", {},
        el("div", {}, heading("background.inset"), this.#slider("inset", 100, 1)),
        el("label.check", { style: { alignSelf: "end" } }, el("input", { type: "checkbox", checked: now?.auto_balance, disabled: !now, onchange: (event) => this.#set({ auto_balance: event.target.checked }) }), t("background.autoBalance")),
        el("div", {}, heading("common.shadow"), this.#slider("shadow", 1, 0.01)),
        el("div", {}, heading("background.corners"), this.#slider("corners", 120, 1)),
        el("div", {}, heading("background.alignment"), this.#places(now?.alignment)),
        el("div", {}, heading("background.ratio"), this.#ratio(now?.ratio))));
    this.element.scrollTop = scroll;
  }

  #slider(name, max, step) {
    const now = this.state.background;
    const range = el("input", { type: "range", min: 0, max, step, value: now?.[name] ?? 0, "aria-label": t(name === "shadow" ? "common.shadow" : `background.${name}`) });
    range.value = now?.[name] ?? 0;
    paintRange(range);
    range.addEventListener("pointerdown", async () => {
      this.held = true;
      if (!this.state.background) await this.send({ op: "background", background: { ...START, padding: 0, shadow: 0, corners: 0 } });
      await this.send({ op: "beginAdjust" });
    });
    range.addEventListener("input", () => {
      paintRange(range);
      this.send({ op: "adjust", background: { ...START, ...(this.state.background ?? {}), [name]: Number(range.value) } });
    });
    range.addEventListener("change", async () => {
      this.held = false;
      await this.send({ op: "endAdjust" });
    });
    return range;
  }

  #places(alignment = { h: "center", v: "center" }) {
    const css = { start: "flex-start", center: "center", end: "flex-end" };
    const names = [["topLeft", "top", "topRight"], ["left", "centre", "right"], ["bottomLeft", "bottom", "bottomRight"]];
    return el("div.places", { class: this.state.background ? "places" : "places off" }, ["start", "center", "end"].flatMap((v, row) => ["start", "center", "end"].map((h, column) =>
      el(`button${alignment.h === h && alignment.v === v ? ".on" : ""}`, { title: t(`alignment.${names[row][column]}`), style: { justifyContent: css[h], alignItems: css[v] }, onclick: () => this.#set({ alignment: { h, v } }) }))));
  }

  #ratio(ratio = { type: "auto" }) {
    const name = (r) => (r ? `${r[0]}:${r[1]}` : t("common.auto"));
    const now = ratio.type === "ratio" ? `${ratio.w}:${ratio.h}` : t("common.auto");
    const select = el("select", { disabled: !this.state.background, "aria-label": t("background.ratio"), style: { width: "100%" }, onchange: () => {
      const chosen = RATIOS[select.selectedIndex];
      this.#set({ ratio: chosen ? { type: "ratio", w: chosen[0], h: chosen[1] } : { type: "auto" } });
    } }, RATIOS.map((r) => el("option", {}, name(r))));
    select.value = now;
    return select;
  }

  #presets(anchor) {
    const presets = this.settings.backgroundPresets;
    if (!presets.length) return showMenu(anchor, [{ text: t("background.noSavedPresets"), run() {} }]);
    const keep = (list) => invoke("change_settings", { values: { backgroundPresets: list } });
    showMenu(anchor, [
      ...presets.map((preset) => ({ text: preset.name, run: () => this.send({ op: "background", background: preset.background }) })),
      null,
      ...presets.map((preset) => ({ text: `${t("background.deletePreset")}: ${preset.name}`, icon: "discard", run: () => keep(presets.filter((p) => p !== preset)) })),
    ]);
  }

  async #keep() {
    if (!this.state.background || this.state.background.fill.type === "image") return;
    const name = await this.ask({ title: t("background.savePreset"), detail: t("editor.presetDetail"), field: t("editor.presetName") });
    if (!name) return;
    const preset = { id: crypto.randomUUID(), name: name.slice(0, 40), background: this.state.background };
    invoke("change_settings", { values: { backgroundPresets: [...this.settings.backgroundPresets, preset] } });
  }
}
