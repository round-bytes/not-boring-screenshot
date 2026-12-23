import CoreGraphics
import Foundation

/// Names for saved captures: the name its template gives (`NameTemplate`),
/// `Screenshot yyyy-MM-dd at HH.mm.ss` (`Recording …`) unless changed, then "@2x" for a
/// Retina capture when that is on, and the extension.
enum FileNaming {
    static func fileName(for date: Date, timeZone: TimeZone = .current, scale: CGFloat = 1,
                         retinaSuffix: Bool = false, format: ExportFormat = .png) -> String {
        fileName(baseName(for: date, timeZone: timeZone), scale: scale, retinaSuffix: retinaSuffix, format: format)
    }

    static func fileName(_ base: String, scale: CGFloat, retinaSuffix: Bool, format: ExportFormat) -> String {
        fileName(base, scale: scale, retinaSuffix: retinaSuffix, fileExtension: format.fileExtension)
    }

    static func fileName(_ base: String, scale: CGFloat, retinaSuffix: Bool, fileExtension: String) -> String {
        "\(base)\(retinaSuffix && scale == 2 ? "@2x" : "").\(fileExtension)"
    }

    /// `Screenshot yyyy-MM-dd at HH.mm.ss`.
    static func baseName(for date: Date, timeZone: TimeZone = .current) -> String {
        NameTemplate.standard.name(date: date, kind: .area, counter: 1, timeZone: timeZone)
    }

    /// `name` with its extension replaced by `fileExtension`.
    static func name(_ name: String, as fileExtension: String) -> String {
        "\((name as NSString).deletingPathExtension).\(fileExtension)"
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
