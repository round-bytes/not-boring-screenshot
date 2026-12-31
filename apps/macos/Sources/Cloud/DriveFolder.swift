import Foundation

/// The folder in the user's Google Drive that uploads go into, known by its
/// name: the first upload makes it when Drive has none of ours called that.
enum DriveFolder {
    static let usual = "Openshot"
    /// How many of the user's own the list keeps.
    static let most = 10

    /// `name` on one line, without surrounding spaces; nil when nothing is left.
    static func cleaned(_ name: String) -> String? {
        let words = name.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return words.isEmpty ? nil : String(words.prefix(100))
    }
}

extension AppSettings {
    /// Every folder to choose from, the usual one first.
    var driveFolders: [String] { [DriveFolder.usual] + ownDriveFolders }

    /// Uploads go into the folder called `name` from now on. One that is in
    /// the list already, whatever its capitals, is that one. A blank name
    /// changes nothing.
    func useDriveFolder(_ name: String) {
        guard let name = DriveFolder.cleaned(name) else { return }
        if let known = driveFolders.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            setDriveFolder(known)
        } else {
            setDriveFolder(name, own: Array(([name] + ownDriveFolders).prefix(DriveFolder.most)))
        }
    }
}
