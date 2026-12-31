//! What a user can ask for. A shortcut, a menu item and the command line all
//! name the same [`Command`], so a new one is added here and works in all three.

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Command {
    CaptureDisplay,
}

impl Command {
    /// In the order of the menu. A command is listed once it works.
    pub const ALL: [Command; 1] = [Command::CaptureDisplay];

    /// As typed after the program's name.
    pub fn id(self) -> &'static str {
        match self {
            Command::CaptureDisplay => "capture-display",
        }
    }

    pub fn title(self) -> &'static str {
        match self {
            Command::CaptureDisplay => "Capture Fullscreen",
        }
    }

    /// Its key in `Settings::shortcuts`, the same as in the Mac app.
    pub fn shortcut_key(self) -> &'static str {
        match self {
            Command::CaptureDisplay => "captureFullscreen",
        }
    }

    pub fn from_id(id: &str) -> Option<Command> {
        Self::ALL.into_iter().find(|command| command.id() == id)
    }
}

/// What a card's buttons and keys do.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CardAction {
    Copy,
    Save,
    Close,
}
