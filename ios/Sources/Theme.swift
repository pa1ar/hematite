import SwiftUI

/// The Mac's themes, from engine/theme.blood.
struct Palette {
    let name: String
    let paper, ground, rule, ink, muted, accent, heading, quote: UInt32
    /// A filled button and what stands on it.
    let fill, onFill: UInt32
    var light = false

    static let all: [Palette] = [
        .init(name: "blood", paper: 0x101011, ground: 0x0a0a0a, rule: 0x29292b, ink: 0xe3e1dd, muted: 0xa6a6aa, accent: 0xff4258, heading: 0xffffff, quote: 0xffddd4, fill: 0xdc1f3a, onFill: 0xffffff),
        .init(name: "graphite", paper: 0x1c1d20, ground: 0x16171a, rule: 0x303238, ink: 0xdedfe3, muted: 0xa3a6af, accent: 0xedbc81, heading: 0xf4f1ed, quote: 0xdedfe3, fill: 0xedbc81, onFill: 0x16171a),
        .init(name: "paper", paper: 0xfffcf6, ground: 0xf4f0e9, rule: 0xd8d2c7, ink: 0x322f2c, muted: 0x65615a, accent: 0x8f4319, heading: 0x221e19, quote: 0x322f2c, fill: 0x8f4319, onFill: 0xffffff, light: true),
        .init(name: "pine", paper: 0x13201e, ground: 0x0f1918, rule: 0x2b403c, ink: 0xd8e6e3, muted: 0x9cb6af, accent: 0x88dbc2, heading: 0xeff7ef, quote: 0xd8e6e3, fill: 0x88dbc2, onFill: 0x0f1918),
        .init(name: "ocean", paper: 0x161d2a, ground: 0x111724, rule: 0x2b354a, ink: 0xdae4f6, muted: 0xa2b3d2, accent: 0x99c5ff, heading: 0xf1f5ff, quote: 0xdae4f6, fill: 0x99c5ff, onFill: 0x111724),
    ]
    static func named(_ name: String) -> Palette { all.first { $0.name == name } ?? all[0] }
    /// Set on the main thread before the page is rebuilt in the new colors.
    nonisolated(unsafe) static var now = all[0]
}
extension Color {
    init(_ hex: UInt32) { self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
}
extension ShapeStyle where Self == Color {
    static var paper: Color { Color(Palette.now.paper) }
    static var ground: Color { Color(Palette.now.ground) }
    static var ink: Color { Color(Palette.now.ink) }
    static var muted: Color { Color(Palette.now.muted) }
    static var rule: Color { Color(Palette.now.rule) }
    static var quote: Color { Color(Palette.now.quote) }
    static var heading: Color { Color(Palette.now.heading) }
    static var accent: Color { Color(Palette.now.accent) }
    static var fill: Color { Color(Palette.now.fill) }
    static var onFill: Color { Color(Palette.now.onFill) }
}
enum Metrics {
    static let target: CGFloat = 44
    /// Buttons at the bottom, where the thumb is.
    static let thumb: CGFloat = 52
    static let margin: CGFloat = 16
    /// Room a page leaves for the floating buttons.
    static let header: CGFloat = 56
    static let bar: CGFloat = 80
}
extension Animation {
    /// A sidebar stepping aside.
    static let ease = Animation.smooth(duration: 0.38)
}
extension Font {
    /// The Mac's note titles are set in Georgia too.
    static let noteTitle = Font.custom("Georgia-Bold", size: 30, relativeTo: .title)
}
