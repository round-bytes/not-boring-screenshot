//! The loop: a command captures, the shell decides, `perform` does it.

use crate::{capture, card, place};
use gtk::{gdk, gio, glib, prelude::*};
use nbs_shell::{CardAction, Command, Effect, Shell, layout, names::Source};
use std::cell::{OnceCell, RefCell};
use std::rc::Rc;
use std::sync::{Arc, Mutex};
use std::time::Duration;

pub struct App {
    gtk: gtk::Application,
    /// Shared with the threads that do the slow work.
    shell: Arc<Mutex<Shell>>,
    /// The oldest first, as `layout::cards` places them.
    cards: RefCell<Vec<(String, gtk::Window)>>,
    held: OnceCell<gio::ApplicationHoldGuard>,
}

impl App {
    pub fn new(gtk: &gtk::Application, shell: Shell) -> Rc<App> {
        Rc::new(App { gtk: gtk.clone(), shell: Arc::new(Mutex::new(shell)), cards: RefCell::default(), held: OnceCell::new() })
    }

    /// Keeps the app running while it has no window.
    pub fn stay(&self, gtk: &gtk::Application) {
        self.held.get_or_init(|| gtk.hold());
    }

    pub fn run(self: &Rc<Self>, command: Command) {
        let app = self.clone();
        glib::spawn_future_local(async move {
            match command {
                Command::CaptureDisplay => app.capture_display().await,
            }
        });
    }

    async fn capture_display(self: &Rc<Self>) {
        self.show_cards(false);
        // Time for the desktop to draw itself without them.
        glib::timeout_future(Duration::from_millis(120)).await;
        let shot = capture::display().await;
        self.show_cards(true);
        match shot {
            Ok(shot) => self.ask(move |shell| shell.captured(shot, Source::default())).await,
            Err(error) => self.perform(Shell::failed(error)),
        }
    }

    pub fn act(self: &Rc<Self>, id: String, action: CardAction) {
        let app = self.clone();
        glib::spawn_future_local(async move { app.ask(move |shell| shell.act(&id, action)).await });
    }

    /// Asks the shell away from the UI's thread, then performs the answer.
    async fn ask(self: &Rc<Self>, question: impl FnOnce(&mut Shell) -> Vec<Effect> + Send + 'static) {
        let shell = self.shell.clone();
        let effects = gio::spawn_blocking(move || question(&mut shell.lock().unwrap())).await;
        self.perform(effects.unwrap_or_else(|_| Shell::failed("Something went wrong".into())));
    }

    fn perform(self: &Rc<Self>, effects: Vec<Effect>) {
        for effect in effects {
            match effect {
                Effect::ShowCard { item, thumbnail } => {
                    let window = card::open(self, &item, &thumbnail);
                    self.cards.borrow_mut().push((item.id, window));
                    if self.cards.borrow().len() > layout::MOST_CARDS {
                        self.close_card(0);
                    }
                    self.place_cards();
                }
                Effect::CloseCard { id } => {
                    let at = self.cards.borrow().iter().position(|(card, _)| *card == id);
                    if let Some(at) = at {
                        self.close_card(at);
                        self.place_cards();
                    }
                }
                Effect::CopyImage { file } => match (gdk::Display::default(), gdk::Texture::from_filename(&file)) {
                    (Some(display), Ok(picture)) => display.clipboard().set_texture(&picture),
                    _ => self.perform(Shell::failed("The picture could not be copied".into())),
                },
                Effect::Notice { failed, title, detail } => {
                    let notice = gio::Notification::new(&title);
                    notice.set_body(Some(&detail));
                    notice.set_priority(if failed { gio::NotificationPriority::High } else { gio::NotificationPriority::Low });
                    self.gtk.send_notification(None, &notice);
                }
            }
        }
    }

    fn close_card(&self, at: usize) {
        let (_, window) = self.cards.borrow_mut().remove(at);
        window.destroy();
    }

    fn show_cards(&self, visible: bool) {
        self.cards.borrow().iter().for_each(|(_, window)| window.set_visible(visible));
        if visible {
            self.place_cards();
        }
    }

    fn place_cards(&self) {
        let right = self.shell.lock().unwrap().settings().overlay_side == "right";
        let cards = self.cards.borrow();
        for (frame, (_, window)) in layout::cards(place::work_area(), right, cards.len()).into_iter().zip(cards.iter()) {
            place::float(window, frame);
        }
    }
}
