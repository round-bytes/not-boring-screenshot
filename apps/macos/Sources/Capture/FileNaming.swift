import CoreGraphics
import Foundation

/// Names for saved captures: `Screenshot yyyy-MM-dd at HH.mm.ss.png`, with
/// "@2x" before the extension for a Retina capture when that is on.
enum FileNaming {
    static func fileName(for date: Date, timeZone: TimeZone = .current, scale: CGFloat = 1,
                         retinaSuffix: Bool = false, format: ExportFormat = .png) -> String {
        let suffix = retinaSuffix && scale == 2 ? "@2x" : ""
        return "\(baseName(for: date, timeZone: timeZone))\(suffix).\(format.fileExtension)"
    }

    /// `Screenshot yyyy-MM-dd at HH.mm.ss`.
    static func baseName(for date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Screenshot \(formatter.string(from: date))"
    }

    /// `name` with its extension replaced by `format`'s.
    static func name(_ name: String, as format: ExportFormat) -> String {
        "\((name as NSString).deletingPathExtension).\(format.fileExtension)"
    }

    /// `folder/name`, or `folder/<base> 2.<ext>`, `… 3.<ext>` and so on when
    /// the name is taken.
    static func uniqueURL(in folder: URL, name: String, exists: (URL) -> Bool) -> URL {
        let first = folder.appendingPathComponent(name, isDirectory: false)
        guard exists(first) else { return first }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var n = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            let url = folder.appendingPathComponent(candidate, isDirectory: false)
            if !exists(url) { return url }
            n += 1
        }
    }
}
