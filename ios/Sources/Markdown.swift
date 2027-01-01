import SwiftUI

/// Enough Markdown to read field notes: one block per line group, each task
/// knowing its source line so a tap edits the file.
struct MarkdownBlock: Identifiable, Equatable {
    enum Kind: Equatable {
        case heading(Int), paragraph, quote, code, rule, table, callout(String)
        case bullet(Int), number(Int, String), task(Int, Bool)
    }
    let id: Int // source line
    var kind: Kind
    var text: String

    static func parse(_ source: String) -> [MarkdownBlock] {
        var out: [MarkdownBlock] = []
        var fence: String?
        var open = false // whether the next plain line continues the last block
        let lines = source.replacing("\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var start = 0
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") { start = end + 1 }
        for i in start..<max(start, lines.count) {
            let line = lines[i]
            let text = line.trimmingCharacters(in: .whitespaces)
            if let f = fence {
                if text.hasPrefix(f), text.allSatisfy({ $0 == f.first }) { fence = nil; open = false }
                else { out[out.count - 1].text += (out[out.count - 1].text.isEmpty ? "" : "\n") + line }
                continue
            }
            if text.hasPrefix("```") || text.hasPrefix("~~~") {
                fence = String(text.prefix { $0 == text.first })
                out.append(.init(id: i, kind: .code, text: ""))
                continue
            }
            if text.isEmpty { open = false; continue }
            let depth = PageLine.depth(line.prefix { $0 == " " || $0 == "\t" })
            if let m = text.wholeMatch(of: /(#{1,6})\s+(.*)/) {
                out.append(.init(id: i, kind: .heading(m.1.count), text: String(m.2)))
                open = false
            } else if text.wholeMatch(of: /(-\s*){3,}|(\*\s*){3,}|(_\s*){3,}/) != nil {
                out.append(.init(id: i, kind: .rule, text: ""))
                open = false
            } else if let m = text.wholeMatch(of: /[-*+]\s+\[([ xX])\]\s*(.*)/) {
                out.append(.init(id: i, kind: .task(depth, m.1 != " "), text: String(m.2)))
                open = true
            } else if let m = text.wholeMatch(of: /[-*+]\s+(.*)/) {
                out.append(.init(id: i, kind: .bullet(depth), text: String(m.1)))
                open = true
            } else if let m = text.wholeMatch(of: /(\d{1,9}[.)])\s+(.*)/) {
                out.append(.init(id: i, kind: .number(depth, String(m.1)), text: String(m.2)))
                open = true
            } else if text.hasPrefix(">") {
                let quoted = text.drop { $0 == ">" || $0 == " " }
                let inside = switch out.last?.kind { case .quote, .callout: open; default: false }
                if inside { out[out.count - 1].text += "\n" + quoted }
                else if let m = quoted.wholeMatch(of: /\[!([\w-]+)\][+-]?\s*(.*)/) {
                    out.append(.init(id: i, kind: .callout(m.1.lowercased()), text: m.2.isEmpty ? m.1.capitalized : String(m.2)))
                }
                else { out.append(.init(id: i, kind: .quote, text: String(quoted))) }
                open = true
            } else if text.hasPrefix("|"), open, out.last?.kind == .table {
                out[out.count - 1].text += "\n" + text
            } else if text.hasPrefix("|"), i + 1 < lines.count, lines[i + 1].trimmingCharacters(in: .whitespaces).wholeMatch(of: /\|?[\s:|-]*-[\s:|-]*/) != nil {
                out.append(.init(id: i, kind: .table, text: text))
                open = true
            } else if open, !out.isEmpty, out.last?.kind != .table {
                out[out.count - 1].text += "\n" + text
            } else {
                out.append(.init(id: i, kind: .paragraph, text: text))
                open = true
            }
        }
        return out
    }

    /// Flips the box on one source line and leaves every other byte alone.
    static func toggleTask(in source: String, line: Int) -> String? {
        // By scalar: Swift reads \r\n as one character, which would skip lines.
        var lines = source.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }
        guard lines.indices.contains(line), let box = lines[line].firstRange(of: /\[[ xX]\]/) else { return nil }
        lines[line].replaceSubrange(box, with: lines[line][box] == "[ ]" ? "[x]" : "[ ]")
        var out = String.UnicodeScalarView()
        for (i, text) in lines.enumerated() {
            if i > 0 { out.append("\n") }
            out.append(contentsOf: text.unicodeScalars)
        }
        return String(out)
    }

    static let scheme = "hematite-note", tagScheme = "hematite-tag"

