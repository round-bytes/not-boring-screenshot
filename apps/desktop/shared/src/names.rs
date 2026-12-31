//! File names from the user's template: "Screenshot {year}-{month}-{day}…".

use time::OffsetDateTime;

pub const STANDARD: &str = "Screenshot {year}-{month}-{day} at {hour}.{minute}.{second}";

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Kind {
    Screenshot,
    Recording,
    Gif,
    Imported,
}

impl Kind {
    pub fn is_recording(self) -> bool {
        matches!(self, Kind::Recording | Kind::Gif)
    }

    fn word(self) -> &'static str {
        match self {
            Kind::Screenshot => "Screenshot",
            Kind::Recording | Kind::Gif => "Recording",
            Kind::Imported => "Image",
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct Source {
    pub window: String,
    pub app: String,
}

pub struct Moment<'a> {
    pub date: OffsetDateTime,
    pub kind: Kind,
    pub counter: u64,
    pub source: &'a Source,
    pub removes_illegal: bool,
}

/// The name `pattern` gives; the standard one when nothing is left of it.
pub fn name(pattern: &str, moment: &Moment) -> String {
    let pattern = if moment.kind.is_recording() && pattern == STANDARD { &STANDARD.replacen("Screenshot", "{kind}", 1) } else { pattern };
    let filled = fill(pattern, moment);
    let kept = if moment.removes_illegal { filled.chars().filter(|c| !r#"/\:*?"<>|"#.contains(*c)).collect() } else { filled };
    file_name(&kept).unwrap_or_else(|| fill(STANDARD, moment))
}

fn fill(pattern: &str, moment: &Moment) -> String {
    let (mut name, mut rest) = (String::new(), pattern);
    while let Some(start) = rest.find('{') {
        name.push_str(&rest[..start]);
        rest = &rest[start..];
        match rest.find('}').and_then(|end| Some((end, value(&rest[1..end], pattern, moment)?))) {
            Some((end, value)) => {
                name.push_str(&value);
                rest = &rest[end + 1..];
            }
            None => {
                name.push('{');
                rest = &rest[1..];
            }
        }
    }
    name + rest
}

fn value(token: &str, pattern: &str, moment: &Moment) -> Option<String> {
    let date = moment.date;
    let hour = date.hour();
    Some(match token {
        "year" => format!("{:04}", date.year()),
        "month" => format!("{:02}", u8::from(date.month())),
        "monthName" => date.month().to_string(),
        "day" => format!("{:02}", date.day()),
        "weekday" => date.weekday().to_string(),
        "hour" if pattern.contains("{ampm}") => format!("{:02}", (hour + 11) % 12 + 1),
        "hour" => format!("{hour:02}"),
        "minute" => format!("{:02}", date.minute()),
        "second" => format!("{:02}", date.second()),
        "ampm" => if hour < 12 { "AM" } else { "PM" }.into(),
        "window" => moment.source.window.clone(),
        "app" => moment.source.app.clone(),
        "random" => random(),
        "counter" => moment.counter.to_string(),
        "kind" => moment.kind.word().into(),
        _ => return None,
    })
}

fn random() -> String {
    let mut bytes = [0u8; 4];
    getrandom::fill(&mut bytes).ok();
    let letters = b"abcdefghjkmnpqrstuvwxyz23456789";
    bytes.iter().map(|b| letters[*b as usize % letters.len()] as char).collect()
}

/// `text` as a name both Windows and Linux take: the characters they refuse
/// become dashes, dots at the start and the end go, and it is not too long.
pub fn file_name(text: &str) -> Option<String> {
    let mut name = String::new();
    for c in text.trim().chars() {
        let refused = c.is_control() || r#"/\:*?"<>|"#.contains(c) || (c == '.' && name.chars().all(|c| c == '-'));
        let next = if refused { '-' } else { c };
        if name.len() + next.len_utf8() > 200 {
            break;
        }
        name.push(next);
    }
    let name = name.trim_end_matches([' ', '.']).to_string();
    let device = name.split('.').next().unwrap_or("").to_ascii_uppercase();
    let reserved = matches!(device.as_str(), "CON" | "PRN" | "AUX" | "NUL")
        || (device.len() == 4 && (device.starts_with("COM") || device.starts_with("LPT")) && device.ends_with(|c: char| c.is_ascii_digit()));
    match name.is_empty() {
        true => None,
        false if reserved => Some(format!("{name}-")),
        false => Some(name),
    }
}

/// `folder/name.ending`, numbered when it is taken.
pub fn free_path(folder: &std::path::Path, name: &str, ending: &str) -> std::path::PathBuf {
    let first = folder.join(format!("{name}.{ending}"));
    if !first.exists() {
        return first;
    }
    (2..).map(|n| folder.join(format!("{name} {n}.{ending}"))).find(|path| !path.exists()).expect("numbers do not run out")
}

#[cfg(test)]
mod tests {
    use super::*;
    use time::macros::datetime;

    fn named(pattern: &str, kind: Kind) -> String {
        let source = Source { window: "A/B: {year}".into(), app: "Files".into() };
        name(pattern, &Moment { date: datetime!(2026-12-30 15:04:05 UTC), kind, counter: 7, source: &source, removes_illegal: true })
    }

    #[test]
    fn the_standard_name() {
        assert_eq!(named(STANDARD, Kind::Screenshot), "Screenshot 2026-12-30 at 15.04.05");
        assert_eq!(named(STANDARD, Kind::Gif), "Recording 2026-12-30 at 15.04.05");
    }

    #[test]
    fn tokens_are_filled_once() {
        assert_eq!(named("{app} {window} {counter} {hour}{ampm} {nope}", Kind::Screenshot), "Files AB {year} 7 03PM {nope}");
        assert_eq!(named("  ", Kind::Screenshot), "Screenshot 2026-12-30 at 15.04.05");
    }

    #[test]
    fn names_windows_refuses_are_changed() {
        assert_eq!(file_name("a/b:c. ").as_deref(), Some("a-b-c"));
        assert_eq!(file_name("con").as_deref(), Some("con-"));
        assert_eq!(file_name("...x").as_deref(), Some("---x"));
        assert_eq!(file_name(" "), None);
        assert!(file_name(&"é".repeat(300)).unwrap().len() <= 200);
    }

    #[test]
    fn a_taken_name_gets_a_number() {
        let folder = tempfile::tempdir().unwrap();
        std::fs::write(folder.path().join("a.png"), "").unwrap();
        assert_eq!(free_path(folder.path(), "a", "png"), folder.path().join("a 2.png"));
    }
}
