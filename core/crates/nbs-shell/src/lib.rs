//! Everything the Windows and Linux apps would otherwise write twice.
//!
//! One loop drives both: the app captures pixels, [`Shell`] decides what
//! happens, and the app performs the [`Effect`]s it returns. Nothing here
//! opens a window or calls the system. See docs/native-apps.md.

pub mod command;
pub mod layout;
pub mod names;
pub mod settings;
pub mod shell;
pub mod shot;
pub mod store;
pub mod texts;

pub use command::{CardAction, Command};
pub use shell::{Effect, Shell};
pub use shot::Shot;
