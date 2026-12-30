// A rectangle the user moves and sizes, kept inside the screen. Sizes here
// are in the display's own pixels; `k` of them make one on the page.
import { el } from "./common.js";

const EDGES = ["nw", "n", "ne", "e", "se", "s", "sw", "w"];
const THICK = 4;
const LONG = 18;
const REACH = 12;

/** `area` moved by one edge or corner to `x`, `y`; `ratio` is w / h or 0. */
export function resized(area, edge, x, y, ratio, width, height) {
  let left = area.x, top = area.y, right = area.x + area.w, bottom = area.y + area.h;
  const clamp = (v, most) => Math.max(0, Math.min(v, most));
  if (edge.includes("w")) left = clamp(x, width);
  if (edge.includes("e")) right = clamp(x, width);
  if (edge.includes("n")) top = clamp(y, height);
  if (edge.includes("s")) bottom = clamp(y, height);
  let next = { x: Math.min(left, right), y: Math.min(top, bottom), w: Math.max(1, Math.abs(right - left)), h: Math.max(1, Math.abs(bottom - top)) };
  if (ratio) {
    const byHeight = edge === "n" || edge === "s";
    let w = byHeight ? next.h * ratio : next.w;
    let h = byHeight ? next.h : next.w / ratio;
    const fixedX = edge.includes("w") ? area.x + area.w : area.x;
    const fixedY = edge.includes("n") ? area.y + area.h : area.y;
    const roomX = edge.includes("w") ? fixedX : width - fixedX;
    const roomY = edge.includes("n") ? fixedY : height - fixedY;
    const fit = Math.min(1, roomX / w, roomY / h);
    w *= fit;
    h *= fit;
    next = { x: edge.includes("w") ? fixedX - w : fixedX, y: edge.includes("n") ? fixedY - h : fixedY, w, h };
  }
  return next;
}

export const rounded = ({ x, y, w, h }) => ({ x: Math.round(x), y: Math.round(y), w: Math.max(1, Math.round(w)), h: Math.max(1, Math.round(h)) });

export class Frame {
  constructor({ k, width, height, onchange }) {
    Object.assign(this, { k, width, height, onchange, ratio: 0 });
    this.element = el("div.frame");
    for (const edge of EDGES) this.element.append(...this.#handle(edge));
    this.element.addEventListener("pointerdown", (event) => this.#drag(event, null));
  }

  #handle(edge) {
    const bars = [];
    const bar = (style) => bars.push(el("b", { style }));
    const out = `${-THICK / 2}px`;
    const side = { n: "top", s: "bottom", w: "left", e: "right" };
    if (edge.length === 2) {
      const [v, h] = [side[edge[0]], side[edge[1]]];
      bar({ [v]: out, [h]: out, width: `${LONG}px`, height: `${THICK}px` });
      bar({ [v]: out, [h]: out, width: `${THICK}px`, height: `${LONG}px` });
    } else if (edge === "n" || edge === "s") {
      bar({ [side[edge]]: out, left: `calc(50% - ${LONG / 2}px)`, width: `${LONG}px`, height: `${THICK}px` });
    } else {
      bar({ [side[edge]]: out, top: `calc(50% - ${LONG / 2}px)`, width: `${THICK}px`, height: `${LONG}px` });
    }
    const style = { cursor: `${edge}-resize` };
    const corner = edge.length === 2;
    for (const [name, has] of [["top", "n"], ["bottom", "s"], ["left", "w"], ["right", "e"]]) {
      if (edge.includes(has)) style[name] = `${-REACH}px`;
      else if (!corner && (name === "top" || name === "bottom") === (edge === "e" || edge === "w")) style[name] = `${REACH}px`;
    }
    if (corner || edge === "n" || edge === "s") style.height = `${REACH * 2}px`;
    if (corner || edge === "e" || edge === "w") style.width = `${REACH * 2}px`;
    bars.push(el("i", { style, onpointerdown: (event) => this.#drag(event, edge) }));
    return bars;
  }

  #drag(event, edge) {
    if (event.button !== 0) return;
    event.stopPropagation();
    const start = { x: event.clientX * this.k, y: event.clientY * this.k };
    const from = { ...this.area };
    const move = (e) => {
      const x = e.clientX * this.k, y = e.clientY * this.k;
      if (edge) return this.set(resized(from, edge, x, y, this.ratio || (e.shiftKey ? from.w / from.h : 0), this.width, this.height));
      this.set({ ...from, x: Math.max(0, Math.min(from.x + x - start.x, this.width - from.w)), y: Math.max(0, Math.min(from.y + y - start.y, this.height - from.h)) });
    };
    const up = () => {
      removeEventListener("pointermove", move);
      removeEventListener("pointerup", up);
    };
    addEventListener("pointermove", move);
    addEventListener("pointerup", up);
  }

  set(area) {
    this.area = rounded(area);
    const { x, y, w, h } = this.area;
    Object.assign(this.element.style, { left: `${x / this.k}px`, top: `${y / this.k}px`, width: `${w / this.k}px`, height: `${h / this.k}px` });
    this.onchange(this.area);
  }

  /** A size typed by the user, from the frame's middle. */
  resize(w, h) {
    w = Math.max(1, Math.min(w, this.width));
    h = Math.max(1, Math.min(h, this.height));
    const { x, y, w: ow, h: oh } = this.area;
    this.set({ x: Math.max(0, Math.min(x + (ow - w) / 2, this.width - w)), y: Math.max(0, Math.min(y + (oh - h) / 2, this.height - h)), w, h });
  }

  setRatio(ratio) {
    this.ratio = ratio;
    if (ratio) this.resize(this.area.w, Math.min(this.area.w / ratio, this.height));
  }
}
