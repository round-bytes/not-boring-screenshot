//! What the windows show and how they answer, without drawing them: the
//! Linux and the Windows app draw the same thing with their own controls.

pub mod area;
pub mod drawing;
pub mod editor;
pub mod icons;
pub mod panes;
pub mod trimming;

/// A line of a drop-down list; None between two groups is a rule.
#[derive(Clone, Debug, PartialEq)]
pub struct Choice<T> {
    pub text: String,
    pub is_on: bool,
    /// Its shortcut, or "".
    pub keys: &'static str,
    pub does: T,
}

impl<T> Choice<T> {
    pub fn new(text: impl Into<String>, is_on: bool, does: T) -> Choice<T> {
        Choice { text: text.into(), is_on, keys: "", does }
    }
}

/// "1:05" for 65 seconds.
pub fn clock(seconds: f64) -> String {
    let seconds = seconds.max(0.0) as u64;
    format!("{}:{:02}", seconds / 60, seconds % 60)
}

/// How long ago `created` was, both in seconds since 1970.
pub fn ago(created: i64, now: i64) -> String {
    let seconds = (now - created).max(0);
    let (count, unit) = match seconds {
        86400.. => (seconds / 86400, "day"),
        3600.. => (seconds / 3600, "hour"),
        60.. => (seconds / 60, "minute"),
        _ => return "now".into(),
    };
    match (count, unit) {
        (1, "day") => "yesterday".into(),
        (1, _) => format!("1 {unit} ago"),
        _ => format!("{count} {unit}s ago"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn times_are_told_in_words() {
        assert_eq!(ago(0, 30), "now");
        assert_eq!(ago(0, 60), "1 minute ago");
        assert_eq!(ago(0, 7300), "2 hours ago");
        assert_eq!(ago(0, 90000), "yesterday");
        assert_eq!(clock(65.9), "1:05");
    }
}
