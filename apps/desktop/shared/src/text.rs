//! Reading the text, or the codes, in a picture.

use crate::app::state;
use crate::flow::Purpose;
use crate::notice::Notice;
use crate::shot::Shot;
use crate::strings::text;
use crate::shell::AppHandle;

pub fn read(app: &AppHandle, shot: &Shot, purpose: Purpose) -> Result<(), String> {
    let settings = state(app).settings();
    let keeps_lines = match purpose {
        Purpose::TextWithLineBreaks => true,
        Purpose::TextWithoutLineBreaks => false,
        _ => settings.ocr_keep_line_breaks,
    };
    let found = match codes(shot) {
        Some(codes) => codes,
        None => {
            let lines = lines(shot)?;
            if keeps_lines { lines.join("\n") } else { joined(&lines) }
        }
    };
    if found.is_empty() {
        let notice = Notice { icon: "text", title: text("notice.noTextFound"), detail: text("notice.clipboardUnchanged"), ..Notice::default() };
        crate::notice::show(app, notice);
        return Ok(());
    }
    crate::files::copy_text(app, &found)?;
    let link = settings.ocr_detect_links.then(|| link_in(&found)).flatten().unwrap_or_default();
    let button = if link.is_empty() { String::new() } else { text("notice.open") };
    let detail = if link.is_empty() { found.chars().take(120).collect() } else { link.clone() };
    crate::notice::show(app, Notice { icon: "text", title: text("notice.textCopied"), detail, button, link });
    Ok(())
}

/// What the QR codes in the picture say, the top one first.
fn codes(shot: &Shot) -> Option<String> {
    let (w, h) = (shot.width as usize, shot.height as usize);
    let grey = |x: usize, y: usize| {
        let at = (y * w + x) * 4;
        ((shot.rgba[at] as u32 * 299 + shot.rgba[at + 1] as u32 * 587 + shot.rgba[at + 2] as u32 * 114) / 1000) as u8
    };
    let mut image = rqrr::PreparedImage::prepare_from_greyscale(w, h, grey);
    let mut found: Vec<(i32, String)> = image.detect_grids().iter().filter_map(|grid| Some((grid.bounds[0].y, grid.decode().ok()?.1))).collect();
    found.sort();
    let texts: Vec<String> = found.into_iter().map(|(_, text)| text).collect();
    (!texts.is_empty()).then(|| texts.join("\n"))
}

/// One paragraph: a word divided at a line's end is put together.
fn joined(lines: &[String]) -> String {
    let mut all = String::new();
    for line in lines.iter().map(|line| line.trim()).filter(|line| !line.is_empty()) {
        let divided = all.ends_with('-') && all.chars().rev().nth(1).is_some_and(char::is_alphabetic) && line.starts_with(char::is_lowercase);
        if divided {
            all.pop();
        } else if !all.is_empty() {
            all.push(' ');
        }
        all.push_str(line);
    }
    all
}

/// The first web address in `found`.
fn link_in(found: &str) -> Option<String> {
    let word = found.split_whitespace().find(|word| word.starts_with("https://") || word.starts_with("http://"))?;
    Some(word.trim_end_matches(['.', ',', ')', ']', ';', '"']).to_string())
}

#[cfg(target_os = "windows")]
fn lines(shot: &Shot) -> Result<Vec<String>, String> {
    use windows::Graphics::Imaging::{BitmapPixelFormat, SoftwareBitmap};
    use windows::Media::Ocr::OcrEngine;
    use windows::Storage::Streams::DataWriter;
    let read = || -> windows::core::Result<Option<Vec<String>>> {
        let most = OcrEngine::MaxImageDimension()?;
        // Small text is read better when it is larger.
        let shot = if shot.width.max(shot.height) > most { shot.fitted(most) } else if shot.scale < 1.5 && shot.width.max(shot.height) * 2 <= most { shot.sized(shot.width * 2, shot.height * 2) } else { shot.clone() };
        let mut bgra = shot.rgba.clone();
        bgra.chunks_exact_mut(4).for_each(|p| p.swap(0, 2));
        let writer = DataWriter::new()?;
        writer.WriteBytes(&bgra)?;
        let bitmap = SoftwareBitmap::CreateCopyFromBuffer(&writer.DetachBuffer()?, BitmapPixelFormat::Bgra8, shot.width as i32, shot.height as i32)?;
        // Windows answers with nothing where no language for it is installed.
        let Ok(engine) = OcrEngine::TryCreateFromUserProfileLanguages() else { return Ok(None) };
        let result = engine.RecognizeAsync(&bitmap)?.join()?;
        result.Lines()?.into_iter().map(|line| line.Text().map(|text| text.to_string())).collect::<windows::core::Result<_>>().map(Some)
    };
    read().map_err(|e| e.message())?.ok_or_else(|| text("desktop.noTextLanguage"))
}

/// Tesseract, where the user installed it.
#[cfg(not(target_os = "windows"))]
fn lines(shot: &Shot) -> Result<Vec<String>, String> {
    use std::io::Write;
    use std::process::{Command, Stdio};
    let larger = if shot.scale < 1.5 && shot.width.max(shot.height) < 4000 { shot.sized(shot.width * 2, shot.height * 2) } else { shot.clone() };
    let mut child = Command::new("tesseract")
        // One block, read line by line: a table is not taken apart into columns.
        .args(["stdin", "stdout", "--psm", "6"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|_| text("desktop.notInstalled.ocr"))?;
    let picture = larger.png()?;
    child.stdin.take().ok_or("no input")?.write_all(&picture).map_err(|e| e.to_string())?;
    let output = child.wait_with_output().map_err(|e| e.to_string())?;
    let found = String::from_utf8_lossy(&output.stdout);
    Ok(found.lines().map(|line| line.trim().to_string()).filter(|line| !line.is_empty()).collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lines_become_one_paragraph() {
        let lines = ["A long para-", "graph goes", "", "on - and on"].map(String::from);
        assert_eq!(joined(&lines), "A long paragraph goes on - and on");
    }

    #[test]
    fn a_link_is_found_without_the_full_stop() {
        assert_eq!(link_in("See https://example.com/a. Then").as_deref(), Some("https://example.com/a"));
        assert_eq!(link_in("nothing here"), None);
    }

    #[test]
    fn a_plain_picture_has_no_codes() {
        assert_eq!(codes(&Shot { rgba: vec![255; 60 * 60 * 4], width: 60, height: 60, scale: 1.0 }), None);
    }
}
