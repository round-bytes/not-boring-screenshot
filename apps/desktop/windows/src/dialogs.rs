//! Windows' own dialogs for files and colours, and dragging a file out.

use crate::later::post;
use crate::ui::paint::Color;
use openshot_shared::shell::Filter;
use openshot_shared::shot::Shot;
use std::cell::RefCell;
use std::path::{Path, PathBuf};
use std::sync::mpsc;
use windows::Win32::Foundation::{COLORREF, HWND, POINT, SIZE};
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::System::Com::*;
use windows::Win32::System::Ole::{DROPEFFECT, DROPEFFECT_COPY, DROPEFFECT_NONE};
use windows::Win32::UI::Controls::Dialogs::{CC_FULLOPEN, CC_RGBINIT, CHOOSECOLORW, ChooseColorW};
use windows::Win32::UI::Shell::Common::COMDLG_FILTERSPEC;
use windows::Win32::UI::Shell::*;
use windows::Win32::UI::WindowsAndMessaging::GetForegroundWindow;
use windows::core::{HSTRING, PCWSTR};

pub enum Asks {
    File(String, Vec<String>),
    Folder,
    NewFile { folder: PathBuf, name: String, kind: String, endings: Vec<String> },
}

pub fn filter((name, endings): Filter) -> (String, Vec<String>) {
    (name.into(), endings.iter().map(|ending| ending.to_string()).collect())
}

/// Not for the main thread: it waits for the user.
pub fn ask(asks: Asks) -> Option<PathBuf> {
    let (answer, answered) = mpsc::channel();
    post(move || {
        answer.send(shown(asks).ok()).ok();
    });
    answered.recv().ok().flatten()
}

fn shown(asks: Asks) -> windows::core::Result<PathBuf> {
    let kinds = |kind: &str, endings: &[String]| (HSTRING::from(kind), HSTRING::from(endings.iter().map(|ending| format!("*.{ending}")).collect::<Vec<_>>().join(";")));
    // SAFETY: every text lives until the dialog is closed.
    unsafe {
        let dialog: IFileDialog = match &asks {
            Asks::NewFile { .. } => CoCreateInstance::<_, IFileSaveDialog>(&FileSaveDialog, None, CLSCTX_INPROC_SERVER)?.into(),
            _ => CoCreateInstance::<_, IFileOpenDialog>(&FileOpenDialog, None, CLSCTX_INPROC_SERVER)?.into(),
        };
        let mut options = dialog.GetOptions()? | FOS_FORCEFILESYSTEM;
        let (name, pattern) = match &asks {
            Asks::File(kind, endings) | Asks::NewFile { kind, endings, .. } => kinds(kind, endings),
            Asks::Folder => {
                options |= FOS_PICKFOLDERS;
                Default::default()
            }
        };
        dialog.SetOptions(options)?;
        if !pattern.is_empty() {
            dialog.SetFileTypes(&[COMDLG_FILTERSPEC { pszName: PCWSTR(name.as_ptr()), pszSpec: PCWSTR(pattern.as_ptr()) }])?;
        }
        if let Asks::NewFile { folder, name, endings, .. } = &asks {
            dialog.SetFileName(&HSTRING::from(name.as_str()))?;
            if let Some(ending) = endings.first() {
                dialog.SetDefaultExtension(&HSTRING::from(ending.as_str()))?;
            }
            if let Ok(folder) = SHCreateItemFromParsingName::<_, _, IShellItem>(&HSTRING::from(folder.as_path()), None) {
                dialog.SetFolder(&folder).ok();
            }
        }
        let front = GetForegroundWindow();
        dialog.Show(crate::ui::window::ui_of(front).map(|_| front))?;
        let path = dialog.GetResult()?.GetDisplayName(SIGDN_FILESYSPATH)?;
        let file = path.to_string().map(PathBuf::from);
        CoTaskMemFree(Some(path.0.cast()));
        Ok(file?)
    }
}

thread_local! {
    /// The colours the user made in the dialog.
    static OWN: RefCell<[COLORREF; 16]> = const { RefCell::new([COLORREF(0xffffff); 16]) };
}

pub fn color(window: HWND, now: Color) -> Option<(u8, u8, u8)> {
    let part = |v: f32| (v * 255.0).round() as u32;
    let mut own = OWN.with_borrow(|own| *own);
    let mut asks = CHOOSECOLORW {
        lStructSize: size_of::<CHOOSECOLORW>() as u32, hwndOwner: window, rgbResult: COLORREF(part(now.r) | part(now.g) << 8 | part(now.b) << 16), lpCustColors: own.as_mut_ptr(), Flags: CC_FULLOPEN | CC_RGBINIT, ..Default::default()
    };
    // SAFETY: the sixteen colours live until the dialog is closed.
    let is_chosen = unsafe { ChooseColorW(&mut asks) }.as_bool();
    OWN.with_borrow_mut(|kept| *kept = own);
    let [r, g, b, _] = asks.rgbResult.0.to_le_bytes();
    is_chosen.then_some((r, g, b))
}

/// Windows drags the file until the button is let go. Whether it was dropped.
pub fn drag(window: HWND, file: &Path, picture: &[u8]) -> windows::core::Result<bool> {
    // SAFETY: Windows makes the objects and frees them; the bitmap is given away.
    unsafe {
        let item: IShellItem = SHCreateItemFromParsingName(&HSTRING::from(file), None)?;
        let data: IDataObject = item.BindToHandler(None, &BHID_DataObject)?;
        if let Ok(shot) = Shot::decode(picture)
            && let Some(bitmap) = drag_picture(&shot)
        {
            let helper: IDragSourceHelper = CoCreateInstance(&CLSID_DragDropHelper, None, CLSCTX_INPROC_SERVER)?;
            let (w, h) = (shot.width as i32, shot.height as i32);
            let image = SHDRAGIMAGE { sizeDragImage: SIZE { cx: w, cy: h }, ptOffset: POINT { x: w / 2, y: h / 2 }, hbmpDragImage: bitmap, crColorKey: COLORREF(0xffff_ffff) };
            if helper.InitializeFromBitmap(&image, &data).is_err() {
                let _ = DeleteObject(bitmap.into());
            }
        }
        let effect: DROPEFFECT = SHDoDragDrop(Some(window), &data, None, DROPEFFECT_COPY)?;
        Ok(effect != DROPEFFECT_NONE)
    }
}

fn drag_picture(shot: &Shot) -> Option<HBITMAP> {
    let info = BITMAPINFO { bmiHeader: BITMAPINFOHEADER { biSize: size_of::<BITMAPINFOHEADER>() as u32, biWidth: shot.width as i32, biHeight: -(shot.height as i32), biPlanes: 1, biBitCount: 32, ..Default::default() }, ..Default::default() };
    let mut bits = std::ptr::null_mut();
    // SAFETY: the bitmap has four bytes for each pixel, and the picture too.
    unsafe {
        let made = CreateDIBSection(None, &info, DIB_RGB_COLORS, &mut bits, None, 0).ok()?;
        let to = std::slice::from_raw_parts_mut(bits.cast::<u8>(), shot.rgba.len());
        for (to, from) in to.chunks_exact_mut(4).zip(shot.rgba.chunks_exact(4)) {
            to.copy_from_slice(&[from[2], from[1], from[0], from[3]]);
        }
        Some(made)
    }
}
