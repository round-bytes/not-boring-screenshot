import AppKit

/// A colour as the picker edits it: hue, saturation, brightness and
/// opacity, each from 0 to 1. The hue is kept while the colour is grey or
/// black, where the colour alone would forget it.
struct ColorValue: Equatable {
    var hue: CGFloat
    var saturation: CGFloat
    var brightness: CGFloat
    var alpha: CGFloat

    init(hue: CGFloat, saturation: CGFloat, brightness: CGFloat, alpha: CGFloat) {
        (self.hue, self.saturation, self.brightness, self.alpha) = (hue, saturation, brightness, alpha)
    }

    init(_ c: FfiColor) {
        let (r, g, b) = (CGFloat(c.r) / 255, CGFloat(c.g) / 255, CGFloat(c.b) / 255)
        let (high, low) = (max(r, g, b), min(r, g, b))
        let range = high - low
        var sixth: CGFloat = 0
        if range > 0 {
            if high == r {
                sixth = (g - b) / range
            } else if high == g {
                sixth = (b - r) / range + 2
            } else {
                sixth = (r - g) / range + 4
            }
        }
        self.init(hue: (sixth / 6 + 1).truncatingRemainder(dividingBy: 1), saturation: high > 0 ? range / high : 0,
                  brightness: high, alpha: CGFloat(c.a) / 255)
    }

    var ffi: FfiColor {
        let sixth = (hue.truncatingRemainder(dividingBy: 1)) * 6
        let chroma = brightness * saturation
        let x = chroma * (1 - abs(sixth.truncatingRemainder(dividingBy: 2) - 1))
        let (r, g, b): (CGFloat, CGFloat, CGFloat) = switch Int(sixth) {
        case 0: (chroma, x, 0)
        case 1: (x, chroma, 0)
        case 2: (0, chroma, x)
        case 3: (0, x, chroma)
        case 4: (x, 0, chroma)
        default: (chroma, 0, x)
        }
        let m = brightness - chroma
        func byte(_ v: CGFloat) -> UInt8 { UInt8((min(max(v, 0), 1) * 255).rounded()) }
        return FfiColor(r: byte(r + m), g: byte(g + m), b: byte(b + m), a: byte(alpha))
    }

    /// "#12AB34", with two more digits when the colour lets things through.
    static func hex(_ c: FfiColor) -> String {
        let opaque = String(format: "#%02X%02X%02X", c.r, c.g, c.b)
        return c.a == 255 ? opaque : opaque + String(format: "%02X", c.a)
    }

    /// Six or eight hex digits, with or without "#"; three stand for the
    /// same digit twice.
    static func color(hex text: String) -> FfiColor? {
        var digits = text.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        if digits.count == 6 { digits += "FF" }
        guard digits.count == 8, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { return nil }
        return FfiColor(r: UInt8(value >> 24), g: UInt8((value >> 16) & 0xFF), b: UInt8((value >> 8) & 0xFF), a: UInt8(value & 0xFF))
    }
}

/// Where the colours the user keeps are stored.
@MainActor
protocol FavoriteColorKeeping: AnyObject {
    /// Hex codes, oldest first.
    var favoriteColors: [String] { get set }
}

extension FavoriteColorKeeping {
    static var favoriteColorLimit: Int { 10 }

    var favorites: [FfiColor] {
        favoriteColors.prefix(Self.favoriteColorLimit).compactMap(ColorValue.color(hex:))
    }

    /// Keeps `color`, once; past the limit the oldest makes way.
    func addFavorite(_ color: FfiColor) {
        guard !favorites.contains(color) else { return }
        favoriteColors = (favorites + [color]).suffix(Self.favoriteColorLimit).map(ColorValue.hex)
    }

    func removeFavorite(_ color: FfiColor) {
        favoriteColors = favorites.filter { $0 != color }.map(ColorValue.hex)
    }
}

extension AppSettings: FavoriteColorKeeping {}

extension EditorPalette.Preset {
    /// A kept colour, named by its code.
    init(_ color: FfiColor) {
        self.init(name: ColorValue.hex(color), hex: UInt32(color.r) << 16 | UInt32(color.g) << 8 | UInt32(color.b), alpha: color.a)
    }
}
