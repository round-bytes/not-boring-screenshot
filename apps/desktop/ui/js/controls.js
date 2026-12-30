// The controls of a running recording.
import { el, iconButton, invoke, ready, t } from "./common.js";
import { icon } from "./icons.js";

const act = (action) => () => invoke("recording_do", { action });
const time = el("span.digits", {}, "0:00");
const pause = iconButton("button", "pause", t("recording.pause"), act("pause"), 18);
document.body.append(el("div.panel.controls", {},
  el("button.stop", { title: t("recording.stop"), onclick: act("stop") }, icon("stop", 20), time),
  pause,
  iconButton("button", "restart", t("recording.restart"), act("restart"), 18),
  iconButton("button", "discard", t("recording.discard"), act("discard"), 18),
  el("div.grip", { "data-tauri-drag-region": true }, icon("gripUp", 14))));

let wasPaused = false;
setInterval(async () => {
  const state = await invoke("recording_state");
  if (!state) return;
  const seconds = Math.floor(state.seconds);
  time.textContent = `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`;
  if (state.paused !== wasPaused) {
    wasPaused = state.paused;
    pause.replaceChildren(icon(wasPaused ? "play" : "pause", 18));
    pause.title = t(wasPaused ? "recording.resume" : "recording.pause");
  }
}, 200);
ready();
