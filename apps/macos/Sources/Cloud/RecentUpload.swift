import Foundation

/// A file that was uploaded, for the menu's list. Only what is needed to find
/// its link again.
struct RecentUpload: Codable, Equatable {
    let name: String
    let link: String

    /// How many the menu lists.
    static let most = 5

    /// `list`, newest first, with this one at its head.
    func added(to list: [RecentUpload]) -> [RecentUpload] {
        Array(([self] + list.filter { $0.link != link }).prefix(Self.most))
    }
}

/// How a screenshot is uploaded; recordings are uploaded as they are.
enum UploadQuality: String, CaseIterable {
    case original, optimized

    var title: String {
        switch self {
        case .original: String(localized: .settingsUploadQualityOriginal)
        case .optimized: String(localized: .settingsUploadQualityOptimized)
        }
    }

    /// Of the WebP an optimized screenshot becomes.
    static let optimizedQuality = 0.8
}
