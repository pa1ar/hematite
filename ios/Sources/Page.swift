import SwiftUI

/// What one source line is. The page draws from this, and the cursor never changes it.
struct PageLine: Equatable {
    enum Kind: Equatable {
        case body, blank, heading(Int), bullet, number(String), task(Bool), quote, callout(String), fence, code, rule, table, front
        var isItem: Bool { switch self { case .bullet, .number, .task: true; default: false } }
        /// Lines that share a bar, a box or a grid.
        var isBlock: Bool { switch self { case .quote, .callout, .fence, .code, .table: true; default: false } }
        /// Their marks are drawn, so the cursor stays behind them.
        var drawsMarks: Bool { switch self { case .quote, .callout: true; default: isItem } }
    }
    var range: NSRange // with its line break
    var kind: Kind
    /// Length of what stands before the words: spaces, a dash, a box.
    var marks = 0
    var depth = 0
    /// Where it stands in its block.
    var first = true, last = true
    /// Continues the item above.
    var under: Kind?
    var spaced = false

    func looks(like other: PageLine) -> Bool {
        var other = other
        other.range = range
        return self == other
    }

    private static var item: Regex<(Substring, Substring, Substring?, Substring?, Substring?, Substring?)> { /([ \t]*)(?:([-*+]) \[([ xX])\] |([-*+]) |(\d{1,9}[.)]) )/ }
    private static let starts = Set("#>-*+0123456789|`~_".utf16)

    /// `live` leaves the properties to the card, so a divider on top is a divider.
    static func scan(_ text: NSString, live: Bool) -> [PageLine] { scan(text, live: live, known: [], change: 0..<text.length, grown: 0).lines }

    /// Reads only around a change, until the lines are the known ones again. Returns what was read anew.
    static func scan(_ text: NSString, live: Bool, known: [PageLine], change: Range<Int>, grown: Int) -> (lines: [PageLine], fresh: Range<Int>) {
        var out: [PageLine] = []
        var fence: String?, front = false, at = 0, old = known.count
        if live, !known.isEmpty {
            // One line earlier, because a table is known by its second line. Code is read from its first.
            var from = max(0, index(of: change.lowerBound, in: known) - 1)
            while from > 0, known[from].kind == .code || known[from].kind == .fence { from -= 1 }
            out = Array(known[..<from])
            if from > 0 { out[from - 1].last = true }
            at = from < known.count ? known[from].range.location : 0
            old = from
        }
        let start = out.count
        func add(_ line: PageLine, joins: Bool = false) {
            var line = line
            if joins, !out.isEmpty { out[out.count - 1].last = false; line.first = false }
            out.append(line)
        }
        while at < text.length {
            if live, fence == nil, at > change.upperBound, out.count > start {
                while old < known.count, known[old].range.location + grown < at { old += 1 }
                if old > 0, old < known.count, known[old].range.location + grown == at, let before = out.last {
                    var same = known[old - 1]
                    let ends = same.last
                    (same.last, same.range) = (before.last, before.range)
                    if same == before, before.kind != .code, before.kind != .fence || !before.first {
                        out[out.count - 1].last = ends
                        let fresh = max(0, start - 1)..<out.count
                        out += known[old...].map { var l = $0; l.range.location += grown; return l }
                        return (out, fresh)
                    }
                }
            }
            let range = text.lineRange(for: NSRange(location: at, length: 0))
            at = NSMaxRange(range)
            var i = range.location
            while i < at, [32, 9].contains(text.character(at: i)) { i += 1 }
            let space = i - range.location
            let head: unichar = i < at ? text.character(at: i) : 10
            let before = out.last
            if !live, out.isEmpty || front {
                let line = text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
                if out.isEmpty ? line == "---" : true {
                    front = out.isEmpty || line != "---"
                    add(.init(range: range, kind: .front))
                    continue
                }
            }
            if fence == nil, head == 10 || head == 13 { add(.init(range: range, kind: .blank)); continue }
            if fence == nil, !starts.contains(head) {
                add(plain(range, space, before), joins: before?.kind == .quote || isCallout(before))
                continue
            }
            let whole = text.substring(with: range).trimmingCharacters(in: .newlines)
            let line = whole.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                let closes = line.hasPrefix(open) && line.allSatisfy { $0 == open.first }
                if closes { fence = nil }
                add(.init(range: range, kind: closes ? .fence : .code), joins: true)
            } else if line.hasPrefix("```") || line.hasPrefix("~~~") {
                fence = String(line.prefix { $0 == line.first })
                add(.init(range: range, kind: .fence))
            } else if let m = line.prefixMatch(of: /(#{1,6}) +/) {
                add(.init(range: range, kind: .heading(m.1.count), marks: space + m.0.utf16.count, spaced: before != nil && before?.kind != .blank))
            } else if line.wholeMatch(of: /(-\s*){3,}|(\*\s*){3,}|(_\s*){3,}/) != nil {
                add(.init(range: range, kind: .rule))
            } else if let m = whole.prefixMatch(of: item) {
                let kind: Kind = m.3.map { .task($0 != " ") } ?? m.5.map { .number(String($0)) } ?? .bullet
                add(.init(range: range, kind: kind, marks: m.0.utf16.count, depth: depth(m.1)))
            } else if line.hasPrefix(">") {
                let marks = space + line.prefix { $0 == ">" || $0 == " " }.utf16.count
                if let m = line.wholeMatch(of: /[> ]+\[!([\w-]+)\].*/) { add(.init(range: range, kind: .callout(m.1.lowercased()), marks: marks)) }
                else if let before, before.kind == .quote || isCallout(before) { add(.init(range: range, kind: before.kind, marks: marks), joins: true) }
                else { add(.init(range: range, kind: .quote, marks: marks)) }
            } else if line.hasPrefix("|"), before?.kind == .table {
                add(.init(range: range, kind: .table), joins: true)
            } else if line.hasPrefix("|"), at < text.length,
                      text.substring(with: text.lineRange(for: NSRange(location: at, length: 0))).trimmingCharacters(in: .whitespacesAndNewlines).wholeMatch(of: /\|?[\s:|-]*-[\s:|-]*/) != nil {
                add(.init(range: range, kind: .table))
            } else { add(plain(range, space, before), joins: before?.kind == .quote || isCallout(before)) }
        }
        return (out, max(0, start - 1)..<out.count)
    }
    /// The line that holds a character.
    static func index(of character: Int, in lines: [PageLine]) -> Int {
        var (low, high) = (0, max(0, lines.count - 1))
        while low < high {
            let middle = (low + high + 1) / 2
            if lines[middle].range.location <= character { low = middle } else { high = middle - 1 }
        }
        return low
    }
    private static func isCallout(_ line: PageLine?) -> Bool { if case .callout = line?.kind { true } else { false } }
    private static func plain(_ range: NSRange, _ space: Int, _ before: PageLine?) -> PageLine {
        if let before, before.kind == .quote || isCallout(before) { return .init(range: range, kind: before.kind) }
        if let before, let item = before.kind.isItem ? before.kind : before.under { return .init(range: range, kind: .body, marks: space, depth: before.depth, under: item) }
        return .init(range: range, kind: .body)
    }
    static func depth(_ space: some StringProtocol) -> Int { space.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2 }
}

