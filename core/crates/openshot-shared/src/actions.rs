//! Every command by name, however it is given: the tray menu, a shortcut, a
//! link or the command line.

use crate::app::{lock, run, state};
use crate::flow::{self, Purpose};
use crate::names::{Kind, Source};
use crate::notice::Notice;
use crate::shot::Shot;
use crate::strings::text;
use crate::{card, pin};
use crate::shell::AppHandle;

/// The global shortcuts, in the Shortcuts tab's order.
pub const SHORTCUTS: [&str; 31] = [
    "allInOne",
    "toggleDesktopIcons",
    "openCaptureHistory",
    "restoreLastCapture",
    "captureArea",
    "capturePreviousArea",
    "captureFullscreen",
    "captureWindow",
    "selfTimer",
    "captureAreaCopy",
    "captureAreaSave",
    "captureAreaUpload",
    "captureAreaAnnotate",
    "captureAreaPin",
    "recordScreen",
    "pauseResumeRecording",
    "restartRecording",
    "scrollingCapture",
    "captureText",
    "captureTextWithLineBreaks",
    "captureTextWithoutLineBreaks",
    "toggleOverlays",
    "saveAllOverlays",
    "closeAllOverlays",
    "pinImageFromFile",
    "togglePins",
    "closeAllPins",
    "pinLastScreenshot",
    "annotateOpenFile",
    "annotateFromClipboard",
    "annotateLastScreenshot",
];

fn last(app: &AppHandle) -> Option<String> {
    state(app).store.items().into_iter().find(|item| !item.kind.is_recording()).map(|item| item.id)
}

/// False when there is no command of this name.
pub fn act(app: &AppHandle, name: &str) -> bool {
    let purpose = match name {
        "allInOne" => Some(Purpose::AllInOne),
        "captureArea" => Some(Purpose::Area),
        "capturePreviousArea" => Some(Purpose::PreviousArea),
        "captureFullscreen" => Some(Purpose::Fullscreen),
        "captureWindow" => Some(Purpose::Window),
        "selfTimer" => Some(Purpose::SelfTimer),
        "captureText" => Some(Purpose::Text),
        "captureTextWithLineBreaks" => Some(Purpose::TextWithLineBreaks),
        "captureTextWithoutLineBreaks" => Some(Purpose::TextWithoutLineBreaks),
        "captureAreaCopy" => Some(Purpose::AreaCopy),
        "captureAreaSave" => Some(Purpose::AreaSave),
        "captureAreaUpload" => Some(Purpose::AreaUpload),
        "captureAreaAnnotate" => Some(Purpose::AreaAnnotate),
        "captureAreaPin" => Some(Purpose::AreaPin),
        "recordScreen" if !crate::recording::is_running(app) => Some(Purpose::Record),
        _ => None,
    };
    if let Some(purpose) = purpose {
        flow::begin(app, purpose);
        return true;
    }
    match name {
        "recordScreen" => crate::recording::stop(app),
        "scrollingCapture" => crate::scrolling::toggle(app),
        "pauseResumeRecording" => crate::recording::pause_or_resume(app),
        "restartRecording" => crate::recording::restart(app),
        "toggleDesktopIcons" => {
            crate::desktop::show_icons(!crate::desktop::icons_shown());
            app.shell().refresh_tray();
        }
        "openCaptureHistory" => run(app, crate::history::open),
        "restoreLastCapture" => run(app, card::restore),
        "toggleOverlays" => card::toggle_all(app),
        "saveAllOverlays" => run(app, card::save_all),
        "closeAllOverlays" => card::close_all(app),
        "pinImageFromFile" => run(app, crate::editor::pin_file),
        "togglePins" => pin::toggle_all(app),
        "closeAllPins" => pin::close_all(app),
        "unlockPins" => pin::unlock_all(app),
        "pinLastScreenshot" => run(app, |app| last(app).map_or(Ok(()), |id| pin::open(app, &id))),
        "annotateLastScreenshot" => run(app, |app| last(app).map_or(Ok(()), |id| card::annotate(app, &id))),
        "annotateOpenFile" => run(app, crate::editor::open_file),
        "annotateFromClipboard" => run(app, |app| {
            let shot = crate::files::pasted(app).ok_or_else(|| text("error.notAnImage"))?;
            crate::editor::open_picture(app, &shot, None)
        }),
        "settings" => run(app, |app| crate::settings_window::open(app, "")),
        "about" => run(app, |app| crate::settings_window::open(app, "about")),
        "cloud" => run(app, |app| crate::settings_window::open(app, "cloud")),
        "welcome" => run(app, crate::settings_window::welcome),
        "quit" => app.shell().quit(),
        _ => return false,
    }
    true
}

