import AppKit

/// The panel beside the area to record: what to do with it, a symbol above
/// each name.
@MainActor
final class RecordBar: CapturePanel {
    let record = SymbolButton(title: "Record Video", role: .record, key: nil)
    let window = SymbolButton(title: "Window", role: .captureWindow, key: nil)

    init() {
        super.init(content: SymbolRow([[record, window]]))
        // What Return does.
        record.isLit = true
    }
}
