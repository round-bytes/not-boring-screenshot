//! What stands on each tab of the Settings window, and the welcome guide.

use crate::app::state;
use crate::settings::Settings;
use crate::shell::AppHandle;
use crate::strings::{filled, text};
use serde_json::{Map, Value, json};

pub const TABS: [&str; 10] = ["general", "wallpaper", "shortcuts", "quickAccess", "recording", "screenshots", "annotate", "cloud", "advanced", "about"];

pub fn tab_name(tab: &str) -> String {
    text(&format!("settings.tab.{tab}"))
}

/// The icon of a tab.
pub fn tab_icon(tab: &'static str) -> &'static str {
    if tab == "annotate" { "pencil" } else { tab }
}

/// What a control changes.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Sets {
    Setting(&'static str),
    Login,
    DriveFolder,
}

/// What a button does.
#[derive(Clone, Debug, PartialEq)]
pub enum Press {
    ExportFolder,
    EditName,
    Page(&'static str),
    Action(&'static str),
}

#[derive(Clone, Debug, PartialEq)]
pub enum Field {
    Check { label: String, is_on: bool, sets: Sets },
    /// `chosen` is an index; None in an option is New Folder….
    List { options: Vec<(Value, String)>, chosen: usize, is_wide: bool, is_enabled: bool, sets: Sets },
    /// Its steps are named, or it runs from `min` to `max`.
    Slide { min: f64, max: f64, step: f64, value: f64, names: Vec<String>, values: Vec<Value>, label: String, sets: Sets },
    Note(String),
    Words(String),
    /// Small words before a list.
    Under(String),
    Button { text: String, press: Press, is_link: bool },
    Together(Vec<Field>),
    /// The two looks of a window's background: its value, text, and whether it is chosen.
    Looks(Vec<(&'static str, String, bool)>),
}

#[derive(Clone, Debug, PartialEq)]
pub enum Part {
    Row(String, Vec<Field>),
    Rule,
    /// What happens after a capture: for screenshots, for recordings.
    After(Vec<(Option<&'static str>, Option<&'static str>, String)>),
}

struct Maker {
    settings: Map<String, Value>,
}

impl Maker {
    fn check(&self, name: &'static str, key: &str) -> Field {
        Field::Check { label: text(key), is_on: self.settings[name] == true, sets: Sets::Setting(name) }
    }

    fn list(&self, name: &'static str, options: Vec<(Value, String)>) -> Field {
        let chosen = options.iter().position(|(value, _)| same(value, &self.settings[name])).unwrap_or(0);
        Field::List { options, chosen, is_wide: false, is_enabled: true, sets: Sets::Setting(name) }
    }

    fn slide(&self, name: &'static str, (min, max, step): (f64, f64, f64), label: &str, names: &[&str]) -> Field {
        let names = names.iter().map(|key| text(key)).collect();
        Field::Slide { min, max, step, value: self.settings[name].as_f64().unwrap_or(min), names, values: vec![], label: text(label), sets: Sets::Setting(name) }
    }
}

fn same(a: &Value, b: &Value) -> bool {
    a == b || a.as_f64().is_some_and(|a| b.as_f64() == Some(a))
}

fn wide(field: Field) -> Field {
    match field {
        Field::List { options, chosen, is_enabled, sets, .. } => Field::List { options, chosen, is_wide: true, is_enabled, sets },
        other => other,
    }
}

fn enabled(field: Field, on: bool) -> Field {
    match field {
        Field::List { options, chosen, is_wide, sets, .. } => Field::List { options, chosen, is_wide, is_enabled: on, sets },
        other => other,
    }
}

fn note(key: &str) -> Field {
    Field::Note(text(key))
}

fn words(options: &[(&str, &str)]) -> Vec<(Value, String)> {
    options.iter().map(|(value, key)| (json!(value), text(key))).collect()
}

fn numbers(options: &[u32], name: impl Fn(u32) -> String) -> Vec<(Value, String)> {
    options.iter().map(|n| (json!(n), name(*n))).collect()
}

fn row(key: &str, fields: Vec<Field>) -> Part {
    Part::Row(text(key), fields)
}

const AFTER: [(Option<&str>, Option<&str>, &str); 7] = [
    (Some("showOverlayAfterCapture"), Some("showOverlayAfterRecording"), "afterCapture.showOverlay"),
    (Some("copyAfterCapture"), Some("copyAfterRecording"), "afterCapture.copy"),
    (Some("saveAfterCapture"), Some("saveAfterRecording"), "common.saveShort"),
    (Some("uploadAfterCapture"), Some("uploadAfterRecording"), "afterCapture.upload"),
    (Some("annotateAfterCapture"), None, "afterCapture.annotate"),
    (Some("pinAfterCapture"), None, "common.pinToScreenSentence"),
    (None, Some("openVideoEditorAfterRecording"), "afterCapture.openVideoEditor"),
];

/// The parts of the Recording tab.
pub const RECORDING: [&str; 3] = ["general", "video", "gif"];

pub fn recording_name(part: &str) -> String {
    if part == "gif" { "GIF".into() } else { text(&format!("settings.recording.{part}")) }
}

/// The rows of `tab`; of "recording" those of one part, as "recording/gif".
/// The shortcuts, the head of the cloud tab and the app's name on About are
/// made by the window itself.
pub fn pane(app: &AppHandle, tab: &str) -> Vec<Part> {
    let settings = state(app).settings();
    let folder = settings.export_folder(&state(app).pictures);
    let folder = folder.file_name().map_or_else(|| folder.display().to_string(), |name| name.to_string_lossy().into_owned());
    rows(&settings, tab, &folder, || app.shell().starts_at_login())
}

fn rows(settings: &Settings, tab: &str, folder: &str, login: impl Fn() -> bool) -> Vec<Part> {
    let m = Maker { settings: serde_json::to_value(settings).ok().and_then(|v| v.as_object().cloned()).unwrap_or_default() };
    let button = |text: String, press| Field::Button { text, press, is_link: false };
    let link = |text: String, page| Field::Button { text, press: Press::Page(page), is_link: true };
    match tab {
        "general" => {
            let mut parts = vec![
                row("settings.general.startup", vec![Field::Check { label: text("settings.general.startAtLogin"), is_on: login(), sets: Sets::Login }]),
                row("settings.general.sounds", vec![m.check("playSounds", "settings.general.playSounds")]),
                Part::Rule,
                row("settings.general.exportLocation", vec![button(format!("{folder}…"), Press::ExportFolder)]),
            ];
            if crate::desktop::HAS_ICONS {
                parts.push(row("settings.general.desktopIcons", vec![m.check("hideDesktopIconsWhileCapturing", "settings.general.hideWhileCapturing")]));
            }
            parts.extend([
                Part::Rule,
                row("settings.general.afterCapture", vec![note("settings.general.afterCaptureNote")]),
                Part::After(AFTER.iter().map(|(shot, movie, key)| (*shot, *movie, text(key))).collect()),
            ]);
            parts
        }
        "wallpaper" => {
            let look = |name: &'static str, key: &str| (name, text(key), settings.window_background == name);
            vec![
                row("settings.wallpaper.windowScreenshots", vec![Field::Looks(vec![look("wallpaper", "settings.option.withWallpaper"), look("transparent", "settings.option.transparent")]), note("settings.wallpaper.windowNoteDesktop")]),
                row("settings.wallpaper.paddingLabel", vec![m.slide("windowPadding", (0.0, 1.0, 0.05), "settings.wallpaper.padding", &["common.min", "common.defaultValue", "common.max"])]),
                row("settings.shadowLabel", vec![m.check("windowShadow", "settings.wallpaper.captureShadow")]),
            ]
        }
        "quickAccess" => {
            let on = settings.auto_close_enabled;
            let actions = words(&[("close", "common.close"), ("saveAndClose", "settings.option.saveAndClose")]);
            let times = [(10, "tenSeconds"), (30, "thirtySeconds"), (60, "oneMinute"), (300, "fiveMinutes"), (600, "tenMinutes")].map(|(n, key)| (json!(n), text(&format!("settings.option.{key}"))));
            vec![
                row("settings.quickAccess.position", vec![wide(m.list("overlaySide", words(&[("left", "settings.option.left"), ("right", "settings.option.right")])))]),
                row("settings.quickAccess.multiDisplay", vec![m.check("moveOverlayToActiveScreen", "settings.quickAccess.moveToActive"), note("settings.quickAccess.moveToActiveNote")]),
                row("settings.quickAccess.overlaySizeLabel", vec![m.slide("overlaySize", (0.0, 4.0, 1.0), "settings.quickAccess.overlaySize", &[])]),
                Part::Rule,
                row("settings.quickAccess.autoClose", vec![
                    m.check("autoCloseEnabled", "settings.quickAccess.enable"),
                    Field::Together(vec![Field::Under(text("settings.quickAccess.action")), enabled(m.list("autoCloseAction", actions), on)]),
                    Field::Together(vec![Field::Under(text("settings.quickAccess.interval")), enabled(m.list("autoCloseSeconds", times.to_vec()), on)]),
                ]),
                row("settings.quickAccess.dragAndDrop", vec![m.check("closeAfterDragging", "settings.quickAccess.closeAfterDragging"), note("settings.quickAccess.closeAfterDraggingNote")]),
                row("settings.quickAccess.cloudUpload", vec![m.check("closeAfterUploading", "settings.quickAccess.closeAfterUploading")]),
                row("settings.quickAccess.saveButton", vec![wide(m.list("saveButtonBehavior", words(&[("exportLocation", "settings.option.saveToExport"), ("askEveryTime", "settings.option.askEveryTime")]))), note("settings.quickAccess.saveButtonNote")]),
            ]
        }
        "recording" | "recording/general" => vec![
            row("settings.recording.controls", vec![m.check("showRecordingControls", "settings.recording.showControls")]),
            row("settings.cursor", vec![m.check("showCursorInRecordings", "settings.recording.showCursor"), m.check("highlightClicks", "settings.recording.highlightClicks")]),
            row("settings.recording.area", vec![m.check("dimScreenWhileRecording", "settings.recording.dimScreen"), m.check("showRecordingCountdown", "settings.recording.showCountdown")]),
            row("settings.recording.audio", vec![note("desktop.silent")]),
        ],
        "recording/video" => {
            let heights = numbers(&[0, 2160, 1440, 1080, 720, 480], |n| match n {
                0 => text("settings.option.original"),
                2160 => "4K".into(),
                n => format!("{n}p"),
            });
            vec![
                row("settings.recording.maxResolution", vec![m.list("maxVideoHeight", heights), note("settings.recording.maxResolutionNote")]),
                row("settings.recording.videoFps", vec![m.list("videoFps", numbers(&[60, 50, 40, 30, 24, 15], |n| n.to_string()))]),
                row("settings.recording.afterRecording", vec![m.check("openVideoEditorAfterRecording", "settings.recording.openVideoEditor")]),
            ]
        }
        "recording/gif" => vec![
            row("settings.recording.gifFpsLabel", vec![m.list("gifFps", numbers(&[50, 30, 25, 20, 15, 10, 5], |n| n.to_string()))]),
            row("settings.recording.gifQualityLabel", vec![
                m.slide("gifQuality", (0.0, 1.0, 0.05), "settings.recording.gifQuality", &["common.low", "common.high"]),
                note("settings.recording.gifQualityNote"),
                m.check("optimizeGifs", "settings.recording.optimizeGifs"),
                note("settings.recording.optimizeGifsNote"),
            ]),
            row("settings.recording.gifSize", vec![m.list("gifWidth", numbers(&[320, 480, 640, 800, 1024, 1280, 1920], |n| format!("{n} px"))), note("settings.recording.gifSizeNote")]),
        ],
        "screenshots" => {
            let presets = std::iter::once((Value::Null, text("common.none"))).chain(settings.background_presets.iter().map(|p| (json!(p.id), p.name.clone()))).collect();
            vec![
                row("settings.screenshots.fileFormat", vec![m.list("fileFormat", vec![(json!("png"), "PNG".into()), (json!("jpg"), "JPEG".into()), (json!("webp"), "WebP".into())])]),
                row("settings.retina", vec![m.check("scaleRetinaTo1x", "settings.screenshots.scaleRetina")]),
                row("settings.screenshots.frame", vec![m.check("addBorder", "settings.screenshots.border")]),
                row("settings.screenshots.preset", vec![wide(m.list("screenshotBackgroundPreset", presets)), note("settings.screenshots.presetNote")]),
                Part::Rule,
                row("settings.screenshots.selfTimer", vec![m.list("selfTimerSeconds", numbers(&[3, 5, 10, 15, 30], |n| filled("settings.option.seconds", &[("count", &n.to_string())])))]),
                row("settings.cursor", vec![m.check("showCursorInFullscreen", "settings.screenshots.showCursor"), note("settings.screenshots.showCursorNote")]),
                Part::Rule,
                row("settings.screenshots.crosshair", vec![
                    wide(m.list("crosshairMode", words(&[("disabled", "settings.option.disabled"), ("always", "settings.option.enabled"), ("command", "settings.option.whenCommandHeld")]))),
                    m.check("showMagnifier", "settings.screenshots.magnifier"),
                ]),
            ]
        }
        "annotate" => vec![
            row("settings.annotate.arrowTool", vec![m.check("inverseArrowDirection", "settings.annotate.inverseArrow"), note("settings.annotate.inverseArrowNote")]),
            row("settings.annotate.pencilTool", vec![m.check("smoothDrawing", "settings.annotate.smoothDrawing")]),
            row("settings.annotate.backgroundTool", vec![m.check("backgroundRememberOpen", "settings.annotate.rememberBackground")]),
            row("settings.shadowLabel", vec![m.check("shadowOnObjects", "settings.annotate.objectShadow")]),
            row("settings.annotate.canvas", vec![m.check("canvasAutoExpand", "settings.annotate.autoExpand"), note("settings.annotate.autoExpandNote")]),
            row("settings.annotate.accessibility", vec![m.check("showColorNames", "settings.annotate.colorNames")]),
            row("settings.annotate.window", vec![m.check("editorAlwaysOnTop", "settings.annotate.alwaysOnTop")]),
        ],
        "cloud" => {
            let names = std::iter::once("Openshot").chain(settings.own_drive_folders.iter().map(String::as_str));
            let mut options: Vec<(Value, String)> = names.map(|name| (json!(name), name.to_string())).collect();
            let chosen = options.iter().position(|(_, name)| *name == settings.drive_folder).unwrap_or(0);
            options.push((Value::Null, text("settings.uploadFolderNew")));
            vec![
                row("settings.uploadFolder", vec![Field::List { options, chosen, is_wide: true, is_enabled: true, sets: Sets::DriveFolder }, note("settings.uploadFolderNote")]),
                row("settings.uploadLink", vec![m.check("sharePublicly", "settings.cloud.anyoneWithLink")]),
                row("settings.uploadMenuBar", vec![m.check("showRecentUploads", "settings.uploadRecent")]),
            ]
        }
        "advanced" => {
            let clipboard = vec![(json!("imageOnly"), filled("settings.option.usual", &[("name", &text("settings.option.imageOnly"))])), (json!("fileOnly"), text("settings.option.fileOnly"))];
            const DAYS: [i64; 5] = [0, 1, 3, 7, 30];
            let history = Field::Slide {
                min: 0.0, max: 4.0, step: 1.0,
                value: DAYS.iter().position(|days| *days == settings.history_days).unwrap_or(0) as f64,
                names: ["never", "oneDay", "threeDays", "oneWeek", "oneMonth"].map(|name| text(&format!("settings.option.{name}"))).to_vec(),
                values: DAYS.map(|days| json!(days)).to_vec(),
                label: text("settings.advanced.keepHistory"),
                sets: Sets::Setting("historyDays"),
            };
            vec![
                row("settings.advanced.fileName", vec![button(text("settings.advanced.edit"), Press::EditName), m.check("retinaSuffix", "settings.advanced.retinaSuffix"), note("settings.advanced.retinaSuffixNote")]),
                Part::Rule,
                row("settings.advanced.copyToClipboard", vec![wide(m.list("clipboardMode", clipboard)), note("settings.advanced.copyToClipboardNote")]),
                Part::Rule,
                row("settings.advanced.pinned", vec![Field::Together(vec![m.check("pinRoundedCorners", "settings.advanced.roundedCorners"), m.check("pinShadow", "common.shadow"), m.check("pinBorder", "settings.advanced.border")])]),
                Part::Rule,
                row("settings.advanced.keepHistory", vec![history, note("settings.advanced.keepHistoryNote")]),
                Part::Rule,
                row("settings.advanced.allInOneLabel", vec![m.check("rememberAllInOneSelection", "settings.rememberLastSelection")]),
                Part::Rule,
                row("settings.advanced.textRecognition", vec![Field::Together(vec![m.check("ocrKeepLineBreaks", "settings.advanced.keepLineBreaks"), m.check("ocrDetectLinks", "settings.advanced.detectLinks")])]),
                Part::Rule,
                row("settings.advancedApiLabel", vec![m.check("urlApiEnabled", "settings.advancedApi"), note("settings.advancedApiNote")]),
            ]
        }
        "about" => vec![
            row("settings.about.licence", vec![Field::Words("MIT".into())]),
            row("settings.about.sourceCode", vec![link("GitHub".into(), "source")]),
            row("settings.about.feedback", vec![link(text("settings.about.reportIssue"), "issue")]),
            row("settings.about.thirdParty", vec![button(text("settings.about.acknowledgments"), Press::Page("notices"))]),
            Part::Row(format!("{}:", text("onboarding.windowTitle").split(' ').next().unwrap_or("")), vec![button(text("menu.welcomeGuide"), Press::Action("welcome"))]),
        ],
        _ => vec![],
    }
}

/// Makes the change a control stands for.
pub fn set(app: &AppHandle, sets: Sets, value: Value) {
    match sets {
        Sets::Setting(name) => {
            crate::settings_window::change_settings(app, Map::from_iter([(name.to_string(), value)]));
        }
        Sets::Login => {
            if let Err(error) = app.shell().set_starts_at_login(value == true) {
                crate::notice::error(app, &error);
            }
        }
        Sets::DriveFolder => crate::drive::drive_folder(app, value.as_str().unwrap_or("Openshot")),
    }
}

// --- the shortcuts

pub struct Group {
    pub sign: &'static str,
    pub title: String,
    /// An action and its name.
    pub lines: Vec<(&'static str, String)>,
}

const GROUPS: [(&str, &str, &[(&str, &str)]); 8] = [
    ("⚙️", "settings.tab.general", &[("allInOne", "menu.allInOne"), ("toggleDesktopIcons", "shortcutList.toggleDesktopIcons"), ("openCaptureHistory", "shortcutList.openHistory"), ("restoreLastCapture", "shortcutList.restoreLast")]),
    ("📸", "settings.tab.screenshots", &[
        ("captureArea", "menu.captureArea"), ("capturePreviousArea", "menu.capturePreviousArea"), ("captureFullscreen", "menu.captureFullscreen"), ("captureWindow", "menu.captureWindow"), ("selfTimer", "menu.selfTimer"),
        ("captureAreaCopy", "shortcutList.areaCopy"), ("captureAreaSave", "shortcutList.areaSave"), ("captureAreaUpload", "shortcutList.areaUpload"), ("captureAreaAnnotate", "shortcutList.areaAnnotate"), ("captureAreaPin", "shortcutList.areaPin"),
    ]),
    ("🎥", "shortcutList.screenRecording", &[("recordScreen", "shortcutList.recordOrStop"), ("pauseResumeRecording", "shortcutList.pauseResume"), ("restartRecording", "shortcutList.restartRecording")]),
    ("🖱️", "shortcutList.scrollingCapture", &[("scrollingCapture", "shortcutList.scrollingCapture")]),
    ("🔤", "OCR", &[("captureText", "shortcutList.captureText"), ("captureTextWithLineBreaks", "shortcutList.captureTextWithBreaks"), ("captureTextWithoutLineBreaks", "shortcutList.captureTextWithoutBreaks")]),
    ("🖼️", "shortcutList.quickAccess", &[("toggleOverlays", "shortcutList.toggleOverlays"), ("saveAllOverlays", "shortcutList.saveAllOverlays"), ("closeAllOverlays", "shortcutList.closeAllOverlays")]),
    ("📌", "common.pin", &[("pinImageFromFile", "shortcutList.pinFile"), ("togglePins", "shortcutList.togglePins"), ("closeAllPins", "shortcutList.closeAllPins"), ("pinLastScreenshot", "shortcutList.pinLast")]),
    ("📝", "settings.tab.annotate", &[("annotateOpenFile", "shortcutList.openFile"), ("annotateFromClipboard", "shortcutList.openClipboard"), ("annotateLastScreenshot", "shortcutList.annotateLast")]),
];

/// The editor's own keys: they are shown, and stay as they are.
const EDITOR_KEYS: [(&str, &str); 21] = [
    ("command.toolMove", "V"), ("command.toolCrop", "K"), ("command.backgroundTool", "B"), ("command.toolRectangle", "R"), ("command.toolFilledRectangle", "F"), ("command.toolEllipse", "E"), ("command.toolLine", "L"),
    ("command.toolArrow", "A"), ("command.toolText", "T"), ("command.toolRedaction", "P"), ("command.toolSpotlight", "H"), ("command.toolCounter", "C"), ("command.toolDraw", "D"), ("command.toolHighlighter", "M"),
    ("command.increaseToolSize", "="), ("command.decreaseToolSize", "-"), ("command.copyObject", "Ctrl+C"), ("command.copyScreenshot", "Ctrl+Shift+C"), ("command.duplicateObject", "Ctrl+D"), ("command.saveAs", "Ctrl+Shift+S"),
    ("command.addScreenshotFile", "Ctrl+I"),
];

fn line(key: &str) -> String {
    filled("settings.shortcuts.rowLabel", &[("name", &text(key))])
}

pub fn shortcut_groups() -> Vec<Group> {
    let is_here = |action: &str| action != "toggleDesktopIcons" || crate::desktop::HAS_ICONS;
    GROUPS.iter().map(|(sign, title, lines)| Group { sign, title: text(title), lines: lines.iter().filter(|(action, _)| is_here(action)).map(|(action, key)| (*action, line(key))).collect() }).collect()
}

pub fn editor_keys() -> Vec<(String, &'static str)> {
    EDITOR_KEYS.iter().map(|(name, keys)| (line(name), *keys)).collect()
}

/// The parts of a file name: what is written, and its text on the button.
pub fn name_tokens() -> Vec<(&'static str, String)> {
    const TOKENS: [(&str, &str); 14] = [
        ("{year}", "Year"), ("{month}", "Month"), ("{monthName}", "MonthName"), ("{day}", "Day"), ("{weekday}", "Weekday"), ("{hour}", "Hour"), ("{minute}", "Minute"),
        ("{second}", "Second"), ("{ampm}", "AmPm"), ("{window}", "Window"), ("{app}", "App"), ("{kind}", "Kind"), ("{counter}", "Counter"), ("{random}", "Random"),
    ];
    TOKENS.iter().map(|(token, name)| (*token, text(&format!("namePrompt.token{name}")))).collect()
}

// --- Google Drive

/// The head of the cloud tab.
#[derive(Clone, Debug, PartialEq)]
pub struct Drive {
    pub is_connected: bool,
    pub is_connecting: bool,
    /// What the button says; it signs in, cancels or signs out.
    pub button: String,
    pub is_enabled: bool,
    /// Under the button; when connected, what a screen reader says of the logo.
    pub status: String,
    /// Whether this build brings its own Google client.
    pub is_built_in: bool,
}

pub fn drive(app: &AppHandle) -> Drive {
    let now = crate::drive::drive_state(app);
    let words = |name: &str| now[name].as_str().unwrap_or("").to_string();
    let (is_connected, is_connecting, configured) = (now["phase"] == "connected", now["phase"] == "connecting", now["configured"] == true);
    let status = match (is_connected, is_connecting) {
        (true, _) if words("account").is_empty() => text("cloud.connected"),
        (true, _) => filled("cloud.connectedAs", &[("account", &words("account"))]),
        (_, true) => text("cloud.waitingForBrowser"),
        _ if !words("error").is_empty() => words("error"),
        _ if configured => String::new(),
        _ => text("cloud.addClientIdFirst"),
    };
    let button = text(if is_connected { "settings.cloud.disconnect" } else if is_connecting { "common.cancel" } else { "settings.cloud.signInWithGoogle" });
    Drive { is_connected, is_connecting, button, is_enabled: is_connected || is_connecting || configured, status, is_built_in: now["builtIn"] == true }
}

pub fn drive_press(app: &AppHandle) {
    let now = drive(app);
    if now.is_connected {
        crate::drive::drive_disconnect(app);
    } else if now.is_connecting {
        crate::drive::drive_cancel(app);
    } else {
        crate::drive::drive_connect(app);
    }
}

// --- the welcome guide

/// What a button of the guide does before the next page comes.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Welcome {
    Next,
    TakeKeys,
    StartAtLogin,
    HideIcons(bool),
    ConnectDrive,
    Done,
}

pub struct Greeting {
    /// The icon, or None for the app's own.
    pub sign: Option<&'static str>,
    pub title: String,
    pub words: String,
    /// The last is the main one.
    pub buttons: Vec<(String, Welcome)>,
}

pub fn welcome() -> Vec<Greeting> {
    let page = |sign, title: &str, words: String, buttons: &[(&str, Welcome)]| Greeting { sign, title: text(title), words, buttons: buttons.iter().map(|(key, does)| (text(key), *does)).collect() };
    let mut pages = vec![page(None, "onboarding.windowTitle", text("onboarding.welcome.message"), &[("onboarding.welcome.start", Welcome::Next)])];
    pages.push(if crate::desktop::is_wayland() {
        let words = format!("{} {}", text("onboarding.login.message"), text("desktop.wayland"));
        page(Some("shortcuts"), "onboarding.login.title", words, &[("onboarding.default.no", Welcome::Next), ("common.yes", Welcome::StartAtLogin)])
    } else {
        page(Some("shortcuts"), "onboarding.default.title", text("onboarding.default.message"), &[("onboarding.default.no", Welcome::Next), ("common.yes", Welcome::TakeKeys)])
    });
    if crate::desktop::HAS_ICONS {
        pages.push(page(Some("fullscreen"), "onboarding.desktop.title", text("onboarding.desktop.message"), &[("common.no", Welcome::HideIcons(false)), ("common.yes", Welcome::HideIcons(true))]));
    }
    pages.extend([
        page(Some("cloud"), "onboarding.cloud.title", text("onboarding.cloud.message"), &[("common.later", Welcome::Next), ("onboarding.cloud.connectDrive", Welcome::ConnectDrive)]),
        page(Some("advanced"), "onboarding.tweak.title", text("onboarding.tweak.message"), &[("onboarding.tweak.gotIt", Welcome::Next)]),
        page(None, "onboarding.ready.title", text("desktop.ready.message"), &[("onboarding.ready.done", Welcome::Done)]),
    ]);
    pages
}

pub fn greet(app: &AppHandle, does: Welcome) {
    match does {
        Welcome::Next => {}
        Welcome::TakeKeys => {
            // Print Screen may belong to the system or another app: then it stays there.
            for (action, keys) in [("captureArea", "PrintScreen"), ("captureFullscreen", "Shift+PrintScreen"), ("captureWindow", "Alt+PrintScreen")] {
                crate::settings_window::change_shortcut(app, action, keys).ok();
            }
            app.shell().set_starts_at_login(true).ok();
        }
        Welcome::StartAtLogin => {
            app.shell().set_starts_at_login(true).ok();
        }
        Welcome::HideIcons(on) => set(app, Sets::Setting("hideDesktopIconsWhileCapturing"), json!(on)),
        Welcome::ConnectDrive => crate::settings_window::run_action(app, "cloud".into()),
        Welcome::Done => {
            set(app, Sets::Setting("hasCompletedOnboarding"), json!(true));
            crate::windows::close(app, "welcome");
        }
    }
}


#[cfg(test)]
mod tests {
    use super::*;

    fn all_fields(parts: Vec<Part>) -> Vec<Field> {
        let mut found = vec![];
        for part in parts {
            let Part::Row(label, fields) = part else { continue };
            assert!(!label.contains("settings."), "{label}");
            for field in fields {
                match field {
                    Field::Together(inner) => found.extend(inner),
                    other => found.push(other),
                }
            }
        }
        found
    }

    #[test]
    fn every_control_has_a_setting_and_a_text() {
        let settings = Settings::default();
        let known = serde_json::to_value(&settings).unwrap();
        for tab in TABS.iter().copied().chain(["recording/general", "recording/video", "recording/gif"]) {
            assert!(tab.contains('/') || tab_name(tab) != format!("settings.tab.{tab}"));
            for field in all_fields(rows(&settings, tab, "Pictures", || false)) {
                let (sets, words) = match field {
                    Field::Check { sets, label, .. } => (sets, vec![label]),
                    Field::List { sets, options, .. } => (sets, options.into_iter().map(|(_, text)| text).collect()),
                    Field::Slide { sets, names, .. } => (sets, names),
                    Field::Note(text) | Field::Words(text) | Field::Under(text) => (Sets::Login, vec![text]),
                    _ => continue,
                };
                if let Sets::Setting(name) = sets {
                    assert!(known.get(name).is_some(), "{name}");
                }
                for text in words {
                    assert!(!text.starts_with("settings.") && !text.starts_with("common.") && !text.starts_with("desktop."), "{text}");
                }
            }
        }
    }

    #[test]
    fn the_usual_choices_are_on_the_lists() {
        let settings = Settings { history_days: 30, gif_fps: 5, ..Settings::default() };
        let fields = all_fields(rows(&settings, "advanced", "", || false));
        assert!(fields.iter().any(|f| matches!(f, Field::Slide { value: 4.0, .. })));
        let fields = all_fields(rows(&settings, "recording/gif", "", || false));
        assert!(fields.iter().any(|f| matches!(f, Field::List { chosen: 6, .. })));
    }

    #[test]
    fn every_shortcut_can_be_set() {
        for group in shortcut_groups() {
            for (action, name) in group.lines {
                assert!(crate::actions::SHORTCUTS.contains(&action), "{action}");
                assert!(!name.contains("shortcutList."), "{name}");
            }
        }
        assert!(editor_keys().iter().all(|(name, _)| !name.contains("command.")));
        assert!(name_tokens().iter().all(|(_, name)| !name.contains("namePrompt.")));
        assert!(welcome().iter().all(|page| !page.title.contains("onboarding.")));
    }
}