extension NSAttributedString.Key {
    static let room = NSAttributedString.Key("hematite.room")
    static let opens = NSAttributedString.Key("hematite.opens")
}

/// The exact height of a line, whatever fonts stand on it. Showing a mark cannot move the next line.
final class Room: NSObject {
    let top, height, bottom, ascender, descender: CGFloat
    init(_ font: UIFont, spacing: CGFloat, top: CGFloat = 0, bottom: CGFloat = 0, height: CGFloat? = nil) {
        (self.top, self.bottom) = (top, bottom)
        self.height = height ?? ceil(font.lineHeight + spacing)
        (ascender, descender) = (font.ascender, font.descender)
    }
    var baseline: CGFloat { ((height - ascender + descender) / 2 + ascender).rounded() }
}

/// Gives every line its room and draws what Markdown's marks stand for.
final class PageLayout: NSLayoutManager, NSLayoutManagerDelegate {
    weak var page: EditorView?
    /// For text that has no room yet, and for the empty line at the end.
    var plain = Room(.preferredFont(forTextStyle: .body), spacing: 6)

    override init() {
        super.init()
        delegate = self
        allowsNonContiguousLayout = false // guessed heights make a long page jump
    }
    required init?(coder: NSCoder) { nil }

    private func room(at index: Int) -> Room {
        guard let storage = textStorage, index < storage.length else { return plain }
        return storage.attribute(.room, at: index, effectiveRange: nil) as? Room ?? plain
    }
    private func startsLine(_ index: Int) -> Bool { index == 0 || (textStorage.map { ($0.string as NSString).character(at: index - 1) == 10 } ?? true) }

