// The Settings window: one tab a function, each drawn from the settings.
import { el, invoke, listen, paintRange, query, ready, t } from "./common.js";
import { icon } from "./icons.js";

const here = await invoke("about_here");
let settings = await invoke("settings");
let drive = await invoke("drive_state");
let tab = query.get("tab") || "general";
let recordingPart = "general";
let showsAdvancedDrive = false;

const change = async (values) => (settings = await invoke("change_settings", { values }));

// --- the parts of a pane

const check = (name, label, { onchange, value, disabled } = {}) => el("label.check", {}, el("input", { type: "checkbox", checked: value ?? settings[name], disabled, onchange: (event) => (onchange ? onchange(event.target.checked) : change({ [name]: event.target.checked })) }), label);
const note = (text) => el("small", {}, text);
const row = (label, ...values) => [el("div.label", {}, label), el("div.value", {}, values)];
const rows = (...parts) => el("div.rows", {}, parts.flat());
const rule = () => el("hr");

function choose(name, options, { wide = false, disabled, label = "", onchange } = {}) {
  const select = el(`select${wide ? ".wide" : ""}`, { disabled, "aria-label": label, onchange: () => {
    const value = options[select.selectedIndex][0];
    onchange ? onchange(value) : change({ [name]: value });
  } }, options.map(([, text]) => el("option", {}, text)));
  select.selectedIndex = Math.max(0, options.findIndex(([value]) => value === settings[name]));
  return select;
}

function slide(name, { min, max, step, label, names, values }) {
  const range = el("input", { type: "range", min, max, step, "aria-label": label });
  range.value = values ? Math.max(0, values.indexOf(settings[name])) : settings[name];
  paintRange(range);
  range.addEventListener("input", () => paintRange(range));
  range.addEventListener("change", () => change({ [name]: values ? values[range.value] : Number(range.value) }));
  const pick = (index) => {
    range.value = min + ((max - min) * index) / (names.length - 1);
    range.dispatchEvent(new Event("input"));
    range.dispatchEvent(new Event("change"));
  };
  return el("div.scale", {}, range, names && el("div.names", {}, names.map((text, index) => el("button", { onclick: () => pick(index), tabIndex: -1 }, text))));
}

const seconds = (count) => t("settings.option.seconds", { count });

// --- the panes

const ACTIONS = [
  ["showOverlayAfterCapture", "showOverlayAfterRecording", "afterCapture.showOverlay"],
  ["copyAfterCapture", "copyAfterRecording", "afterCapture.copy"],
  ["saveAfterCapture", "saveAfterRecording", "common.saveShort"],
  ["uploadAfterCapture", "uploadAfterRecording", "afterCapture.upload"],
  ["annotateAfterCapture", null, "afterCapture.annotate"],
  ["pinAfterCapture", null, "common.pinToScreenSentence"],
  [null, "openVideoEditorAfterRecording", "afterCapture.openVideoEditor"],
];

