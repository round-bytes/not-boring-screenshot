// The editor's canvas: the picture, the annotations over it, and the pointer.
// The app draws both; this places them and scrolls and zooms.
import { el, invoke, report } from "./common.js";

const AROUND = 24;
const REACH = 60;

async function bitmap(command, values) {
  const buffer = await invoke(command, values);
  const [width, height] = new Uint32Array(buffer.slice(0, 8));
  return new ImageData(new Uint8ClampedArray(buffer, 8), width, height);
}

export class Canvas {
  /** `send(op)` runs one operation and answers the state after it. */
  constructor(view, send) {
    Object.assign(this, { view, send, zoom: 0, fits: true, state: null });
    this.stage = el("canvas", { id: "stage" });
    this.overlay = el("canvas", { id: "overlay" });
    this.spread = el("div", { style: { position: "relative" } }, this.stage);
    view.append(this.spread);
    view.after(this.overlay);
    view.addEventListener("scroll", () => this.drawOverlay());
    new ResizeObserver(() => this.layout()).observe(view);
    view.addEventListener("pointerdown", (event) => this.#down(event));
    view.addEventListener("pointermove", (event) => this.#hover(event));
    view.addEventListener("wheel", (event) => this.#wheel(event), { passive: false });
  }

  async show(state) {
    const isNew = !this.state || this.state.stageRevision !== state.stageRevision;
    const before = this.state && JSON.stringify([this.state.frame, this.state.stage]);
    this.state = state;
    if (isNew) await this.#drawStage();
    if (isNew || before !== JSON.stringify([state.frame, state.stage])) this.layout();
    else this.drawOverlay();
  }

  async #drawStage() {
    const image = await bitmap("editor_stage").catch(report);
    if (!image) return;
    this.stage.width = image.width;
    this.stage.height = image.height;
    this.stage.getContext("2d").putImageData(image, 0, 0);
  }

  get percent() {
    return Math.round(this.zoom * this.state.scale * 100);
  }

  /** The zoom at which the whole frame is seen, but never over its own size. */
  #fitting() {
    const { frame, scale } = this.state;
    const { clientWidth: w, clientHeight: h } = this.view;
    return Math.max(0.02, Math.min((w - 2 * AROUND) / frame.w, (h - 2 * AROUND) / frame.h, 1 / scale));
  }

  setPercent(percent, about) {
    this.fits = percent === null;
    const old = this.zoom;
    const next = this.fits ? this.#fitting() : Math.max(0.05, Math.min(percent / 100, 8)) / this.state.scale;
    const box = this.view.getBoundingClientRect();
    const x = (about?.clientX ?? box.left + box.width / 2) - box.left;
    const y = (about?.clientY ?? box.top + box.height / 2) - box.top;
    const held = this.#pointAt(x, y);
    this.zoom = next;
    this.layout();
    if (old && !this.fits) {
      this.view.scrollLeft += this.#place(held.x, "x") - x;
      this.view.scrollTop += this.#place(held.y, "y") - y;
    }
    this.onzoom?.();
  }

  layout() {
    if (!this.state) return;
    if (this.fits) this.zoom = this.#fitting();
    const { frame, stage } = this.state;
    const { clientWidth, clientHeight } = this.view;
    const width = frame.w * this.zoom, height = frame.h * this.zoom;
    const full = { w: Math.max(clientWidth, width + 2 * AROUND), h: Math.max(clientHeight, height + 2 * AROUND) };
    this.origin = { x: (full.w - width) / 2, y: (full.h - height) / 2 };
    Object.assign(this.spread.style, { width: `${full.w}px`, height: `${full.h}px` });
    Object.assign(this.stage.style, {
      left: `${this.origin.x + (stage.x - frame.x) * this.zoom}px`,
      top: `${this.origin.y + (stage.y - frame.y) * this.zoom}px`,
      width: `${stage.w * this.zoom}px`,
      height: `${stage.h * this.zoom}px`,
      imageRendering: this.zoom * devicePixelRatio > 2 ? "pixelated" : "auto",
    });
    this.drawOverlay();
    this.onzoom?.();
  }

  #place(value, axis) {
    const [start, scroll] = axis === "x" ? [this.origin.x, this.view.scrollLeft] : [this.origin.y, this.view.scrollTop];
    return start + (value - this.state.frame[axis]) * this.zoom - scroll;
  }