/// A command from outside: its name here and its parameters.
#[derive(Debug, PartialEq)]
struct Link {
    action: &'static str,
    path: Option<String>,
    tab: String,
}

const LINKS: [(&str, &str); 18] = [
    ("all-in-one", "allInOne"),
    ("capture-area", "captureArea"),
    ("capture-previous-area", "capturePreviousArea"),
    ("capture-fullscreen", "captureFullscreen"),
    ("capture-window", "captureWindow"),
    ("self-timer", "selfTimer"),
    ("scrolling-capture", "scrollingCapture"),
    ("record-screen", "recordScreen"),
    ("capture-text", "captureText"),
    ("pin", "pinImageFromFile"),
    ("open-annotate", "annotateOpenFile"),
    ("open-from-clipboard", "annotateFromClipboard"),
    ("add-quick-access-overlay", "addOverlay"),
    ("toggle-desktop-icons", "toggleDesktopIcons"),
    ("open-history", "openCaptureHistory"),
    ("restore-recently-closed", "restoreLastCapture"),
    ("open-settings", "settings"),
    ("stop-recording", "recordScreen"),
];

fn decoded(text: &str) -> Option<String> {
    let mut bytes = Vec::new();
    let mut rest = text.bytes();
    while let Some(byte) = rest.next() {
        bytes.push(match byte {
            b'%' => u8::from_str_radix(std::str::from_utf8(&[rest.next()?, rest.next()?]).ok()?, 16).ok()?,
            b'+' => b' ',
            other => other,
        });
    }
    String::from_utf8(bytes).ok()
}

/// None for what is not understood in full: half a command is not run.
fn parsed(link: &str) -> Option<Link> {
    let (scheme, rest) = link.split_once("://")?;
    if !scheme.eq_ignore_ascii_case("openshot") {
        return None;
    }
    let (name, query) = rest.split_once('?').unwrap_or((rest, ""));
    let name = name.trim_end_matches('/').to_lowercase();
    let mut action = LINKS.iter().find(|(link, _)| *link == name)?.1;
    let (mut path, mut tab) = (None, String::new());
    for (key, value) in query.split('&').filter(|part| !part.is_empty()).map(|part| part.split_once('=').unwrap_or((part, ""))) {
        let value = decoded(value)?;
        match (key.to_lowercase().as_str(), value.to_lowercase().as_str()) {
            ("filepath", _) if std::path::Path::new(&value).is_absolute() => path = Some(value),
            ("tab", _) if action == "settings" => tab = value,
            ("linebreaks", "true") if action == "captureText" => action = "captureTextWithLineBreaks",
            ("linebreaks", "false") if action == "captureText" => action = "captureTextWithoutLineBreaks",
            ("action", "copy") if action == "captureArea" => action = "captureAreaCopy",
            ("action", "save") if action == "captureArea" => action = "captureAreaSave",
            ("action", "upload") if action == "captureArea" => action = "captureAreaUpload",
            ("action", "annotate") if action == "captureArea" => action = "captureAreaAnnotate",
            ("action", "pin") if action == "captureArea" => action = "captureAreaPin",
            _ => return None,
        }
    }
    if action == "addOverlay" && path.is_none() {
        return None;
    }
    Some(Link { action, path, tab })
}