const PANES = {
  general() {
    const cell = (name, key, label) => el("td", {}, name ? el("input", { type: "checkbox", checked: settings[name], "aria-label": t(key, { action: label }), onchange: (event) => change({ [name]: event.target.checked }) }) : "–");
    return rows(
      row(t("settings.general.startup"), check("", t("settings.general.startAtLogin"), { value: here.login, onchange: async (on) => {
        here.login = on;
        await invoke("start_at_login", { on });
      } })),
      row(t("settings.general.sounds"), check("playSounds", t("settings.general.playSounds"))),
      rule(),
      row(t("settings.general.exportLocation"), el("div.line", {}, el("button.plate", { title: here.folder, onclick: async () => {
        const folder = await invoke("choose_folder");
        if (folder) (here.folder = folder), show();
      } }, here.folder.split(/[\\/]/).pop() || here.folder, "…"))),
      here.icons && row(t("settings.general.desktopIcons"), check("hideDesktopIconsWhileCapturing", t("settings.general.hideWhileCapturing"))),
      rule(),
      row(t("settings.general.afterCapture"), note(t("settings.general.afterCaptureNote"))),
      el("div.after", {}, el("table", {},
        el("thead", {}, el("tr", {}, el("th", {}, t("settings.general.screenshotColumn")), el("th", {}, t("settings.general.recordingColumn")), el("th", {}, t("settings.general.action")))),
        el("tbody", {}, ACTIONS.map(([shot, movie, name]) => el("tr", {}, cell(shot, "settings.general.actionScreenshots", t(name)), cell(movie, "settings.general.actionRecordings", t(name)), el("td", {}, t(name))))))));
  },

  wallpaper() {
    const look = (name, label) => el(`button${settings.windowBackground === name ? ".on" : ""}`, { onclick: async () => (await change({ windowBackground: name }), show()) }, el(`i.${name}`), t(label));
    return rows(
      row(t("settings.wallpaper.windowScreenshots"), el("div.looks", {}, look("wallpaper", "settings.option.withWallpaper"), look("transparent", "settings.option.transparent")), note(t("settings.wallpaper.windowNoteDesktop"))),
      row(t("settings.wallpaper.paddingLabel"), slide("windowPadding", { min: 0, max: 1, step: 0.05, label: t("settings.wallpaper.padding"), names: [t("common.min"), t("common.defaultValue"), t("common.max")] })),
      row(t("settings.shadowLabel"), check("windowShadow", t("settings.wallpaper.captureShadow"))));
  },

  shortcuts: shortcuts,

  quickAccess() {
    const enabled = settings.autoCloseEnabled;
    return rows(
      row(t("settings.quickAccess.position"), choose("overlaySide", [["left", t("settings.option.left")], ["right", t("settings.option.right")]], { wide: true })),
      row(t("settings.quickAccess.multiDisplay"), check("moveOverlayToActiveScreen", t("settings.quickAccess.moveToActive")), note(t("settings.quickAccess.moveToActiveNote"))),
      row(t("settings.quickAccess.overlaySizeLabel"), slide("overlaySize", { min: 0, max: 4, step: 1, label: t("settings.quickAccess.overlaySize") })),
      rule(),
      row(t("settings.quickAccess.autoClose"),
        check("autoCloseEnabled", t("settings.quickAccess.enable"), { onchange: async (on) => (await change({ autoCloseEnabled: on }), show()) }),
        el("div.line", {}, el("span.under-label", {}, t("settings.quickAccess.action")), choose("autoCloseAction", [["close", t("common.close")], ["saveAndClose", t("settings.option.saveAndClose")]], { disabled: !enabled })),
        el("div.line", {}, el("span.under-label", {}, t("settings.quickAccess.interval")), choose("autoCloseSeconds", [[10, t("settings.option.tenSeconds")], [30, t("settings.option.thirtySeconds")], [60, t("settings.option.oneMinute")], [300, t("settings.option.fiveMinutes")], [600, t("settings.option.tenMinutes")]], { disabled: !enabled }))),
      row(t("settings.quickAccess.dragAndDrop"), check("closeAfterDragging", t("settings.quickAccess.closeAfterDragging")), note(t("settings.quickAccess.closeAfterDraggingNote"))),
      row(t("settings.quickAccess.cloudUpload"), check("closeAfterUploading", t("settings.quickAccess.closeAfterUploading"))),
      row(t("settings.quickAccess.saveButton"), choose("saveButtonBehavior", [["exportLocation", t("settings.option.saveToExport")], ["askEveryTime", t("settings.option.askEveryTime")]], { wide: true }), note(t("settings.quickAccess.saveButtonNote"))));
  },

  recording() {
    const parts = {
      general: () => rows(
        row(t("settings.recording.controls"), check("showRecordingControls", t("settings.recording.showControls"))),
        row(t("settings.cursor"), check("showCursorInRecordings", t("settings.recording.showCursor")), check("highlightClicks", t("settings.recording.highlightClicks"))),
        row(t("settings.recording.area"), check("dimScreenWhileRecording", t("settings.recording.dimScreen")), check("showRecordingCountdown", t("settings.recording.showCountdown"))),
        row(t("settings.recording.audio"), note(t("desktop.silent")))),
      video: () => rows(
        row(t("settings.recording.maxResolution"), choose("maxVideoHeight", [[0, t("settings.option.original")], [2160, "4K"], [1440, "1440p"], [1080, "1080p"], [720, "720p"], [480, "480p"]]), note(t("settings.recording.maxResolutionNote"))),
        row(t("settings.recording.videoFps"), choose("videoFps", [60, 50, 40, 30, 24, 15].map((n) => [n, String(n)]))),
        row(t("settings.recording.afterRecording"), check("openVideoEditorAfterRecording", t("settings.recording.openVideoEditor")))),
      gif: () => rows(
        row(t("settings.recording.gifFpsLabel"), choose("gifFps", [50, 30, 25, 20, 15, 10, 5].map((n) => [n, String(n)]))),
        row(t("settings.recording.gifQualityLabel"), slide("gifQuality", { min: 0, max: 1, step: 0.05, label: t("settings.recording.gifQuality"), names: [t("common.low"), t("common.high")] }), note(t("settings.recording.gifQualityNote")), check("optimizeGifs", t("settings.recording.optimizeGifs")), note(t("settings.recording.optimizeGifsNote"))),
        row(t("settings.recording.gifSize"), choose("gifWidth", [320, 480, 640, 800, 1024, 1280, 1920].map((n) => [n, `${n} px`])), note(t("settings.recording.gifSizeNote")))),
    };
    const names = { general: t("settings.recording.general"), video: t("settings.recording.video"), gif: "GIF" };
    return [
      el("div.segments", { role: "tablist", "aria-label": t("settings.recording.picker") }, Object.keys(parts).map((part) => el(`button${part === recordingPart ? ".on" : ""}`, { role: "tab", onclick: () => ((recordingPart = part), show()) }, names[part]))),
      el("div.box", {}, parts[recordingPart]())];
  },

  screenshots() {
    const presets = [[null, t("common.none")], ...settings.backgroundPresets.map(({ id, name }) => [id, name])];
    return rows(
      row(t("settings.screenshots.fileFormat"), choose("fileFormat", [["png", "PNG"], ["jpg", "JPEG"], ["webp", "WebP"]])),
      row(t("settings.retina"), check("scaleRetinaTo1x", t("settings.screenshots.scaleRetina"))),
      row(t("settings.screenshots.frame"), check("addBorder", t("settings.screenshots.border"))),
      row(t("settings.screenshots.preset"), choose("screenshotBackgroundPreset", presets, { wide: true }), note(t("settings.screenshots.presetNote"))),
      rule(),
      row(t("settings.screenshots.selfTimer"), choose("selfTimerSeconds", [3, 5, 10, 15, 30].map((n) => [n, seconds(n)]))),
      row(t("settings.cursor"), check("showCursorInFullscreen", t("settings.screenshots.showCursor")), note(t("settings.screenshots.showCursorNote"))),
      rule(),
      row(t("settings.screenshots.crosshair"), choose("crosshairMode", [["disabled", t("settings.option.disabled")], ["always", t("settings.option.enabled")], ["command", t("settings.option.whenCommandHeld")]], { wide: true }), check("showMagnifier", t("settings.screenshots.magnifier"))));
  },

  annotate: () => rows(
    row(t("settings.annotate.arrowTool"), check("inverseArrowDirection", t("settings.annotate.inverseArrow")), note(t("settings.annotate.inverseArrowNote"))),
    row(t("settings.annotate.pencilTool"), check("smoothDrawing", t("settings.annotate.smoothDrawing"))),
    row(t("settings.annotate.backgroundTool"), check("backgroundRememberOpen", t("settings.annotate.rememberBackground"))),
    row(t("settings.shadowLabel"), check("shadowOnObjects", t("settings.annotate.objectShadow"))),
    row(t("settings.annotate.canvas"), check("canvasAutoExpand", t("settings.annotate.autoExpand")), note(t("settings.annotate.autoExpandNote"))),
    row(t("settings.annotate.accessibility"), check("showColorNames", t("settings.annotate.colorNames"))),
    row(t("settings.annotate.window"), check("editorAlwaysOnTop", t("settings.annotate.alwaysOnTop")))),

  cloud() {
    const isConnected = drive.phase === "connected", isConnecting = drive.phase === "connecting";
    const main = isConnected
      ? el("button.plate", { onclick: () => invoke("drive_disconnect") }, t("settings.cloud.disconnect"))
      : isConnecting
        ? el("button.plate", { onclick: () => invoke("drive_cancel") }, t("common.cancel"))
        : el("button.plate", { disabled: !drive.configured, onclick: () => invoke("drive_connect") }, t("settings.cloud.signInWithGoogle"));
    const state = isConnected ? (drive.account ? t("cloud.connectedAs", { account: drive.account }) : t("cloud.connected")) : isConnecting ? t("cloud.waitingForBrowser") : drive.error ?? (drive.configured ? "" : t("cloud.addClientIdFirst"));
    const id = el("input", { type: "text", value: settings.googleClientId, placeholder: t("settings.cloud.clientId"), "aria-label": t("settings.cloud.clientId") });
    const secret = el("input", { type: "password", placeholder: t("settings.cloud.clientSecret"), "aria-label": t("settings.cloud.clientSecret") });
    const own = el("details", { open: showsAdvancedDrive, ontoggle: (event) => (showsAdvancedDrive = event.target.open) }, el("summary", {}, t("settings.cloud.advanced")),
      el("form", { onsubmit: async (event) => {
        event.preventDefault();
        await invoke("drive_client", { id: id.value.trim(), secret: secret.value.trim() }).catch((error) => (drive.error = String(error)));
        settings = await invoke("settings");
        show();
      } }, t("settings.cloud.clientIdLabel"), id, t("settings.cloud.clientSecretLabel"), secret, el("span"), el("div.line", {}, el("button.plate", { type: "submit" }, t("common.saveShort")), el("button.link", { type: "button", onclick: () => invoke("open_page", { page: "drive" }) }, t("settings.cloud.howToGet")))));
    return [
      el("div.cloud", {}, icon("cloud", 42), el("p", {}, t("cloud.driveIntro")), main, state && el("small.note", { role: "status" }, state)),
      el("div", { style: { height: "20px" } }),
      rows(
        row(t("settings.uploadLink"), check("sharePublicly", t("settings.cloud.anyoneWithLink"))),
        row(t("settings.uploadMenuBar"), check("showRecentUploads", t("settings.uploadRecent")))),
      drive.builtIn || el("div.cloud", { style: { marginTop: "18px" } }, own)];
  },

  advanced: () => rows(
    row(t("settings.advanced.fileName"), el("button.plate", { "aria-label": t("settings.advanced.editFileName"), onclick: editName }, t("settings.advanced.edit")), check("retinaSuffix", t("settings.advanced.retinaSuffix")), note(t("settings.advanced.retinaSuffixNote"))),
    rule(),
    row(t("settings.advanced.copyToClipboard"), choose("clipboardMode", [["imageOnly", t("settings.option.usual", { name: t("settings.option.imageOnly") })], ["fileOnly", t("settings.option.fileOnly")]], { wide: true }), note(t("settings.advanced.copyToClipboardNote"))),
    rule(),
    row(t("settings.advanced.pinned"), el("div.line", {}, check("pinRoundedCorners", t("settings.advanced.roundedCorners")), check("pinShadow", t("common.shadow")), check("pinBorder", t("settings.advanced.border")))),
    rule(),
    row(t("settings.advanced.keepHistory"), slide("historyDays", { min: 0, max: 4, step: 1, values: [0, 1, 3, 7, 30], label: t("settings.advanced.keepHistory"), names: ["never", "oneDay", "threeDays", "oneWeek", "oneMonth"].map((name) => t(`settings.option.${name}`)) }), note(t("settings.advanced.keepHistoryNote"))),
    rule(),
    row(t("settings.advanced.allInOneLabel"), check("rememberAllInOneSelection", t("settings.rememberLastSelection"))),
    rule(),
    row(t("settings.advanced.textRecognition"), el("div.line", {}, check("ocrKeepLineBreaks", t("settings.advanced.keepLineBreaks")), check("ocrDetectLinks", t("settings.advanced.detectLinks")))),
    rule(),
    row(t("settings.advancedApiLabel"), check("urlApiEnabled", t("settings.advancedApi")), note(t("settings.advancedApiNote")))),

  about: () => [
    el("div.about", {}, el("img", { src: "icon.png", alt: "" }), el("div", {}, el("b", {}, "Not Boring Screenshot"), el("span.note", {}, t("settings.about.version", { version: here.version })))),
    rows(
      row(t("settings.about.licence"), el("span", {}, "MIT")),
      row(t("settings.about.sourceCode"), el("button.link", { onclick: () => invoke("open_page", { page: "source" }) }, "GitHub")),
      row(t("settings.about.feedback"), el("button.link", { onclick: () => invoke("open_page", { page: "issue" }) }, t("settings.about.reportIssue"))),
      row(t("settings.about.thirdParty"), el("button.plate", { onclick: () => invoke("open_page", { page: "notices" }) }, t("settings.about.acknowledgments"))),
      row(t("onboarding.windowTitle").split(" ")[0] + ":", el("button.plate", { onclick: () => invoke("run_action", { action: "welcome" }) }, t("menu.welcomeGuide"))))],
};

