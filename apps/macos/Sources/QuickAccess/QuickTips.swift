import Foundation

/// Something a card can do that nothing on it says.
enum QuickTip: String, CaseIterable {
    case drag, menu, preview, annotate, pin, hide, close, history

    /// Its words; the ones to notice are bold.
    var text: AttributedString {
        switch self {
        case .drag: AttributedString(localized: .quickTipDrag)
        case .menu: AttributedString(localized: .quickTipMenu)
        case .preview: AttributedString(localized: .quickTipPreview)
        case .annotate: AttributedString(localized: .quickTipAnnotate)
        case .pin: AttributedString(localized: .quickTipPin)
        case .hide: AttributedString(localized: .quickTipHide)
        case .close: AttributedString(localized: .quickTipClose)
        case .history: AttributedString(localized: .quickTipHistory)
        }
    }

    /// A recording can be neither annotated nor pinned.
    func applies(to media: MediaType) -> Bool { media == .image || (self != .annotate && self != .pin) }
}

/// Which tip comes with a capture: each once, some captures apart, so that
/// none is in the way.
@MainActor
final class QuickTips {
    static let shownKey = "quickTipsShown", waitKey = "quickTipsCapturesSinceLast"
    /// The first comes with the third capture, the next three later.
    static let captures = 3

    private let defaults: UserDefaults

    init(defaults: UserDefaults) { self.defaults = defaults }

    /// Counts a capture; the tip to show with it, which will not come again.
    func next(for media: MediaType) -> QuickTip? {
        let shown = defaults.stringArray(forKey: Self.shownKey) ?? []
        guard let tip = QuickTip.allCases.first(where: { !shown.contains($0.rawValue) && $0.applies(to: media) }) else { return nil }
        let count = defaults.integer(forKey: Self.waitKey) + 1
        guard count >= Self.captures else {
            defaults.set(count, forKey: Self.waitKey)
            return nil
        }
        defaults.set(0, forKey: Self.waitKey)
        defaults.set(shown + [tip.rawValue], forKey: Self.shownKey)
        return tip
    }
}
