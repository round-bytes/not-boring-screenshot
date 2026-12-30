//! Not Boring Screenshot for Windows and Linux. The pages in `ui` draw the
//! windows; everything they do goes through the commands here.

pub mod actions;
pub mod app;
pub mod card;
pub mod desktop;
pub mod drive;
pub mod editor;
pub mod files;
pub mod flow;
pub mod history;
pub mod menus;
pub mod movie;
pub mod names;
pub mod notice;
pub mod pictures;
pub mod pin;
pub mod pointer;
pub mod recording;
pub mod screen;
pub mod scrolling;
pub mod settings;
pub mod settings_window;
pub mod shot;
pub mod store;
pub mod strings;
pub mod text;
pub mod tray;
pub mod trim;
pub mod windows;
#[cfg(target_os = "linux")]
pub mod x11;

use std::sync::LazyLock;
use tauri::{AppHandle, Emitter, Manager, RunEvent, WindowEvent};
use tauri_plugin_deep_link::DeepLinkExt;

/// Read before any other thread starts: Linux does not tell it later.
pub static LOCAL_OFFSET: LazyLock<time::UtcOffset> = LazyLock::new(|| time::UtcOffset::current_local_offset().unwrap_or(time::UtcOffset::UTC));

fn closed(app: &AppHandle, window: &tauri::Window, event: &WindowEvent) {
    let label = window.label();
    match event {
        // The editor's page asks about unsaved changes first.
        WindowEvent::CloseRequested { api, .. } if label.starts_with("editor-") => {
            api.prevent_close();
            app.emit_to(label, "close-asked", ()).ok();
        }
        WindowEvent::Destroyed if label.starts_with("trim-") => {
            app::lock(&app::state(app).trims).remove(label);
        }
        WindowEvent::Destroyed if label == "settings" => settings_window::register(app),
        _ => {}
    }
}

fn set_up(app: &AppHandle) -> tauri::Result<()> {
    app.manage(app::App::new(app));
    tray::build(app)?;
    settings_window::register(app);
    drive::wake(app);
    #[cfg(any(windows, target_os = "linux"))]
    app.deep_link().register_all().ok();
    let handle = app.clone();
    app.deep_link().on_open_url(move |event| {
        for url in event.urls() {
            actions::open_link(&handle, url.as_str());
        }
    });
    let arguments: Vec<String> = std::env::args().collect();
    let handle = app.clone();
    std::thread::spawn(move || {
        history::prune(&handle);
        if !app::state(&handle).settings().has_completed_onboarding {
            settings_window::welcome(&handle).ok();
        }
        actions::command_line(&handle, &arguments);
    });
    Ok(())
}

pub fn run() {
    LazyLock::force(&LOCAL_OFFSET);
    // Placing windows and taking pictures need X11; Wayland desktops have it too.
    #[cfg(target_os = "linux")]
    if std::env::var_os("GDK_BACKEND").is_none() && std::env::var_os("DISPLAY").is_some() {
        // SAFETY: no other thread runs yet.
        unsafe { std::env::set_var("GDK_BACKEND", "x11") };
    }
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, arguments, _| {
            if arguments.len() > 1 {
                actions::command_line(app, &arguments);
            } else {
                actions::act(app, "settings");
            }
        }))
        .plugin(tauri_plugin_deep_link::init())
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_global_shortcut::Builder::new().build())
        .plugin(tauri_plugin_autostart::init(tauri_plugin_autostart::MacosLauncher::LaunchAgent, None))
        .register_asynchronous_uri_scheme_protocol("nbs", |context, request, responder| {
            let app = context.app_handle().clone();
            let path = request.uri().path().to_string();
            std::thread::spawn(move || responder.respond(pictures::answer(&app, &path)));
        })
        .invoke_handler(tauri::generate_handler![
            card::item_action,
            card::item_state,
            drive::drive_cancel,
            drive::drive_client,
            drive::drive_connect,
            drive::drive_disconnect,
            drive::drive_state,
            editor::editor_add,
            editor::editor_cursor,
            editor::editor_do,
            editor::editor_drag,
            editor::editor_leave,
            editor::editor_overlay,
            editor::editor_stage,
            flow::overlay_cancel,
            flow::overlay_finish,
            flow::overlay_state,
            flow::ready,
            history::close_me,
            history::history_clear,
            history::history_items,
            windows::page_failed,
            menus::item_menu,
            menus::pin_menu,
            notice::notice_open,
            notice::notice_state,
            pin::pin_change,
            pin::pin_close,
            pin::pin_state,
            recording::recording_do,
            recording::recording_state,
            scrolling::scrolling_end,
            settings_window::about_here,
            settings_window::change_settings,
            settings_window::change_shortcut,
            settings_window::choose_folder,
            settings_window::listen_for_shortcuts,
            settings_window::open_page,
            settings_window::name_example,
            settings_window::restore_shortcuts,
            settings_window::run_action,
            settings_window::settings,
            settings_window::start_at_login,
            trim::trim_save,
            trim::trim_state,
        ])
        .setup(|app| Ok(set_up(app.handle())?))
        .on_menu_event(|app, event| menus::chosen(app, event.id().as_ref()))
        .on_window_event(|window, event| closed(window.app_handle(), window, event))
        .build(tauri::generate_context!())
        .expect("the app starts")
        .run(|app, event| match event {
            // Without windows it stays in the tray.
            RunEvent::ExitRequested { api, code: None, .. } => api.prevent_exit(),
            RunEvent::Exit => actions::stop_all(app),
            _ => {}
        });
}