// --- the shortcuts

const GROUPS = [
  ["⚙️", "settings.tab.general", [["allInOne", "menu.allInOne"], here.icons && ["toggleDesktopIcons", "shortcutList.toggleDesktopIcons"], ["openCaptureHistory", "shortcutList.openHistory"], ["restoreLastCapture", "shortcutList.restoreLast"]]],
  ["📸", "settings.tab.screenshots", [["captureArea", "menu.captureArea"], ["capturePreviousArea", "menu.capturePreviousArea"], ["captureFullscreen", "menu.captureFullscreen"], ["captureWindow", "menu.captureWindow"], ["selfTimer", "menu.selfTimer"], ["captureAreaCopy", "shortcutList.areaCopy"], ["captureAreaSave", "shortcutList.areaSave"], ["captureAreaUpload", "shortcutList.areaUpload"], ["captureAreaAnnotate", "shortcutList.areaAnnotate"], ["captureAreaPin", "shortcutList.areaPin"]]],
  ["🎥", "shortcutList.screenRecording", [["recordScreen", "shortcutList.recordOrStop"], ["pauseResumeRecording", "shortcutList.pauseResume"], ["restartRecording", "shortcutList.restartRecording"]]],
  ["🖱️", "shortcutList.scrollingCapture", [["scrollingCapture", "shortcutList.scrollingCapture"]]],
  ["🔤", "OCR", [["captureText", "shortcutList.captureText"], ["captureTextWithLineBreaks", "shortcutList.captureTextWithBreaks"], ["captureTextWithoutLineBreaks", "shortcutList.captureTextWithoutBreaks"]]],
  ["🖼️", "shortcutList.quickAccess", [["toggleOverlays", "shortcutList.toggleOverlays"], ["saveAllOverlays", "shortcutList.saveAllOverlays"], ["closeAllOverlays", "shortcutList.closeAllOverlays"]]],
  ["📌", "common.pin", [["pinImageFromFile", "shortcutList.pinFile"], ["togglePins", "shortcutList.togglePins"], ["closeAllPins", "shortcutList.closeAllPins"], ["pinLastScreenshot", "shortcutList.pinLast"]]],
  ["📝", "settings.tab.annotate", [["annotateOpenFile", "shortcutList.openFile"], ["annotateFromClipboard", "shortcutList.openClipboard"], ["annotateLastScreenshot", "shortcutList.annotateLast"]]],
];
/** The editor's own keys: they are shown, and stay as they are. */
const EDITOR_KEYS = [["command.toolMove", "V"], ["command.toolCrop", "K"], ["command.backgroundTool", "B"], ["command.toolRectangle", "R"], ["command.toolFilledRectangle", "F"], ["command.toolEllipse", "E"], ["command.toolLine", "L"], ["command.toolArrow", "A"], ["command.toolText", "T"], ["command.toolRedaction", "P"], ["command.toolSpotlight", "H"], ["command.toolCounter", "C"], ["command.toolDraw", "D"], ["command.toolHighlighter", "M"], ["command.increaseToolSize", "="], ["command.decreaseToolSize", "-"], ["command.copyObject", "Ctrl+C"], ["command.copyScreenshot", "Ctrl+Shift+C"], ["command.duplicateObject", "Ctrl+D"], ["command.saveAs", "Ctrl+Shift+S"], ["command.addScreenshotFile", "Ctrl+I"]];