    /// Inline styling by Foundation. Wiki links become links the app resolves.
    static func inline(_ text: String) -> AttributedString {
        var source = ""
        // Odd pieces sit between backticks and stay literal.
        for (i, piece) in text.split(separator: "`", omittingEmptySubsequences: false).enumerated() {
            if i > 0 { source += "`" }
            if i % 2 == 1 { source += piece; continue }
            source += String(piece).replacing(/\[\[([^\[\]]+)\]\]/) { m -> String in
                let parts = m.1.split(separator: "|", maxSplits: 1).map(String.init)
                let shown = (parts.last ?? "").replacing("#", with: " › ")
                let target = (parts.first ?? "").addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
                return "[\(shown)](\(scheme):\(target))"
            }
            .replacing(/(^|\s)#([\p{L}][\p{L}\d_\/-]*)/) { m -> String in
                "\(m.1)[#\(m.2)](\(tagScheme):\(m.2.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""))"
            }
            .replacing(/\[\^([\w-]+)\](:?)/) { m -> String in m.2.isEmpty ? "⁽\(m.1)⁾" : "⁽\(m.1)⁾ " }
        }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        var out = (try? AttributedString(markdown: source, options: options)) ?? AttributedString(text)
        for run in out.runs {
            if run.link != nil { out[run.range].foregroundColor = .accent; if run.link?.scheme != tagScheme { out[run.range].underlineStyle = .single } }
            if run.inlinePresentationIntent?.contains(.code) == true { out[run.range].backgroundColor = .rule }
        }
        while let open = out.range(of: "=="), let close = out[open.upperBound...].range(of: "=="), open.upperBound < close.lowerBound {
            out[open.upperBound..<close.lowerBound].backgroundColor = .accent
            out[open.upperBound..<close.lowerBound].foregroundColor = .ground
            out.removeSubrange(close)
            out.removeSubrange(open)
        }
        return out
    }
}

struct MarkdownView: View {
    let blocks: [MarkdownBlock]
    let toggle: (Int) -> Void
    /// A tap on text, with its source line.
    var edit: (Int) -> Void = { _ in }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(blocks) { block in
                row(block)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                    .onTapGesture { edit(block.id) }
                    .padding(.top, block.id == blocks.first?.id ? 0 : space(before: block))
            }
        }
        .foregroundStyle(.ink)
        .tint(.accent)
    }

    private func space(before block: MarkdownBlock) -> CGFloat {
        switch block.kind {
        case .heading: 28
        case .bullet, .number: 8
        case .task: 0 // its 44 pt target already sets the rhythm
        default: 14
        }
    }
    @ViewBuilder private func row(_ block: MarkdownBlock) -> some View {
        let text = Text(MarkdownBlock.inline(block.text)).lineSpacing(5)
        switch block.kind {
        case .heading(let level):
            text.font(level == 1 ? .noteTitle : level == 2 ? .title3.bold() : .headline)
                .foregroundStyle(.heading)
                .accessibilityAddTraits(.isHeader)
        case .paragraph: text
        case .quote:
            text.italic().foregroundStyle(.quote)
                .padding(.leading, 16)
                .overlay(alignment: .leading) { Capsule().fill(.tint).frame(width: 3) }
        case .code:
            ScrollView(.horizontal) { Text(block.text).font(.callout.monospaced()).padding(12) }
                .scrollIndicators(.hidden)
                .background(.ground, in: .rect(cornerRadius: 10))
        case .callout(let type):
            let parts = block.text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            VStack(alignment: .leading, spacing: 6) {
                Label { Text(MarkdownBlock.inline(parts[0])) } icon: { Image(systemName: Self.callouts[type] ?? "pencil") }.font(.headline).foregroundStyle(.accent)
                if parts.count > 1, !parts[1].isEmpty { Text(MarkdownBlock.inline(parts[1])).lineSpacing(5) }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.accent.opacity(0.1), in: .rect(cornerRadius: 14))
        case .table: TableGrid(text: block.text)
        case .rule: Divider().overlay(.rule)
        case .bullet(let depth): item(depth) { Text("•").foregroundStyle(.muted) } text: { text }
        case .number(let depth, let label): item(depth) { Text(label).monospacedDigit().foregroundStyle(.muted) } text: { text }
        case .task(let depth, let done):
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Button { toggle(block.id) } label: {
                    Image(systemName: done ? "checkmark.square.fill" : "square")
                        .imageScale(.large)
                        .foregroundStyle(done ? AnyShapeStyle(.tint) : AnyShapeStyle(.muted))
                        .frame(width: Metrics.target, height: Metrics.target, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(MarkdownBlock.inline(block.text)))
                .accessibilityValue(done ? "Done" : "Not done")
                text.strikethrough(done, color: .muted).foregroundStyle(done ? .muted : .ink).padding(.leading, -10)
            }
            .padding(.leading, CGFloat(depth) * 20)
        }
    }
    static let callouts = ["tip": "lightbulb", "hint": "lightbulb", "info": "info.circle", "todo": "checkmark.circle", "warning": "exclamationmark.triangle", "caution": "exclamationmark.triangle", "danger": "bolt", "error": "bolt", "bug": "ladybug", "question": "questionmark.circle", "success": "checkmark", "quote": "text.quote", "example": "list.bullet", "abstract": "doc.text", "important": "flame"]
    private func item(_ depth: Int, @ViewBuilder mark: () -> some View, @ViewBuilder text: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) { mark(); text() }.padding(.leading, CGFloat(depth) * 20)
    }
}

struct TableGrid: View {
    let text: String
    var body: some View {
        let rows = text.split(separator: "\n").map { line in
            var line = line.replacing("\\|", with: "\u{1}")
            if line.hasPrefix("|") { line.removeFirst() }
            if line.hasSuffix("|") { line.removeLast() }
            return line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces).replacing("\u{1}", with: "|") }
        }
        let width = rows.first?.count ?? 0
        return ScrollView(.horizontal) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, cells in
                    if i == 1 { Divider().overlay(.rule) } else {
                        GridRow {
                            ForEach(0..<width, id: \.self) { c in
                                Text(MarkdownBlock.inline(c < cells.count ? cells[c] : "")).fontWeight(i == 0 ? .semibold : .regular).frame(maxWidth: 260, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
                            }
                        }
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
    }
}
