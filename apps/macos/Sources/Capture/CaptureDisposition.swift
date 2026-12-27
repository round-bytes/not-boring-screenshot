import Foundation

/// One thing that can happen to a capture once it is taken.
enum AfterCaptureAction: String, CaseIterable {
    case showOverlay, copy, save, upload, annotate, pin, openVideoEditor

    /// The After capture table's row titles, in table order.
    var title: String {
        switch self {
        case .showOverlay: return "Show Quick Access Overlay"
        case .copy: return "Copy file to clipboard"
        case .save: return "Save"
        case .upload: return "Upload to Cloud & copy link"
        case .annotate: return "Open Annotate tool"
        case .pin: return "Pin to the screen"
        case .openVideoEditor: return "Open Video Editor"
        }
    }

    /// The rows the table shows: Upload only while uploads work.
    static func rows(isCloudAvailable: Bool) -> [AfterCaptureAction] {
        allCases.filter { $0 != .upload || isCloudAvailable }
    }

    /// The setting for screenshots; nil for what cannot be done with one.
    var setting: ReferenceWritableKeyPath<AppSettings, Bool>? {
        switch self {
        case .showOverlay: return \.showOverlayAfterCapture
        case .copy: return \.copyAfterCapture
        case .save: return \.saveAfterCapture
        case .upload: return \.uploadAfterCapture
        case .annotate: return \.annotateAfterCapture
        case .pin: return \.pinAfterCapture
        case .openVideoEditor: return nil
        }
    }

    /// The setting for recordings; nil for what cannot be done with one.
    var recordingSetting: ReferenceWritableKeyPath<AppSettings, Bool>? {
        switch self {
        case .showOverlay: return \.showOverlayAfterRecording
        case .copy: return \.copyAfterRecording
        case .save: return \.saveAfterRecording
        case .upload: return \.uploadAfterRecording
        case .openVideoEditor: return \.openVideoEditorAfterRecording
        case .annotate, .pin: return nil
        }
    }

    /// The rows checked for recordings. A stored Upload is ignored while uploads do not work.
    static func checkedForRecordings(in settings: AppSettings, isCloudAvailable: Bool) -> Set<AfterCaptureAction> {
        Set(rows(isCloudAvailable: isCloudAvailable).filter { $0.recordingSetting.map { settings[keyPath: $0] } ?? false })
    }

    /// The rows checked for screenshots. A stored Upload is ignored while uploads do not work.
    static func checked(in settings: AppSettings, isCloudAvailable: Bool) -> Set<AfterCaptureAction> {
        Set(rows(isCloudAvailable: isCloudAvailable).filter { $0.setting.map { settings[keyPath: $0] } ?? false })
    }
}

/// What to do with a capture: what the After capture settings say, or one
/// action alone (a "Capture Area & …" shortcut, or Control held: copy).
enum CaptureDisposition: Equatable {
    case settings
    case only(AfterCaptureAction)
}