let stopHearing = null;

/** What a key press is called, or null while only modifiers are held. */
function pressed(event) {
  const key = event.code.replace(/^(Key|Digit)/, "");
  if (/^(Control|Shift|Alt|Meta|OS)/.test(event.code)) return null;
  const modifiers = [event.ctrlKey && "Ctrl", event.metaKey && "Super", event.altKey && "Alt", event.shiftKey && "Shift"].filter(Boolean);
  if (!modifiers.length && !/^(F\d+|PrintScreen|Pause)$/.test(key)) return undefined;
  return [...modifiers, key].join("+");
}

function shortcuts() {
  const keys = (action) => {
    const now = settings.shortcuts[action];
    const button = el(`button${now ? ".set" : ""}`, { title: t("shortcutRecorder.hint") }, now ?? t("desktop.recordShortcut"));
    button.addEventListener("click", async () => {
      if (stopHearing) return;
      button.className = "hears";
      button.textContent = t("desktop.pressKeys");
      await invoke("listen_for_shortcuts", { on: false });
      const set = async (value) => {
        stopHearing();
        const failed = value === null ? null : await invoke("change_shortcut", { action, keys: value }).then(() => null, String);
        await invoke("listen_for_shortcuts", { on: true });
        settings = await invoke("settings");
        show();
        if (failed) main.prepend(el("p.warn", { role: "alert" }, failed));
      };
      const hear = (event) => {
        event.preventDefault();
        event.stopPropagation();
        if (event.type === "blur" || event.type === "pointerdown" || event.key === "Escape") return set(null);
        if ((event.key === "Delete" || event.key === "Backspace") && !event.ctrlKey && !event.altKey) return set("");
        const value = pressed(event);
        if (value) set(value);
      };
      // Print Screen gives only its release to a page on Windows.
      const release = (event) => event.code === "PrintScreen" && hear(event);
      stopHearing = () => {
        removeEventListener("keydown", hear, true);
        removeEventListener("keyup", release, true);
        removeEventListener("blur", hear);
        removeEventListener("pointerdown", hear, true);
        stopHearing = null;
      };
      addEventListener("keydown", hear, true);
      addEventListener("keyup", release, true);
      addEventListener("blur", hear);
      addEventListener("pointerdown", hear, true);
    });
    return button;
  };
  const line = (name, value) => el("div.key", {}, t("settings.shortcuts.rowLabel", { name: t(name) }), value);
  const list = el("div.keys", {}, GROUPS.map(([sign, title, lines]) => [el("h2", {}, sign, " ", t(title)), lines.filter(Boolean).map(([action, name]) => line(name, keys(action)))]),
    el("h2", {}, "✏️ ", t("shortcutList.annotateTools")), EDITOR_KEYS.map(([name, value]) => line(name, el("span.fixed", {}, value))));
  let asked = false;
  const restore = el("button.plate", { title: t("settings.shortcuts.restoreDetail"), onclick: async () => {
    if (!asked) return (asked = true), (restore.textContent = t("settings.shortcuts.restoreQuestion"));
    await invoke("restore_shortcuts");
    settings = await invoke("settings");
    show();
  } }, t("settings.shortcuts.restore"));
  return [here.wayland && el("p.warn", {}, t("desktop.wayland")), list, el("div.under", {}, check("ignoreAfterCaptureInActionShortcuts", t("settings.shortcuts.ignoreAfterCapture")), restore)].filter(Boolean);
}

