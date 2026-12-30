// Trims a recording. The app decodes each picture; this shows them.
import { el, iconButton, invoke, listen, paintRange, picture, ready, t } from "./common.js";
import { icon } from "./icons.js";

const QUALITIES = [["VeryLow", 0.12], ["Low", 0.25], ["Medium", 0.45], ["High", 0.65], ["VeryHigh", 0.85], ["Maximum", 1]];
const movie = await invoke("trim_state");
const { duration, label } = movie;
let start = 0, end = duration, now = 0, quality = QUALITIES.length - 1, playing = 0;

const load = (time, side) => new Promise((done) => {
  const image = new Image();
  image.onload = () => done(image);
  image.onerror = () => done(null);
  image.src = picture(`frame/${label}/${time.toFixed(4)}/${side}`);
});

const canvas = el("canvas", { width: movie.width, height: movie.height });
const clock = (seconds) => `${Math.floor(seconds / 60)}:${(seconds % 60).toFixed(1).padStart(4, "0")}`;
const time = el("div.time.digits");
let loading = false, wanted = null;

/** Shows the picture at `at`; while one loads only the newest wish is kept. */
async function show(at) {
  now = Math.max(0, Math.min(at, duration));
  place();
  wanted = now;
  if (loading) return;
  loading = true;
  while (wanted !== null) {
    const next = wanted;
    wanted = null;
    const image = await load(next, 1280);
    if (image) {
      if (canvas.width !== image.width) Object.assign(canvas, { width: image.width, height: image.height });
      canvas.getContext("2d").drawImage(image, 0, 0);
    }
  }
  loading = false;
}

// --- the strip

const pictures = el("div.pictures");
const cuts = [el("div.cut"), el("div.cut")];
const kept = el("div.kept");
const ends = [el("div.end.start", { role: "slider", tabIndex: 0, "aria-label": t("trim.start") }), el("div.end.finish", { role: "slider", tabIndex: 0, "aria-label": t("trim.end") })];
const line = el("div.now");
const reel = el("div.reel", { title: t("trim.hint") }, pictures, ...cuts, kept, ...ends, line);

function place() {
  const part = (seconds) => `${(seconds / duration) * 100}%`;
  Object.assign(cuts[0].style, { left: 0, width: part(start) });
  Object.assign(cuts[1].style, { left: part(end), right: 0 });
  Object.assign(kept.style, { left: part(start), width: part(end - start) });
  ends[0].style.left = part(start);
  ends[1].style.left = `calc(${part(end)} - 11px)`;
  line.style.left = part(now);
  time.textContent = t("trim.lengthOf", { kept: clock(end - start), total: clock(duration) });
  size.textContent = t("video.estimatedSize", { size: t("video.aboutSize", { size: bytes() }) });
}

function setEnd(index, seconds) {
  const least = Math.min(0.2, duration);
  if (index === 0) start = Math.max(0, Math.min(seconds, end - least));
  else end = Math.min(duration, Math.max(seconds, start + least));
  show(index === 0 ? start : end);
}
reel.addEventListener("pointerdown", (event) => {
  stop();
  const index = ends.indexOf(event.target);
  const at = (e) => ((e.clientX - reel.getBoundingClientRect().left) / reel.clientWidth) * duration;
  const move = (e) => (index >= 0 ? setEnd(index, at(e)) : show(Math.max(start, Math.min(at(e), end))));
  reel.setPointerCapture(event.pointerId);
  move(event);
  reel.addEventListener("pointermove", move);
  reel.addEventListener("pointerup", () => reel.removeEventListener("pointermove", move), { once: true });
});

// --- playing

function stop() {
  cancelAnimationFrame(playing);
  playing = 0;
  play.replaceChildren(icon("play", 14));
}
function toggle() {
  if (playing) return stop();
  if (now >= end - 0.05 || now < start) now = start;
  const from = performance.now() - now * 1000;
  play.replaceChildren(icon("pause", 14));
  const step = () => {
    const at = (performance.now() - from) / 1000;
    if (at >= end) return (show(end), stop());
    show(at);
    playing = requestAnimationFrame(step);
  };
  playing = requestAnimationFrame(step);
}
const play = iconButton("button.pill.square", "play", t("trim.play"), toggle, 14);