fn bring_in(app: &AppHandle, path: &str) -> Result<String, String> {
    let name = std::path::Path::new(path).file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
    let unreadable = |_| crate::strings::filled("error.imageUnreadable", &[("name", &name)]);
    let shot = std::fs::read(path).map_err(|e| e.to_string()).and_then(|bytes| Shot::decode(&bytes)).map_err(unreadable)?;
    let name = crate::names::file_name(&name).unwrap_or_default();
    Ok(state(app).store.add_picture(&shot, Kind::Imported, name, Source::default())?.id)
}

/// A `openshot://` link. Off until the user allows it.
pub fn open_link(app: &AppHandle, link: &str) {
    let refuse = |title: &str, detail: &str| crate::notice::show(app, Notice { icon: "failure", title: text(title), detail: text(detail), ..Notice::default() });
    if !state(app).settings().url_api_enabled {
        return refuse("url.offTitle", "url.offDetail");
    }
    let Some(link) = parsed(link) else { return refuse("url.unknownTitle", "url.unknownDetail") };
    match (link.action, link.path) {
        ("settings", _) => run(app, move |app| crate::settings_window::open(app, &link.tab)),
        (action, Some(path)) => run(app, move |app| {
            let id = bring_in(app, &path)?;
            match action {
                "pinImageFromFile" => pin::open(app, &id),
                "annotateOpenFile" => card::annotate(app, &id),
                "addOverlay" => card::open(app, &id),
                _ => {
                    let item = state(app).store.item(&id).ok_or_else(|| text("error.historyGone"))?;
                    crate::text::read(app, &state(app).store.picture(&item)?, Purpose::Text)
                }
            }
        }),
        (action, None) => {
            act(app, action);
        }
    }
}

/// `openshot capture-area`: what a system shortcut can run. The
/// user's own command line needs no permission.
pub fn command_line(app: &AppHandle, arguments: &[String]) {
    for argument in arguments.iter().skip(1) {
        if argument.contains("://") {
            open_link(app, argument);
        } else if let Some((_, action)) = LINKS.iter().find(|(name, _)| name == argument) {
            act(app, action);
        }
    }
}

/// What to tell a user who typed a command that there is not.
pub fn misspelt(arguments: &[String]) -> Option<String> {
    let is_known = |word: &String| word.contains("://") || word.starts_with('-') || LINKS.iter().any(|(name, _)| name == word);
    let word = arguments.iter().skip(1).find(|word| !is_known(word))?;
    Some(format!("Unknown command {word}. Known: {}", LINKS.map(|(name, _)| name).join(", ")))
}

/// What has to end with the app.
pub fn stop_all(app: &AppHandle) {
    for token in lock(&state(app).uploads).values() {
        token.cancel();
    }
    crate::desktop::give_icons_back();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_misspelt_command_is_told() {
        let said = |words: &[&str]| misspelt(&words.iter().map(|word| word.to_string()).collect::<Vec<_>>());
        assert_eq!(said(&["openshot"]), None);
        assert_eq!(said(&["openshot", "capture-area", "openshot://pin"]), None);
        assert!(said(&["openshot", "capture-aera"]).is_some_and(|words| words.contains("capture-aera") && words.contains("capture-area")));
    }

    #[test]
    fn links_are_understood_whole_or_not_at_all() {
        let action = |link: &str| parsed(link).map(|link| link.action);
        assert_eq!(action("openshot://capture-area"), Some("captureArea"));
        assert_eq!(action("Openshot://capture-area/?action=pin"), Some("captureAreaPin"));
        assert_eq!(action("openshot://capture-area?action=burn"), None);
        assert_eq!(action("openshot://burn"), None);
        assert_eq!(action("https://capture-area"), None);
        assert_eq!(action("openshot://add-quick-access-overlay"), None);
        // Windows wants the drive in front, or the path is not whole.
        let whole = if cfg!(windows) { "C:/a b.png" } else { "/a b.png" };
        assert_eq!(parsed(&format!("openshot://pin?filepath={}", whole.replace(' ', "%20"))).unwrap().path.as_deref(), Some(whole));
        assert_eq!(action("openshot://pin?filepath=b.png"), None);
        assert_eq!(parsed("openshot://open-settings?tab=cloud").unwrap().tab, "cloud");
    }
}