// --- the file name

const TOKENS = [["year", "Year"], ["month", "Month"], ["monthName", "MonthName"], ["day", "Day"], ["weekday", "Weekday"], ["hour", "Hour"], ["minute", "Minute"], ["second", "Second"], ["ampm", "AmPm"], ["window", "Window"], ["app", "App"], ["kind", "Kind"], ["counter", "Counter"], ["random", "Random"]];

function editName() {
  const input = el("input", { type: "text", value: settings.nameTemplate, "aria-label": t("settings.name.pattern"), spellcheck: false });
  const example = el("p.note");
  const preview = async () => (example.textContent = `${t("settings.name.example")} ${await invoke("name_example", { pattern: input.value })}.png`);
  input.addEventListener("input", preview);
  const add = (token) => {
    input.setRangeText(`{${token}}`, input.selectionStart, input.selectionEnd, "end");
    input.focus();
    preview();
  };
  const close = () => (box.close(), box.remove());
  const box = el("dialog", { oncancel: close }, el("b", {}, t("settings.name.title")), el("p", {}, t("settings.name.prompt")), input,
    el("div.tokens", {}, TOKENS.map(([token, name]) => el("button", { onclick: () => add(token) }, t(`namePrompt.token${name}`)))),
    example,
    el("div.line", {}, check("usesUtcInNames", t("settings.name.useUtc")), check("removesIllegalCharacters", t("settings.name.removeIllegal"))),
    el("div.end", {}, el("button.pill", { onclick: close }, t("common.cancel")), el("button.pill.main", { onclick: async () => (await change({ nameTemplate: input.value }), close()) }, t("common.done"))));
  document.body.append(box);
  box.showModal();
  preview();
}

