//! Decides what a capture and a click on its card lead to.

use crate::names::{self, Kind, Moment, Source};
use crate::settings::Settings;
use crate::store::{Item, Store};
use crate::{CardAction, Command, Shot, texts};
use std::path::{Path, PathBuf};
use time::{OffsetDateTime, UtcOffset};

/// One thing for the app to do. An app performs them in order and decides
/// nothing itself.
#[derive(Clone, Debug, PartialEq)]
pub enum Effect {
    ShowCard { item: Item, thumbnail: PathBuf },
    CloseCard { id: String },
    /// Put the picture in this file on the clipboard.
    CopyImage { file: PathBuf },
    Notice { failed: bool, title: String, detail: String },
}

pub struct Shell {
    settings_file: PathBuf,
    pictures: PathBuf,
    settings: Settings,
    store: Store,
    offset: UtcOffset,
}

impl Shell {
    /// `data` is the app's own folder and `pictures` the user's. Call it before
    /// any thread starts: Linux tells the time zone only until then.
    pub fn open(data: &Path, pictures: &Path) -> Shell {
        let settings_file = data.join("settings.json");
        // When it cannot be made, the first capture says so.
        private_folder(data).ok();
        Shell {
            settings: Settings::load(&settings_file),
            settings_file,
            pictures: pictures.into(),
            store: Store::new(data.join("history")),
            offset: UtcOffset::current_local_offset().unwrap_or(UtcOffset::UTC),
        }
    }

    pub fn settings(&self) -> &Settings {
        &self.settings
    }

    pub fn change(&mut self, change: impl FnOnce(&mut Settings)) -> Result<(), String> {
        change(&mut self.settings);
        self.settings.save(&self.settings_file).map_err(|e| e.to_string())
    }

    /// The keys to register, such as "Alt+Shift+3".
    pub fn shortcuts(&self) -> Vec<(Command, String)> {
        let keys = |command: Command| self.settings.shortcuts.get(command.shortcut_key()).filter(|keys| !keys.is_empty());
        Command::ALL.into_iter().filter_map(|command| Some((command, keys(command)?.clone()))).collect()
    }

    /// A picture was taken. Slow for a big one, so not on the UI's thread.
    pub fn captured(&mut self, shot: Shot, source: Source) -> Vec<Effect> {
        self.keep(shot, source).unwrap_or_else(Self::failed)
    }

    pub fn act(&mut self, id: &str, action: CardAction) -> Vec<Effect> {
        self.perform(id, action).unwrap_or_else(Self::failed)
    }

    /// Also for what the app itself could not do.
    pub fn failed(error: String) -> Vec<Effect> {
        vec![Effect::Notice { failed: true, title: error, detail: String::new() }]
    }

    fn keep(&mut self, shot: Shot, source: Source) -> Result<Vec<Effect>, String> {
        let shot = if self.settings.scale_retina_to1x { shot.at_1x() } else { shot };
        let shot = if self.settings.add_border { shot.bordered() } else { shot };
        let name = self.next_name(Kind::Screenshot, &source)?;
        let item = self.store.add_picture(&shot, Kind::Screenshot, name, source)?;
        let (card, copy, save) = (self.settings.show_overlay_after_capture, self.settings.copy_after_capture, self.settings.save_after_capture);
        let mut effects = Vec::new();
        if copy {
            effects.push(Effect::CopyImage { file: self.store.file(&item) });
        }
        let saved = if save { Some(self.save(&item)?) } else { None };
        if card {
            effects.push(Effect::ShowCard { thumbnail: self.store.thumbnail(&item.id), item });
        } else {
            effects.push(saved.unwrap_or_else(|| done(if copy { texts::COPIED } else { texts::KEPT }, &item.name)));
        }
        Ok(effects)
    }

    fn perform(&mut self, id: &str, action: CardAction) -> Result<Vec<Effect>, String> {
        let close = Effect::CloseCard { id: id.into() };
        if action == CardAction::Close {
            return Ok(vec![close]);
        }
        let item = self.store.item(id).ok_or(texts::GONE)?;
        Ok(match action {
            CardAction::Copy => vec![Effect::CopyImage { file: self.store.file(&item) }, close, done(texts::COPIED, &item.name)],
            CardAction::Save => vec![self.save(&item)?, close],
            CardAction::Close => unreachable!("returned above"),
        })
    }

