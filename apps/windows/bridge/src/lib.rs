//! nbs-shell for C#: the same names and no logic. When the shell gets a new
//! command, action or effect, the compiler points at the `match` to extend here.

use nbs_shell::{CardAction, Command, Effect, Shell, Shot, layout, names::Source};
use std::path::Path;
use std::sync::{Arc, Mutex};

uniffi::setup_scaffolding!();

#[derive(uniffi::Enum)]
pub enum AppCommand {
    CaptureDisplay,
}

#[derive(uniffi::Enum)]
pub enum AppCardAction {
    Copy,
    Save,
    Close,
}

#[derive(uniffi::Enum)]
pub enum AppEffect {
    ShowCard { id: String, name: String, thumbnail: String },
    CloseCard { id: String },
    CopyImage { file: String },
    Notice { failed: bool, title: String, detail: String },
}

#[derive(uniffi::Record)]
pub struct AppShortcut {
    pub command: AppCommand,
    pub keys: String,
}

#[derive(uniffi::Record)]
pub struct Frame {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

#[derive(uniffi::Object)]
pub struct AppShell(Mutex<Shell>);

#[uniffi::export]
impl AppShell {
    #[uniffi::constructor]
    pub fn new(data: String, pictures: String) -> Arc<Self> {
        Arc::new(Self(Mutex::new(Shell::open(Path::new(&data), Path::new(&pictures)))))
    }

    /// `bgra` as Windows gives it: rows from the top, no padding. Slow, so not on
    /// the UI's thread.
    pub fn captured(&self, bgra: Vec<u8>, width: u32, height: u32, scale: f32) -> Vec<AppEffect> {
        if width == 0 || height == 0 || bgra.len() as u64 != width as u64 * height as u64 * 4 {
            return self.failed("The capture is incomplete".into());
        }
        let mut rgba = bgra;
        for pixel in rgba.as_chunks_mut::<4>().0 {
            pixel.swap(0, 2);
            pixel[3] = 255;
        }
        effects(self.0.lock().unwrap().captured(Shot { rgba, width, height, scale }, Source::default()))
    }

    pub fn act(&self, id: String, action: AppCardAction) -> Vec<AppEffect> {
        let action = match action {
            AppCardAction::Copy => CardAction::Copy,
            AppCardAction::Save => CardAction::Save,
            AppCardAction::Close => CardAction::Close,
        };
        effects(self.0.lock().unwrap().act(&id, action))
    }

    pub fn failed(&self, error: String) -> Vec<AppEffect> {
        effects(Shell::failed(error))
    }

    pub fn shortcuts(&self) -> Vec<AppShortcut> {
        self.0.lock().unwrap().shortcuts().into_iter().map(|(command, keys)| AppShortcut { command: app_command(command), keys }).collect()
    }

    /// Where the cards go, the oldest first, in points.
    pub fn cards(&self, work: Frame, count: u32) -> Vec<Frame> {
        let right = self.0.lock().unwrap().settings().overlay_side == "right";
        let work = layout::Rect { x: work.x, y: work.y, w: work.w, h: work.h };
        layout::cards(work, right, count as usize).into_iter().map(|r| Frame { x: r.x, y: r.y, w: r.w, h: r.h }).collect()
    }
}

#[uniffi::export]
pub fn command_from_id(id: String) -> Option<AppCommand> {
    Command::from_id(&id).map(app_command)
}

#[uniffi::export]
pub fn most_cards() -> u32 {
    layout::MOST_CARDS as u32
}

fn app_command(command: Command) -> AppCommand {
    match command {
        Command::CaptureDisplay => AppCommand::CaptureDisplay,
    }
}

fn effects(effects: Vec<Effect>) -> Vec<AppEffect> {
    effects
        .into_iter()
        .map(|effect| match effect {
            Effect::ShowCard { item, thumbnail } => AppEffect::ShowCard { id: item.id, name: item.name, thumbnail: text(&thumbnail) },
            Effect::CloseCard { id } => AppEffect::CloseCard { id },
            Effect::CopyImage { file } => AppEffect::CopyImage { file: text(&file) },
            Effect::Notice { failed, title, detail } => AppEffect::Notice { failed, title, detail },
        })
        .collect()
}

fn text(path: &Path) -> String {
    path.display().to_string()
}
