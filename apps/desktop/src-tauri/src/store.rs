//! Every capture, each in its own folder: the picture or recording as it was
//! taken, a small preview, the annotations made on it, and what it is.

use crate::names::{Kind, Source};
use crate::shot::{Area, Shot};
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::{Path, PathBuf};
use time::OffsetDateTime;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Item {
    pub id: String,
    pub kind: Kind,
    /// The file name without its ending.
    pub name: String,
    /// "png", "mp4" or "gif".
    pub ending: String,
    pub width: u32,
    pub height: u32,
    pub scale: f32,
    /// Seconds since 1970.
    pub created: i64,
    /// Of a recording, in seconds.
    #[serde(default)]
    pub duration: f64,
    #[serde(default)]
    pub source: Source,
    /// Its picture was annotated: `annotated.png` is what is shown.
    #[serde(default)]
    pub annotated: bool,
}

pub struct Store {
    folder: PathBuf,
}

const THUMBNAIL: u32 = 900;

impl Store {
    pub fn new(folder: PathBuf) -> Store {
        Store { folder }
    }

    fn home(&self, id: &str) -> PathBuf {
        self.folder.join(id)
    }

    /// Ids are digits and dashes; what a web view sends may be anything.
    pub fn is_id(id: &str) -> bool {
        !id.is_empty() && id.len() <= 40 && id.bytes().all(|b| b.is_ascii_digit() || b == b'-')
    }

    fn new_id() -> String {
        let mut salt = [0u8; 4];
        getrandom::fill(&mut salt).ok();
        format!("{:013}-{:010}", OffsetDateTime::now_utc().unix_timestamp_nanos() / 1_000_000, u32::from_le_bytes(salt))
    }

    pub fn add_picture(&self, shot: &Shot, kind: Kind, name: String, source: Source) -> Result<Item, String> {
        let item = Item {
            id: Self::new_id(),
            kind,
            name,
            ending: "png".into(),
            width: shot.width,
            height: shot.height,
            scale: shot.scale,
            created: OffsetDateTime::now_utc().unix_timestamp(),
            duration: 0.0,
            source,
            annotated: false,
        };
        let home = self.home(&item.id);
        fs::create_dir_all(&home).map_err(text)?;
        fs::write(home.join("capture.png"), shot.png()?).map_err(text)?;
        self.write_thumbnail(&item.id, shot)?;
        self.write(&item)?;
        Ok(item)
    }

    /// Takes the finished file at `path` and its first picture.
    pub fn add_recording(&self, path: &Path, poster: &Shot, kind: Kind, name: String, duration: f64) -> Result<Item, String> {
        let ending = if kind == Kind::Gif { "gif" } else { "mp4" };
        let item = Item {
            id: Self::new_id(),
            kind,
            name,
            ending: ending.into(),
            width: poster.width,
            height: poster.height,
            scale: poster.scale,
            created: OffsetDateTime::now_utc().unix_timestamp(),
            duration,
            source: Source::default(),
            annotated: false,
        };
        let home = self.home(&item.id);
        fs::create_dir_all(&home).map_err(text)?;
        let file = home.join(format!("capture.{ending}"));
        if fs::rename(path, &file).is_err() {
            fs::copy(path, &file).map_err(text)?;
            fs::remove_file(path).ok();
        }
        self.write_thumbnail(&item.id, poster)?;
        self.write(&item)?;
        Ok(item)
    }

    /// Puts the trimmed file at `path` in the recording's place.
    pub fn replace_recording(&self, item: &Item, path: &Path, poster: &Shot, duration: f64) -> Result<(), String> {
        let mut item = item.clone();
        fs::copy(path, self.file(&item)).map_err(text)?;
        fs::remove_file(path).ok();
        self.write_thumbnail(&item.id, poster)?;
        (item.width, item.height, item.duration) = (poster.width, poster.height, duration);
        self.write(&item)
    }

    fn write_thumbnail(&self, id: &str, shot: &Shot) -> Result<(), String> {
        // Of a very long capture the middle is shown, so only that is kept.
        let (w, h) = (shot.width.min(shot.height * 2), shot.height.min(shot.width * 2));
        let middle = shot.crop(Area { x: (shot.width - w) / 2, y: (shot.height - h) / 2, w, h });
        fs::write(self.home(id).join("thumbnail.png"), middle.as_ref().unwrap_or(shot).fitted(THUMBNAIL).png()?).map_err(text)
    }

    pub fn write(&self, item: &Item) -> Result<(), String> {
        fs::write(self.home(&item.id).join("item.json"), serde_json::to_vec(item).map_err(text)?).map_err(text)
    }

    pub fn item(&self, id: &str) -> Option<Item> {
        if !Self::is_id(id) {
            return None;
        }
        serde_json::from_slice(&fs::read(self.home(id).join("item.json")).ok()?).ok()
    }