    func layoutManager(_ layout: NSLayoutManager, shouldSetLineFragmentRect rect: UnsafeMutablePointer<CGRect>, lineFragmentUsedRect used: UnsafeMutablePointer<CGRect>, baselineOffset: UnsafeMutablePointer<CGFloat>, in container: NSTextContainer, forGlyphRange glyphs: NSRange) -> Bool {
        let chars = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let room = room(at: chars.location), end = NSMaxRange(chars), length = textStorage?.length ?? 0
        let top = startsLine(chars.location) ? room.top : 0
        rect.pointee.size.height = top + room.height + (end >= length || startsLine(end) ? room.bottom : 0)
        used.pointee.origin.y = rect.pointee.origin.y
        used.pointee.size.height = rect.pointee.height
        baselineOffset.pointee = top + room.baseline
        return true
    }
    override func setExtraLineFragmentRect(_ rect: CGRect, usedRect used: CGRect, textContainer: NSTextContainer) {
        var (rect, used) = (rect, used)
        rect.size.height = plain.height
        used.size.height = plain.height
        super.setExtraLineFragmentRect(rect, usedRect: used, textContainer: textContainer)
    }
    /// Where the cursor stands. Hidden marks have no height to measure it by.
    func caret(at index: Int, near y: CGFloat) -> (y: CGFloat, height: CGFloat) {
        let length = textStorage?.length ?? 0
        if index >= length, startsLine(length) { return (extraLineFragmentRect.minY + plain.baseline - plain.ascender, plain.ascender - plain.descender) }
        let at = min(index, length - 1)
        var range = NSRange()
        var rect = lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: at), effectiveRange: &range)
        if at > 0, rect.minY > y, !startsLine(at) { rect = lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: at - 1), effectiveRange: &range) }
        let room = room(at: at)
        let top = startsLine(characterRange(forGlyphRange: range, actualGlyphRange: nil).location) ? room.top : 0
        return (rect.minY + top + room.baseline - room.ascender, room.ascender - room.descender)
    }
    /// From the top of the first line to the bottom of the last.
    func frame(of range: NSRange) -> CGRect {
        guard let length = textStorage?.length, length > 0, range.location < length else { return extraLineFragmentRect }
        let a = lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: range.location), effectiveRange: nil)
        let b = lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: max(range.location, min(NSMaxRange(range), length) - 1)), effectiveRange: nil)
        return CGRect(x: a.minX, y: a.minY, width: a.width, height: b.maxY - a.minY)
    }

    /// Inline code and highlights hug their words instead of filling the line.
    override func fillBackgroundRectArray(_ rects: UnsafePointer<CGRect>, count: Int, forCharacterRange chars: NSRange, color: UIColor) {
        color.setFill()
        let room = room(at: chars.location)
        for i in 0..<count where rects[i].width > 1 {
            var rect = rects[i]
            rect.origin.y += (rect.height - room.height > room.bottom ? room.top : 0) + 2
            rect.size.height = room.height - 4
            UIBezierPath(roundedRect: rect.insetBy(dx: -1, dy: 0), cornerRadius: 5).fill()
        }
    }

    override func drawBackground(forGlyphRange glyphs: NSRange, at origin: CGPoint) {
        nonisolated(unsafe) let layout = self
        MainActor.assumeIsolated { layout.drawMarks(glyphs, at: origin) } // UIKit draws on the main thread
        super.drawBackground(forGlyphRange: glyphs, at: origin)
    }
    @MainActor private func drawMarks(_ glyphs: NSRange, at origin: CGPoint) {
        if let page, page.live {
            let chars = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            var i = page.line(at: chars.location) ?? 0
            while i < page.lines.count, page.lines[i].range.location < NSMaxRange(chars) {
                let line = page.lines[i]
                if line.kind.isBlock {
                    let block = page.block(around: i)
                    let frame = frame(of: NSUnionRange(page.lines[block.lowerBound].range, page.lines[block.upperBound].range)).offsetBy(dx: origin.x, dy: origin.y)
                    draw(page.lines[block.lowerBound], block: frame)
                    i = block.upperBound + 1
                    continue
                }
                draw(line, in: frame(of: line.range).offsetBy(dx: origin.x, dy: origin.y), shown: page.touches(line))
                i += 1
            }
        }
    }
    @MainActor private func draw(_ line: PageLine, block: CGRect) {
        switch line.kind {
        case .quote:
            UIColor(.accent).setFill()
            UIBezierPath(roundedRect: CGRect(x: block.minX, y: block.minY + 2, width: 3, height: block.height - 4), cornerRadius: 1.5).fill()
        case .fence, .code:
            UIColor(.ground).setFill()
            UIBezierPath(roundedRect: block, cornerRadius: 10).fill()
        case .callout(let type):
            UIColor(.accent).withAlphaComponent(0.1).setFill()
            UIBezierPath(roundedRect: block, cornerRadius: 14).fill()
            let room = room(at: line.range.location)
            symbol(MarkdownView.callouts[type] ?? "pencil", .accent, .preferredFont(forTextStyle: .headline), center: CGPoint(x: block.minX + 24, y: block.minY + room.top + room.height / 2))
        default: break
        }
    }
    @MainActor private func draw(_ line: PageLine, in rect: CGRect, shown: Bool) {
        let room = room(at: line.range.location), body = UIFont.preferredFont(forTextStyle: .body)
        let x = rect.minX + CGFloat(line.depth) * PageStyle.step, middle = rect.minY + room.top + room.height / 2
        func label(_ text: String) {
            (text as NSString).draw(at: CGPoint(x: x, y: rect.minY + room.top + room.baseline - body.ascender), withAttributes: [.font: PageStyle.digits, .foregroundColor: UIColor(.muted)])
        }
        switch line.kind {
        case .bullet: label("•")
        case .number(let text): label(text)
        case .task(let done): symbol(done ? "checkmark.square.fill" : "square", done ? .accent : .muted, body, scale: .large, left: x, center: CGPoint(x: 0, y: middle))
        case .rule where !shown:
            UIColor(.rule).setFill()
            UIBezierPath(rect: CGRect(x: rect.minX, y: middle.rounded(), width: rect.width, height: 1)).fill()
        default: break
        }
    }
    @MainActor private func symbol(_ name: String, _ color: Color, _ font: UIFont, scale: UIImage.SymbolScale = .medium, left: CGFloat? = nil, center: CGPoint) {
        guard let image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(font: font, scale: scale))?.withTintColor(UIColor(color), renderingMode: .alwaysOriginal) else { return }
        image.draw(at: CGPoint(x: left ?? center.x - image.size.width / 2, y: center.y - image.size.height / 2))
    }
}

