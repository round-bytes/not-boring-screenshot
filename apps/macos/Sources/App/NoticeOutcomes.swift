import AppKit

/// How something the person asked for ended, in a word, for any part of the
/// app to show: `notices.show(.success(…))`, `.failure(…)`, `.refused(…)`.
/// A notice is for what nothing else on screen tells: not for a capture
/// whose card is there to show it.
extension Notice {
    enum Outcome {
        case success, failure

        /// The colour of its symbol, here and in the settings.
        var tint: NSColor {
            switch self {
            case .success: .systemGreen
            case .failure: .systemRed
            }
        }
    }

    /// It is done.
    static func success(_ title: String, _ detail: String = "", action: Action? = nil) -> Notice {
        Notice(title: title, detail: detail, role: .done, action: action, seconds: action == nil ? brief : actionable, outcome: .success)
    }

    /// It was tried and went wrong; `detail` says why.
    static func failure(_ title: String, _ detail: String = "", action: Action? = nil) -> Notice {
        Notice(title: title, detail: detail, role: .failure, action: action, seconds: long, lines: 4, outcome: .failure)
    }

    /// It was not even tried: nothing to do it with, or something else has
    /// to end first.
    static func refused(_ title: String, _ detail: String = "") -> Notice {
        Notice(title: title, detail: detail, role: .failure)
    }
}

// MARK: What happens to a capture

extension Notice {
    /// What Copy came to (`CaptureActions.copy`).
    static func copy(worked: Bool) -> Notice {
        worked ? .success(String(localized: .noticeCopied))
            : .failure(String(localized: .noticeNotCopied), String(localized: .errorCaptureFileUnreadable))
    }

    /// Files that were written, with a button that shows them in the Finder;
    /// nil for none.
    static func saved(_ files: [URL], copied: Bool = false) -> Notice? {
        guard let first = files.first else { return nil }
        let reveal = Action(title: String(localized: .cardShowInFinder), name: String(localized: .cardShowInFinder)) {
            NSWorkspace.shared.activateFileViewerSelecting(files)
        }
        guard files.count == 1 else { return .success(String(localized: .noticeSavedMany(count: files.count)), action: reveal) }
        return .success(String(localized: copied ? .noticeSavedAndCopied : .noticeSaved), first.lastPathComponent, action: reveal)
    }

    /// Where a new capture went when nothing on screen shows it. `copied` is
    /// nil when it was not to be copied. Nil when there is nothing to tell.
    static func went(savedTo file: URL?, copied: Bool?) -> Notice? {
        if copied == false { return .copy(worked: false) }
        return saved([file].compactMap { $0 }, copied: copied == true) ?? copied.map(copy(worked:))
    }
}
