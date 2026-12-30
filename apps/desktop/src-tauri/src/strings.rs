//! The app's text for the places Rust draws itself: the tray menu, dialogs
//! and error notices. The web views read the same file.

use serde_json::Value;
use std::sync::LazyLock;

static TEXTS: LazyLock<Value> = LazyLock::new(|| {
    serde_json::from_str(include_str!("../../ui/strings.json")).expect("ui/strings.json is JSON")
});

/// The text under `key`, or the key itself when there is none.
pub fn text(key: &str) -> String {
    match &TEXTS[key] {
        Value::String(text) => text.clone(),
        Value::Object(cases) => cases.get("other").and_then(Value::as_str).unwrap_or(key).to_string(),
        _ => key.to_string(),
    }
}

/// `text(key)` with each `{name}` filled in.
pub fn filled(key: &str, values: &[(&str, &str)]) -> String {
    values.iter().fold(text(key), |text, (name, value)| text.replace(&format!("{{{name}}}"), value))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn texts_are_found_and_filled() {
        assert_eq!(text("menu.captureArea"), "Capture Area");
        assert_eq!(text("no.such.key"), "no.such.key");
        assert_eq!(filled("cloud.connectedAs", &[("account", "a@b.c")]), "Connected as a@b.c");
    }
}
