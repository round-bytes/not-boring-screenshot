//! What the user chose, with the Mac app's names and defaults, kept as one
//! JSON file. A value that does not read falls back to its default alone.

use nbs_cloud::drive::FOLDER_NAME;
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Settings {
    // After capture
    pub show_overlay_after_capture: bool,
    pub copy_after_capture: bool,
    pub save_after_capture: bool,
    pub upload_after_capture: bool,
    pub annotate_after_capture: bool,
    pub pin_after_capture: bool,
    pub show_overlay_after_recording: bool,
    pub copy_after_recording: bool,
    pub save_after_recording: bool,
    pub upload_after_recording: bool,
    pub open_video_editor_after_recording: bool,
    pub ignore_after_capture_in_action_shortcuts: bool,
    // General
    pub play_sounds: bool,
    pub save_folder: String,
    pub hide_desktop_icons_while_capturing: bool,
    // Window captures
    pub window_background: String,
    pub window_padding: f64,
    pub window_shadow: bool,
    // Quick access
    pub overlay_side: String,
    pub move_overlay_to_active_screen: bool,
    pub overlay_size: u8,
    pub auto_close_enabled: bool,
    pub auto_close_action: String,
    pub auto_close_seconds: u32,
    pub close_after_dragging: bool,
    pub close_after_uploading: bool,
    pub save_button_behavior: String,
    // Screenshots
    pub file_format: String,
    pub scale_retina_to1x: bool,
    pub add_border: bool,
    pub screenshot_background_preset: Option<String>,
    pub self_timer_seconds: u32,
    pub show_cursor_in_fullscreen: bool,
    pub crosshair_mode: String,
    pub show_magnifier: bool,
    // Recording
    pub show_recording_controls: bool,
    pub dim_screen_while_recording: bool,
    pub show_recording_countdown: bool,
    pub show_cursor_in_recordings: bool,
    pub highlight_clicks: bool,
    pub max_video_height: u32,
    pub video_fps: u32,
    pub gif_fps: u32,
    pub gif_quality: f64,
    pub gif_width: u32,
    pub optimize_gifs: bool,
    // Annotate
    pub inverse_arrow_direction: bool,
    pub smooth_drawing: bool,
    pub background_remember_open: bool,
    pub background_panel_was_open: bool,
    pub shadow_on_objects: bool,
    pub canvas_auto_expand: bool,
    pub show_color_names: bool,
    pub editor_always_on_top: bool,
    pub editor_style: Value,
    pub favorite_colors: Vec<String>,
    pub background_presets: Vec<Preset>,
    pub background_last_used: Option<Value>,
    // Advanced
    pub name_template: String,
    pub uses_utc_in_names: bool,
    pub removes_illegal_characters: bool,
    pub name_counter: u64,
    pub retina_suffix: bool,
    pub clipboard_mode: String,
    pub pin_rounded_corners: bool,
    pub pin_shadow: bool,
    pub pin_border: bool,
    pub history_days: i64,
    pub remember_all_in_one_selection: bool,
    pub ocr_keep_line_breaks: bool,
    pub ocr_detect_links: bool,
    pub url_api_enabled: bool,
    // Cloud
    /// The user's own Google client; empty with a build that brings one.
    pub google_client_id: String,
    pub share_publicly: bool,
    /// The Google Drive folder uploads go into.
    pub drive_folder: String,
    /// The ones the user made up, newest first.
    pub own_drive_folders: Vec<String>,
    pub show_recent_uploads: bool,
    pub recent_uploads: Vec<RecentUpload>,
    // Shortcuts, by action, as "Alt+Shift+4"
    pub shortcuts: BTreeMap<String, String>,
    // What the app remembers
    pub has_completed_onboarding: bool,
    /// By monitor name: x, y, width, height in its pixels.
    pub last_selections: BTreeMap<String, [u32; 4]>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Preset {
    pub id: String,
    pub name: String,
    pub background: Value,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct RecentUpload {
    pub name: String,
    pub link: String,
}

pub const RECENT_UPLOADS: usize = 10;
pub const OWN_DRIVE_FOLDERS: usize = 10;

impl Default for Settings {
    fn default() -> Self {
        let shortcuts = [("captureFullscreen", "Alt+Shift+3"), ("captureArea", "Alt+Shift+4"), ("allInOne", "Alt+Shift+5")];
        Settings {
            show_overlay_after_capture: true,
            copy_after_capture: false,
            save_after_capture: false,
            upload_after_capture: false,
            annotate_after_capture: false,
            pin_after_capture: false,
            show_overlay_after_recording: true,
            copy_after_recording: false,
            save_after_recording: false,
            upload_after_recording: false,
            open_video_editor_after_recording: false,
            ignore_after_capture_in_action_shortcuts: true,
            play_sounds: false,
            save_folder: String::new(),
            hide_desktop_icons_while_capturing: false,
            window_background: "wallpaper".into(),
            window_padding: 0.5,
            window_shadow: true,
            overlay_side: "left".into(),
            move_overlay_to_active_screen: true,
            overlay_size: 2,
            auto_close_enabled: false,
            auto_close_action: "saveAndClose".into(),
            auto_close_seconds: 30,
            close_after_dragging: true,
            close_after_uploading: true,
            save_button_behavior: "exportLocation".into(),
            file_format: "png".into(),
            scale_retina_to1x: false,
            add_border: false,
            screenshot_background_preset: None,
            self_timer_seconds: 5,
            show_cursor_in_fullscreen: false,
            crosshair_mode: "disabled".into(),
            show_magnifier: false,
            show_recording_controls: true,
            dim_screen_while_recording: true,
            show_recording_countdown: false,
            show_cursor_in_recordings: true,
            highlight_clicks: false,
            max_video_height: 0,
            video_fps: 30,
            gif_fps: 20,
            gif_quality: 0.75,
            gif_width: 800,
            optimize_gifs: true,
            inverse_arrow_direction: false,
            smooth_drawing: true,
            background_remember_open: false,
            background_panel_was_open: false,
            shadow_on_objects: true,
            canvas_auto_expand: false,
            show_color_names: false,
            editor_always_on_top: false,
            editor_style: Value::Null,
            favorite_colors: vec![],
            background_presets: vec![],
            background_last_used: None,
            name_template: crate::names::STANDARD.into(),
            uses_utc_in_names: false,
            removes_illegal_characters: true,
            name_counter: 1,
            retina_suffix: true,
            clipboard_mode: "imageOnly".into(),
            pin_rounded_corners: true,
            pin_shadow: true,
            pin_border: true,
            history_days: 7,
            remember_all_in_one_selection: true,
            ocr_keep_line_breaks: false,
            ocr_detect_links: true,
            url_api_enabled: false,
            google_client_id: String::new(),
            share_publicly: true,
            drive_folder: FOLDER_NAME.into(),
            own_drive_folders: vec![],
            show_recent_uploads: true,
            recent_uploads: vec![],
            shortcuts: shortcuts.iter().map(|(name, keys)| (name.to_string(), keys.to_string())).collect(),
            has_completed_onboarding: false,
            last_selections: BTreeMap::new(),
        }
    }
}

impl Settings {
    /// `values` over `self`, field by field: one that does not fit is left out.
    pub fn merged(&self, values: &Map<String, Value>) -> Settings {
        let mut all = serde_json::to_value(self).expect("settings are JSON");
        for (key, value) in values {
            let Some(slot) = all.get(key).cloned() else { continue };
            // A slider says 4.0 where a whole number is kept.
            let whole = value.as_f64().filter(|v| (slot.is_i64() || slot.is_u64()) && value.is_f64() && v.fract() == 0.0);
            all[key] = whole.map_or_else(|| value.clone(), |v| Value::from(v as i64));
            if serde_json::from_value::<Settings>(all.clone()).is_err() {
                all[key] = slot;
            }
        }
        let mut merged: Settings = serde_json::from_value(all).expect("every field was checked");
        merged.clamp();
        merged
    }

    fn clamp(&mut self) {
        self.overlay_size = self.overlay_size.min(4);
        self.window_padding = self.window_padding.clamp(0.0, 1.0);
        self.gif_fps = self.gif_fps.clamp(5, 50);
        self.gif_quality = self.gif_quality.clamp(0.0, 1.0);
        self.gif_width = self.gif_width.clamp(100, 4096);
        self.video_fps = self.video_fps.clamp(5, 60);
        self.self_timer_seconds = self.self_timer_seconds.clamp(1, 60);
        self.auto_close_seconds = self.auto_close_seconds.clamp(3, 3600);
        self.recent_uploads.truncate(RECENT_UPLOADS);
    }

    pub fn load(file: &Path) -> Settings {
        let stored = std::fs::read(file).ok().and_then(|bytes| serde_json::from_slice::<Map<String, Value>>(&bytes).ok());
        Settings::default().merged(&stored.unwrap_or_default())
    }

    /// Written beside and moved into place, so a crash leaves the old file.
    pub fn save(&self, file: &Path) -> std::io::Result<()> {
        if let Some(folder) = file.parent() {
            std::fs::create_dir_all(folder)?;
        }
        let new = file.with_extension("new");
        std::fs::write(&new, serde_json::to_vec_pretty(self)?)?;
        std::fs::rename(new, file)
    }

    /// The space around a window on its wallpaper, in points: 24 at the
    /// slider's start, 64 at its middle, 128 at its end.
    pub fn window_padding_points(&self) -> f32 {
        let t = self.window_padding as f32;
        if t <= 0.5 { 24.0 + 40.0 * (t / 0.5) } else { 64.0 + 64.0 * ((t - 0.5) / 0.5) }
    }

    /// Where files are saved: the chosen folder, or `pictures`.
    pub fn export_folder(&self, pictures: &Path) -> PathBuf {
        if self.save_folder.is_empty() { pictures.to_path_buf() } else { PathBuf::from(&self.save_folder) }
    }

    /// Uploads go into the folder called `name` from now on. One that is known
    /// already, whatever its capitals, is that one; a blank name changes nothing.
    pub fn use_drive_folder(&mut self, name: &str) {
        let name: String = name.lines().collect::<Vec<_>>().join(" ").trim().chars().take(100).collect();
        if name.is_empty() {
            return;
        }
        let known = std::iter::once(FOLDER_NAME).chain(self.own_drive_folders.iter().map(String::as_str));
        let known = known.into_iter().find(|known| known.to_lowercase() == name.to_lowercase()).map(String::from);
        self.drive_folder = known.unwrap_or_else(|| {
            self.own_drive_folders.insert(0, name.clone());
            self.own_drive_folders.truncate(OWN_DRIVE_FOLDERS);
            name
        });
    }

    pub fn remember_upload(&mut self, name: &str, link: &str) {
        self.recent_uploads.retain(|upload| upload.link != link);
        self.recent_uploads.insert(0, RecentUpload { name: name.into(), link: link.into() });
        self.recent_uploads.truncate(RECENT_UPLOADS);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn map(value: Value) -> Map<String, Value> {
        value.as_object().unwrap().clone()
    }

    #[test]
    fn a_bad_value_costs_only_itself() {
        let merged = Settings::default().merged(&map(json!({"playSounds": true, "overlaySize": "big", "unknown": 1, "gifFps": 900})));
        assert!(merged.play_sounds);
        assert_eq!(merged.overlay_size, 2);
        assert_eq!(merged.gif_fps, 50);
    }

    #[test]
    fn a_whole_number_may_come_with_a_point() {
        let merged = Settings::default().merged(&map(json!({"overlaySize": 4.0, "windowPadding": 1.0, "gifWidth": 400.5})));
        assert_eq!((merged.overlay_size, merged.window_padding, merged.gif_width), (4, 1.0, 800));
    }

    #[test]
    fn settings_come_back_from_the_file() {
        let folder = tempfile::tempdir().unwrap();
        let file = folder.path().join("a/settings.json");
        let mut settings = Settings::default();
        settings.overlay_side = "right".into();
        settings.shortcuts.insert("captureWindow".into(), "Ctrl+Alt+W".into());
        settings.save(&file).unwrap();
        assert_eq!(Settings::load(&file), settings);
        std::fs::write(&file, "not json").unwrap();
        assert_eq!(Settings::load(&file), Settings::default());
    }

    #[test]
    fn padding_follows_the_slider() {
        let mut settings = Settings::default();
        assert_eq!(settings.window_padding_points(), 64.0);
        settings.window_padding = 0.0;
        assert_eq!(settings.window_padding_points(), 24.0);
        settings.window_padding = 1.0;
        assert_eq!(settings.window_padding_points(), 128.0);
    }

    #[test]
    fn a_drive_folder_is_chosen_by_name() {
        let mut settings = Settings::default();
        assert_eq!(settings.drive_folder, "Openshot");
        settings.use_drive_folder("  Client\nwork ");
        settings.use_drive_folder(" \n ");
        assert_eq!(settings.drive_folder, "Client work");
        settings.use_drive_folder("Videos");
        settings.use_drive_folder("openshot");
        assert_eq!(settings.drive_folder, "Openshot");
        settings.use_drive_folder("client WORK");
        assert_eq!(settings.drive_folder, "Client work");
        assert_eq!(settings.own_drive_folders, ["Videos", "Client work"]);
        (0..12).for_each(|i| settings.use_drive_folder(&format!("Folder {i}")));
        assert_eq!(settings.own_drive_folders.len(), OWN_DRIVE_FOLDERS);
    }

    #[test]
    fn uploads_are_kept_newest_first_and_once() {
        let mut settings = Settings::default();
        for i in 0..12 {
            settings.remember_upload("n", &format!("l{i}"));
        }
        settings.remember_upload("n", "l5");
        assert_eq!(settings.recent_uploads.len(), RECENT_UPLOADS);
        assert_eq!(settings.recent_uploads[0].link, "l5");
    }
}