/// Fonts and distances of the page.
@MainActor enum PageStyle {
    nonisolated static let step: CGFloat = 20
    nonisolated static var digits: UIFont {
        let size = UIFont.preferredFont(forTextStyle: .body).pointSize
        return .monospacedDigitSystemFont(ofSize: size, weight: .regular)
    }
    static func heading(_ level: Int) -> UIFont {
        switch level {
        case 1: title
        case 2: bold(.preferredFont(forTextStyle: .title3))
        default: .preferredFont(forTextStyle: .headline)
        }
    }
    static var title: UIFont { UIFontMetrics(forTextStyle: .title1).scaledFont(for: UIFont(name: "Georgia-Bold", size: 30)!) }
    static func bold(_ font: UIFont) -> UIFont { with(font, .traitBold) }
    static func with(_ font: UIFont, _ trait: UIFontDescriptor.SymbolicTraits) -> UIFont {
        font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(trait)).map { UIFont(descriptor: $0, size: 0) } ?? font
    }
    static func indent(_ line: PageLine) -> CGFloat {
        let own: CGFloat = switch line.under ?? line.kind {
        case .bullet: 18
        case .number(let text): max(18, ceil((text as NSString).size(withAttributes: [.font: digits]).width) + 8)
        case .task: ceil(UIFont.preferredFont(forTextStyle: .body).pointSize * 1.9)
        case .quote: 16
        case .callout: line.first ? 42 : 14
        case .fence, .code: 12
        default: 0
        }
        return CGFloat(line.depth) * step + own
    }
    static func room(_ line: PageLine, _ font: UIFont) -> Room {
        switch line.kind {
        case .heading: Room(font, spacing: 6, top: line.spaced ? 10 : 0)
        case .bullet, .number: Room(font, spacing: 6, top: 4)
        case .task: Room(font, spacing: 6, top: 5, bottom: 5)
        case .callout: Room(font, spacing: 6, top: line.first ? 10 : 0, bottom: line.last ? 10 : 0)
        case .fence: Room(font, spacing: 4)
        default: Room(font, spacing: 6)
        }
    }

    enum Span { case bold, italic, strike, mark, code, wiki, web, url, tag, note }
    /// The first and last group are the marks around the words.
    static let spans: [(NSRegularExpression, Span)] = ([
        (#"(`)[^`\n]+(`)"#, .code),
        (#"(\*\*)[^*\n]+(\*\*)"#, .bold), (#"(?<![\w_])(__)[^_\n]+(__)(?![\w_])"#, .bold),
        (#"(?<!\*)(\*)[^*\s][^*\n]*(\*)(?!\*)"#, .italic), (#"(?<![\w_])(_)[^_\s][^_\n]*(_)(?![\w_])"#, .italic),
        (#"(~~)[^~\n]+(~~)"#, .strike), (#"(==)[^=\n]+(==)"#, .mark),
        (#"(\[\[(?:[^\[\]|\n]+\|)?)[^\[\]|\n]+(\]\])"#, .wiki), (#"(?<![\[!])(\[)(?!\^)[^\[\]\n]+(\]\([^()\n]+\))"#, .web),
        (#"(?<![\w(\[/])https?://[^\s<>()\[\]]+"#, .url), (#"(?<![\w#/\[(])#[\p{L}][\w/-]*"#, .tag), (#"(\[\^)[\w-]+(\])"#, .note),
    ] as [(String, Span)]).map { (try! NSRegularExpression(pattern: $0.0), $0.1) }
}
