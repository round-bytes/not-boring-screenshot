import Foundation

/// One thing that can happen to a capture once it is taken.
enum AfterCaptureAction: String, CaseIterable {
    case showOverlay, copy, save, upload, annotate, pin, openVideoEditor

    /// The After capture table's row titles, in table order.
    var title: String {
        switch self {
        case .showOverlay: return String(localized: .afterCaptureShowOverlay)
        case .copy: return String(localized: .afterCaptureCopy)
        case .save: return String(localized: .commonSaveShort)
        case .upload: return String(localized: .afterCaptureUpload)
        case .annotate: return String(localized: .afterCaptureAnnotate)
        case .pin: return String(localized: .commonPinToScreenSentence)
        case .openVideoEditor: return String(localized: .afterCaptureOpenVideoEditor)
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
    /// What the settings say, and this as well.
    case also(AfterCaptureAction)

    /// What a "Capture Area & …" shortcut does.
    static func shortcut(_ action: AfterCaptureAction, settings: AppSettings) -> CaptureDisposition {
        settings.ignoreAfterCaptureInActionShortcuts ? .only(action) : .also(action)
    }
}