  #pointAt(x, y) {
    const { frame } = this.state;
    if (!this.origin || !this.zoom) return { x: 0, y: 0 };
    return { x: (x + this.view.scrollLeft - this.origin.x) / this.zoom + frame.x, y: (y + this.view.scrollTop - this.origin.y) / this.zoom + frame.y };
  }

  /** Where a point of the picture is on the page. */
  position(x, y) {
    return { x: this.view.offsetLeft + this.#place(x, "x"), y: this.view.offsetTop + this.#place(y, "y") };
  }

  /** Only the last of several calls is drawn. */
  async drawOverlay() {
    if (this.drawing) return void (this.again = true);
    this.drawing = true;
    do {
      this.again = false;
      await this.#renderOverlay().catch(report);
    } while (this.again);
    this.drawing = false;
  }

  async #renderOverlay() {
    const { frame } = this.state;
    const { clientWidth, clientHeight } = this.view;
    const reach = REACH / this.zoom;
    const from = this.#pointAt(0, 0), to = this.#pointAt(clientWidth, clientHeight);
    const left = Math.max(from.x, frame.x - reach), top = Math.max(from.y, frame.y - reach);
    const right = Math.min(to.x, frame.x + frame.w + reach), bottom = Math.min(to.y, frame.y + frame.h + reach);
    if (right <= left || bottom <= top) return;
    const dots = this.zoom * devicePixelRatio;
    const width = Math.max(1, Math.round((right - left) * dots)), height = Math.max(1, Math.round((bottom - top) * dots));
    const image = await bitmap("editor_overlay", { source: { x: left, y: top, w: width / dots, h: height / dots }, width, height, density: devicePixelRatio });
    if (this.overlay.width !== width || this.overlay.height !== height) Object.assign(this.overlay, { width, height });
    this.overlay.getContext("2d").putImageData(image, 0, 0);
    const at = this.position(left, top);
    Object.assign(this.overlay.style, { left: `${at.x}px`, top: `${at.y}px`, width: `${width / devicePixelRatio}px`, height: `${height / devicePixelRatio}px` });
  }

  #point(event) {
    const box = this.view.getBoundingClientRect();
    const { x, y } = this.#pointAt(event.clientX - box.left, event.clientY - box.top);
    return { x, y, mods: { shift: event.shiftKey, alt: event.altKey, ctrl: event.ctrlKey || event.metaKey }, zoom: this.zoom };
  }

  async #down(event) {
    const box = this.view.getBoundingClientRect();
    const onScrollBar = event.clientX - box.left > this.view.clientWidth || event.clientY - box.top > this.view.clientHeight;
    if (event.button !== 0 || onScrollBar || (await this.onbeforedown?.())) return;
    this.view.setPointerCapture(event.pointerId);
    // Moves come faster than they are drawn: only the newest is sent.
    let newest = null, busy = false;
    const drain = async () => {
      if (busy) return;
      busy = true;
      while (newest) {
        const op = newest;
        newest = null;
        await this.send(op);
      }
      busy = false;
    };
    const first = this.send({ op: "down", ...this.#point(event), clicks: event.detail || 1 });
    const move = (e) => {
      newest = { op: "drag", ...this.#point(e) };
      first.then(drain);
    };
    const up = async (e) => {
      this.view.removeEventListener("pointermove", move);
      const op = { op: "up", ...this.#point(e) };
      await first;
      newest = null;
      while (busy) await new Promise((done) => setTimeout(done, 5));
      this.send(op);
    };
    this.view.addEventListener("pointermove", move);
    this.view.addEventListener("pointerup", up, { once: true });
  }

  async #hover(event) {
    if (event.buttons || this.asking || !this.state) return;
    this.asking = true;
    const { x, y, zoom } = this.#point(event);
    this.view.style.cursor = await invoke("editor_cursor", { x, y, zoom }).catch(() => "default");
    this.asking = false;
  }

  #wheel(event) {
    if (!event.ctrlKey && !event.metaKey) return;
    event.preventDefault();
    this.setPercent(this.zoom * this.state.scale * 100 * Math.exp(-event.deltaY / 300), event);
  }
}