    /// Newest first.
    pub fn items(&self) -> Vec<Item> {
        let mut items: Vec<Item> = fs::read_dir(&self.folder)
            .into_iter()
            .flatten()
            .flatten()
            .filter_map(|entry| self.item(entry.file_name().to_str()?))
            .collect();
        // An id starts with when it was made, always as many digits.
        items.sort_by(|a, b| b.id.cmp(&a.id));
        items
    }

    /// The file to show, copy and send.
    pub fn file(&self, item: &Item) -> PathBuf {
        self.home(&item.id).join(if item.annotated { "annotated.png".into() } else { format!("capture.{}", item.ending) })
    }

    pub fn original(&self, item: &Item) -> PathBuf {
        self.home(&item.id).join(format!("capture.{}", item.ending))
    }

    pub fn thumbnail(&self, id: &str) -> PathBuf {
        self.home(id).join("thumbnail.png")
    }

    pub fn picture(&self, item: &Item) -> Result<Shot, String> {
        let mut shot = Shot::decode(&fs::read(self.file(item)).map_err(text)?)?;
        shot.scale = item.scale;
        Ok(shot)
    }

    pub fn document(&self, id: &str) -> Option<String> {
        fs::read_to_string(self.home(id).join("document.json")).ok()
    }

    /// Keeps the annotations and the picture they make; added pictures and
    /// backgrounds are kept beside them by id.
    pub fn annotate(&self, item: &mut Item, document: &str, picture: &Shot, images: &[(String, Shot)]) -> Result<(), String> {
        let home = self.home(&item.id);
        fs::write(home.join("document.json"), document).map_err(text)?;
        for (id, shot) in images {
            let Some(name) = crate::names::file_name(id) else { continue };
            let file = home.join(format!("image-{name}.png"));
            if !file.exists() {
                fs::write(file, shot.png()?).map_err(text)?;
            }
        }
        fs::write(home.join("annotated.png"), picture.png()?).map_err(text)?;
        self.write_thumbnail(&item.id, picture)?;
        item.annotated = true;
        (item.width, item.height) = (picture.width, picture.height);
        self.write(item)
    }

    pub fn held_image(&self, item: &str, id: &str) -> Option<Shot> {
        let name = crate::names::file_name(id)?;
        Shot::decode(&fs::read(self.home(item).join(format!("image-{name}.png"))).ok()?).ok()
    }

    pub fn remove(&self, id: &str) -> Result<(), String> {
        if !Self::is_id(id) {
            return Err(crate::strings::text("error.historyGone"));
        }
        fs::remove_dir_all(self.home(id)).map_err(text)
    }

    /// Removes what is older than `days`, but nothing in `kept`; `days`
    /// under 0 keeps everything.
    pub fn prune(&self, days: i64, now: i64, kept: &[String]) {
        for item in self.items() {
            if days >= 0 && now - item.created >= days * 86_400 && !kept.contains(&item.id) {
                self.remove(&item.id).ok();
            }
        }
    }
}

fn text(error: impl std::fmt::Display) -> String {
    error.to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn shot(value: u8) -> Shot {
        Shot { rgba: vec![value; 4 * 4 * 4], width: 4, height: 4, scale: 2.0 }
    }

    #[test]
    fn captures_come_back_newest_first() {
        let folder = tempfile::tempdir().unwrap();
        let store = Store::new(folder.path().join("history"));
        assert!(store.items().is_empty());
        let a = store.add_picture(&shot(255), Kind::Screenshot, "a".into(), Source::default()).unwrap();
        std::thread::sleep(std::time::Duration::from_millis(3));
        let b = store.add_picture(&shot(255), Kind::Screenshot, "b".into(), Source::default()).unwrap();
        assert_eq!(store.items().iter().map(|i| &i.name).collect::<Vec<_>>(), ["b", "a"]);
        assert_eq!(store.picture(&a).unwrap(), shot(255));
        store.prune(1, b.created + 86_400, &[a.id.clone()]);
        assert_eq!(store.items(), [a]);
    }

    #[test]
    fn annotations_change_what_is_shown_and_keep_the_original() {
        let folder = tempfile::tempdir().unwrap();
        let store = Store::new(folder.path().into());
        let mut item = store.add_picture(&shot(255), Kind::Screenshot, "a".into(), Source::default()).unwrap();
        store.annotate(&mut item, "{}", &shot(255).crop(crate::shot::Area { x: 0, y: 0, w: 2, h: 4 }).unwrap(), &[("x".into(), shot(255))]).unwrap();
        let item = store.item(&item.id).unwrap();
        assert_eq!(item.width, 2);
        assert_eq!(store.picture(&item).unwrap().width, 2);
        assert!(store.original(&item).exists() && store.held_image(&item.id, "x").is_some());
        assert_eq!(store.document(&item.id).as_deref(), Some("{}"));
    }

    #[test]
    fn an_id_cannot_leave_the_folder() {
        let store = Store::new("/nowhere".into());
        assert!(store.item("../x").is_none() && store.remove("..").is_err() && store.remove("").is_err());
    }
}