// --- the window

const nav = el("nav", { role: "tablist" });
const main = el("main");
document.body.append(nav, main);

function show() {
  const names = ["general", "wallpaper", "shortcuts", "quickAccess", "recording", "screenshots", "annotate", "cloud", "advanced", "about"];
  const picture = (name) => (name === "annotate" ? "pencil" : name);
  nav.replaceChildren(...names.map((name) => el(`button${name === tab ? ".on" : ""}`, { role: "tab", "aria-selected": String(name === tab), onclick: () => ((tab = name), show(), main.scrollTo(0, 0)) }, icon(picture(name), 20), t(`settings.tab.${name}`))));
  const pane = PANES[tab]();
  main.replaceChildren(...[pane].flat().filter((part) => part instanceof Node));
}
show();
await listen("settings", ({ payload }) => {
  const presets = JSON.stringify(settings.backgroundPresets);
  settings = payload;
  if (tab === "screenshots" && presets !== JSON.stringify(settings.backgroundPresets)) show();
});
await listen("drive", async () => {
  drive = await invoke("drive_state");
  if (tab === "cloud") show();
});
await listen("tab", ({ payload }) => {
  tab = payload;
  show();
});
addEventListener("keydown", (event) => (event.key === "w" && event.ctrlKey ? invoke("close_me") : event.key === "Escape" && !document.querySelector("dialog") && !stopHearing && invoke("close_me")));
ready(true);