// --- the size and quality

const field = (key, value) => el("input.digits", { type: "number", min: 16, max: movie[key], value, "aria-label": t(`editor.${key}`) });
const width = field("width", movie.width), height = field("height", movie.height);
const sizes = [1, 0.75, 0.5, 0.25];
const even = (value) => Math.max(16, Math.round(value / 2) * 2);
const dimensions = el("select", { "aria-label": t("video.dimensions") },
  sizes.map((part) => el("option", {}, part === 1 ? t("video.sizeNamed", { width: movie.width, height: movie.height, name: t("video.shapeOriginal") }) : `${even(movie.width * part)} x ${even(movie.height * part)}`)),
  el("option", {}, t("video.sizeCustom")));
dimensions.addEventListener("change", () => {
  const part = sizes[dimensions.selectedIndex];
  if (part) [width.value, height.value] = part === 1 ? [movie.width, movie.height] : [even(movie.width * part), even(movie.height * part)];
  place();
});
width.addEventListener("change", () => ((height.value = even((width.value * movie.height) / movie.width)), (dimensions.selectedIndex = sizes.length), place()));
height.addEventListener("change", () => ((width.value = even((height.value * movie.width) / movie.height)), (dimensions.selectedIndex = sizes.length), place()));

const qualityName = el("span");
const range = el("input", { type: "range", min: 0, max: QUALITIES.length - 1, step: 1, value: quality, "aria-label": t("video.qualityLabel") });
range.value = quality;
const rate = () => {
  quality = Number(range.value);
  qualityName.textContent = t(`video.quality${QUALITIES[quality][0]}`);
  paintRange(range);
};
range.addEventListener("input", () => (rate(), place()));
rate();

const size = el("small.digits");
function bytes() {
  const share = ((end - start) / duration) * ((width.value * height.value) / (movie.width * movie.height)) * QUALITIES[quality][1];
  const value = movie.size * share;
  return value >= 1e6 ? `${(value / 1e6).toFixed(1)} MB` : `${Math.max(1, Math.round(value / 1e3))} KB`;
}

// --- leaving

const save = async (elsewhere) => {
  stop();
  document.body.classList.add("off");
  try {
    await invoke("trim_save", { start, end, width: Number(width.value), height: Number(height.value), quality: QUALITIES[quality][1], elsewhere });
  } catch (error) {
    time.textContent = String(error);
  }
  document.body.classList.remove("off");
};
await listen("trim", ({ payload }) => (time.textContent = t("trim.progress", { percent: payload })));

document.body.append(el("div.screen", {}, canvas), el("div.below", {},
  time,
  el("div.lane", {}, play, reel),
  el("div.group", {},
    el("span", {}, t("video.qualityLabel")), el("div.row", {}, range, qualityName),
    el("span", {}, t("video.dimensions")), el("div.row", {}, dimensions, width, "×", height)),
  el("div.last", {},
    el("button.pill", { onclick: () => invoke("close_me") }, t("common.cancel")), size, el("div.space"),
    el("button.pill", { onclick: () => save(true) }, t("common.saveAs")),
    el("button.pill.main", { onclick: () => save(false) }, t("common.done")))));

addEventListener("keydown", (event) => {
  if (event.target.matches("input, select")) return;
  const index = ends.indexOf(document.activeElement);
  const step = { ArrowLeft: -0.1, ArrowRight: 0.1 }[event.key];
  if (event.key === " ") (event.preventDefault(), toggle());
  else if (event.key === "Escape") invoke("close_me");
  else if (step && index >= 0) setEnd(index, [start, end][index] + step);
  else if (step) show(now + step);
});
place();
await show(0);
ready(true);
for (let i = 0; i < 10; i++) {
  const image = await load(((i + 0.5) / 10) * duration, 160);
  if (!image) continue;
  const small = el("canvas", { width: image.width, height: image.height });
  small.getContext("2d").drawImage(image, 0, 0);
  pictures.append(small);
}