    fn save(&self, item: &Item) -> Result<Effect, String> {
        let folder = self.settings.export_folder(&self.pictures);
        std::fs::create_dir_all(&folder).map_err(|e| e.to_string())?;
        let format = self.settings.file_format.as_str();
        let file = names::free_path(&folder, &item.name, format);
        let bytes = self.store.picture(item)?.encoded(format)?;
        std::fs::write(&file, bytes).map_err(|e| e.to_string())?;
        Ok(done(texts::SAVED, &file.display().to_string()))
    }

    fn next_name(&mut self, kind: Kind, source: &Source) -> Result<String, String> {
        let now = OffsetDateTime::now_utc();
        let date = if self.settings.uses_utc_in_names { now } else { now.to_offset(self.offset) };
        let (counter, removes_illegal) = (self.settings.name_counter, self.settings.removes_illegal_characters);
        let name = names::name(&self.settings.name_template, &Moment { date, kind, counter, source, removes_illegal });
        if self.settings.name_template.contains("{counter}") {
            self.change(|settings| settings.name_counter += 1)?;
        }
        Ok(name)
    }
}

/// Captures can show anything, so other users of the computer must not reach
/// them. Nothing inside a closed folder can be read, whatever its own mode.
fn private_folder(folder: &Path) -> std::io::Result<()> {
    std::fs::create_dir_all(folder)?;
    #[cfg(unix)]
    std::fs::set_permissions(folder, std::os::unix::fs::PermissionsExt::from_mode(0o700))?;
    Ok(())
}

fn done(title: &str, detail: &str) -> Effect {
    Effect::Notice { failed: false, title: title.into(), detail: detail.into() }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn shell(folder: &Path) -> Shell {
        Shell::open(&folder.join("data"), &folder.join("pictures"))
    }

    fn shot() -> Shot {
        Shot { rgba: vec![200; 8 * 6 * 4], width: 8, height: 6, scale: 1.0 }
    }

    #[test]
    fn a_capture_gets_a_card_and_its_buttons_work() {
        let folder = tempfile::tempdir().unwrap();
        let mut shell = shell(folder.path());
        let effects = shell.captured(shot(), Source::default());
        let [Effect::ShowCard { item, thumbnail }] = &effects[..] else { panic!("{effects:?}") };
        assert!(thumbnail.exists());
        let saved = shell.act(&item.id, CardAction::Save);
        assert!(matches!(&saved[..], [Effect::Notice { failed: false, .. }, Effect::CloseCard { .. }]), "{saved:?}");
        assert_eq!(std::fs::read_dir(folder.path().join("pictures")).unwrap().count(), 1);
        assert!(matches!(&shell.act(&item.id, CardAction::Copy)[..], [Effect::CopyImage { file }, Effect::CloseCard { .. }, _] if file.exists()));
    }

    #[cfg(unix)]
    #[test]
    fn other_users_cannot_reach_the_captures() {
        use std::os::unix::fs::PermissionsExt;
        let folder = tempfile::tempdir().unwrap();
        let data = folder.path().join("data");
        std::fs::create_dir(&data).unwrap();
        std::fs::set_permissions(&data, std::fs::Permissions::from_mode(0o755)).unwrap();
        shell(folder.path());
        assert_eq!(std::fs::metadata(&data).unwrap().permissions().mode() & 0o777, 0o700);
    }

    #[test]
    fn settings_decide_what_follows_a_capture() {
        let folder = tempfile::tempdir().unwrap();
        let mut shell = shell(folder.path());
        shell.change(|s| (s.show_overlay_after_capture, s.copy_after_capture) = (false, true)).unwrap();
        let effects = shell.captured(shot(), Source::default());
        assert!(matches!(&effects[..], [Effect::CopyImage { .. }, Effect::Notice { title, .. }] if title == texts::COPIED));
    }

    #[test]
    fn a_capture_that_is_gone_says_so() {
        let folder = tempfile::tempdir().unwrap();
        let effects = shell(folder.path()).act("1-1", CardAction::Copy);
        assert!(matches!(&effects[..], [Effect::Notice { failed: true, title, .. }] if title == texts::GONE));
    }

    #[test]
    fn every_command_has_its_own_words_and_keys() {
        let folder = tempfile::tempdir().unwrap();
        let shell = shell(folder.path());
        assert_eq!(shell.shortcuts(), [(Command::CaptureDisplay, "Alt+Shift+3".to_string())]);
        assert!(Command::ALL.iter().all(|c| Command::from_id(c.id()) == Some(*c)));
    }
}
