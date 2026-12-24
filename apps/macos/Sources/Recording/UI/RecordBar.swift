import AppKit

/// The panel beside the area to record: what to do with it, then what to
/// record with the picture.
@MainActor
final class RecordBar: CapturePanel {
    let record = SymbolButton(title: "Record Video", role: .record, key: nil)
    let recordGIF = SymbolButton(title: "Record GIF", role: .recordGIF, key: nil)
    let window = SymbolButton(title: "Window", role: .captureWindow, key: nil)
    let microphone = SymbolToggle(title: "Microphone", on: .microphone, off: .microphoneOff)
    /// Which microphone.
    let devices = MenuPill(name: "Choose a Microphone", glass: false)
    let computerAudio = SymbolToggle(title: "Computer Audio", on: .computerAudio, off: .computerAudioOff)
    let camera = SymbolToggle(title: "Camera", on: .camera, off: .cameraOff)
    /// Which camera, and how large its picture is.
    let cameras = MenuPill(name: "Choose a Camera", glass: false)
    let cursor = SymbolToggle(title: "Cursor", on: .cursor, off: .cursorOff)
    let clicks = SymbolToggle(title: "Clicks", on: .clicks, off: .clicksOff)
    let keystrokes = SymbolToggle(title: "Keystrokes", on: .keystrokes, off: .keystrokesOff)

    init() {
        for menu in [devices, cameras] {
            menu.shown = []
            menu.body.padding = ChromeDrawing.gap
            menu.body.worksWhileInactive = true
            menu.setFrameSize(CGSize(width: menu.naturalWidth, height: ChromeDrawing.pillHeight))
        }
        super.init(content: SymbolRow([[record, recordGIF, window], [microphone, devices, computerAudio], [camera, cameras, cursor, clicks, keystrokes]]))
        // What Return does.
        record.isLit = true
    }
}
