import AppKit

/// The panel beside the area to record: what to do with it, then what to
/// record with the picture.
@MainActor
final class RecordBar: CapturePanel {
    let record = SymbolButton(title: "Record Video", role: .record, key: nil)
    let window = SymbolButton(title: "Window", role: .captureWindow, key: nil)
    let microphone = SymbolToggle(title: "Microphone", on: .microphone, off: .microphoneOff)
    /// Which microphone.
    let devices = MenuPill(name: "Choose a Microphone", glass: false)
    let computerAudio = SymbolToggle(title: "Computer Audio", on: .computerAudio, off: .computerAudioOff)

    init() {
        devices.shown = []
        devices.body.padding = ChromeDrawing.gap
        devices.body.worksWhileInactive = true
        devices.setFrameSize(CGSize(width: devices.naturalWidth, height: ChromeDrawing.pillHeight))
        super.init(content: SymbolRow([[record, window], [microphone, devices, computerAudio]]))
        // What Return does.
        record.isLit = true
    }
}
