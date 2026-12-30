import Foundation

/// The colour, stroke width, font size, arrow style and counter style last
/// used in an editor. Settings keep them as JSON (`editorStyleDefaults`) and
/// a new editor starts from them; a field that is nil leaves the editor's
/// own default.
struct EditorStyleDefaults: Equatable {
    var color: FfiColor?
    var strokeWidth: Float?
    var fontSize: Float?
    var arrowStyle: ArrowStyle?
    var counterStyle: CounterStyle?

    init(color: FfiColor?, strokeWidth: Float?, fontSize: Float?, arrowStyle: ArrowStyle?, counterStyle: CounterStyle?) {
        self.color = color
        self.strokeWidth = strokeWidth
        self.fontSize = fontSize
        self.arrowStyle = arrowStyle
        self.counterStyle = counterStyle
    }

    /// The five options of `style`.
    init(_ style: FfiStyle) {
        self.init(color: style.color, strokeWidth: style.strokeWidth, fontSize: style.fontSize,
                  arrowStyle: style.arrowStyle, counterStyle: style.counterStyle)
    }

    /// `style` with every option this holds.
    func applied(to style: FfiStyle) -> FfiStyle {
        var style = style
        if let color { style.color = color }
        if let strokeWidth { style.strokeWidth = strokeWidth }
        if let fontSize { style.fontSize = fontSize }
        if let arrowStyle { style.arrowStyle = arrowStyle }
        if let counterStyle { style.counterStyle = counterStyle }
        return style
    }

    // MARK: Stored form

    /// Longer stored data is not read at all.
    static let maxStoredBytes = 4096

    private static let arrowStyles: [String: ArrowStyle] = [
        "tapered": .tapered, "curved": .curved, "straight": .straight, "double": .double, "fancy": .fancy,
    ]
    private static let counterStyles: [String: CounterStyle] = [
        "numbers": .numbers, "upper_letters": .upperLetters, "lower_letters": .lowerLetters, "roman": .roman,
    ]

    /// `{"color":"#RRGGBBAA","strokeWidth":4,"fontSize":18,"arrowStyle":"tapered","counterStyle":"numbers"}`,
    /// nil fields left out.
    var json: Data {
        var object: [String: Any] = [:]
        if let c = color { object["color"] = String(format: "#%02X%02X%02X%02X", c.r, c.g, c.b, c.a) }
        if let strokeWidth { object["strokeWidth"] = Double(strokeWidth) }
        if let fontSize { object["fontSize"] = Double(fontSize) }
        if let arrowStyle { object["arrowStyle"] = Self.arrowStyles.first { $0.value == arrowStyle }?.key }
        if let counterStyle { object["counterStyle"] = Self.counterStyles.first { $0.value == counterStyle }?.key }
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    /// Reads the stored form. Nil for data that is too long, not JSON or not
    /// a JSON object. Each field is checked on its own and left out when it
    /// is not valid: a colour must be `#` and eight hex digits, a width or
    /// font size a finite number inside the editor's table (the editor then
    /// snaps it to an entry), a style one of the names above.
    static func decode(_ data: Data) -> EditorStyleDefaults? {
        guard data.count <= maxStoredBytes,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return EditorStyleDefaults(color: (object["color"] as? String).flatMap(color(hex:)),
                                   strokeWidth: number(object["strokeWidth"], in: strokeWidths()),
                                   fontSize: number(object["fontSize"], in: fontSizes()),
                                   arrowStyle: (object["arrowStyle"] as? String).flatMap { arrowStyles[$0] },
                                   counterStyle: (object["counterStyle"] as? String).flatMap { counterStyles[$0] })
    }

    private static func color(hex: String) -> FfiColor? {
        let digits = hex.utf8.dropFirst()
        guard hex.utf8.first == UInt8(ascii: "#"), digits.count == 8,
              digits.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
                  || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains($0)
                  || (UInt8(ascii: "A")...UInt8(ascii: "F")).contains($0) }),
              let value = UInt32(String(hex.dropFirst()), radix: 16) else { return nil }
        return FfiColor(r: UInt8(value >> 24), g: UInt8((value >> 16) & 0xFF), b: UInt8((value >> 8) & 0xFF),
                        a: UInt8(value & 0xFF))
    }

    /// A JSON number (not a boolean) that is finite and inside `table`'s range.
    private static func number(_ value: Any?, in table: [Float]) -> Float? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let low = table.min(), let high = table.max() else { return nil }
        let double = number.doubleValue
        guard double.isFinite, double >= Double(low), double <= Double(high) else { return nil }
        return Float(double)
    }
}
