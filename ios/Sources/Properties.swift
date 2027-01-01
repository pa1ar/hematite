import SwiftUI

/// A line of the front matter.
struct NoteProperty: Identifiable, Equatable {
    enum Kind: String, CaseIterable { case text = "Text", list = "List", date = "Date", check = "Checkbox", number = "Number" }
    var id: String { name }
    let name: String
    var values: [String]
    var kind: Kind
    static func symbol(_ name: String, _ kind: Kind) -> String {
        if name.lowercased() == "tags" { return "tag" }
        return switch kind { case .text: "text.alignleft"; case .list: "list.bullet"; case .date: "calendar"; case .check: "checkmark.square"; case .number: "number" }
    }
    /// The form the Mac's property editor takes. A list goes as JSON, so a comma stays inside its item.
    var written: String {
        guard kind == .list else { return values.first ?? "" }
        return (try? JSONEncoder.plain.encode(values)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }
    static func isFixedList(_ name: String) -> Bool { ["tags", "aliases", "cssclasses"].contains(name.lowercased()) }
    static func kind(_ name: String, _ values: [String], list: Bool) -> Kind {
        if list || isFixedList(name) { return .list }
        let value = values.first ?? ""
        if Days.date(value) != nil { return .date }
        if ["true", "false"].contains(value.lowercased()) { return .check }
        return Double(value) != nil ? .number : .text
    }
    /// The note behind a value that is one link, and the words to show for it.
    static func link(_ text: String) -> (to: String, shown: String)? {
        text.wholeMatch(of: /\[\[([^\[\]|]+)(?:\|([^\[\]]+))?\]\]/).map { (String($0.1), String($0.2 ?? $0.1)) }
    }

    private static var key: Regex<(Substring, Substring, Substring?)> { /([^\s:#][^:]*):(?:\s+(.*)|\s*)/ }
    static func parse(_ source: String) -> [NoteProperty] {
        let lines = source.replacing("\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return [] }
        var out: [(name: String, values: [String], list: Bool)] = []
        for i in 1..<end {
            if let m = lines[i].wholeMatch(of: key) {
                let value = Substring((m.2 ?? "").trimmingCharacters(in: .whitespaces))
                if let items = flow(value) { out.append((String(m.1), items, true)) } else {
                    let word = scalar(value).text
                    out.append((String(m.1), word.isEmpty ? [] : [word], false))
                }
            } else if let m = lines[i].wholeMatch(of: /\s*-\s+(.*)/), !out.isEmpty {
                out[out.count - 1].values.append(scalar(m.1).text)
                out[out.count - 1].list = true
            }
        }
        return out.map { .init(name: $0.name, values: $0.values, kind: kind($0.name, $0.values, list: $0.list)) }
    }
    /// The items between brackets, or nil when the value is no list.
    private static func flow(_ value: Substring) -> [String]? {
        guard value.hasPrefix("["), !value.hasPrefix("[[") || value.hasPrefix("[[["), let end = value.lastIndex(of: "]") else { return nil }
        let after = value[value.index(after: end)...].drop { $0.isWhitespace }
        guard after.isEmpty || after.hasPrefix("#") else { return nil }
        var rest = value[value.index(after: value.startIndex)..<end].drop { $0.isWhitespace }, out: [String] = []
        while !rest.isEmpty {
            let item = scalar(rest, inList: true)
            out.append(item.text)
            rest = item.rest.drop { $0 != "," }.dropFirst().drop { $0.isWhitespace }
        }
        return out
    }
    /// One value with its quotes taken off, and what follows it.
    private static func scalar(_ value: Substring, inList: Bool = false) -> (text: String, rest: Substring) {
        let value = value.drop { $0.isWhitespace }
        if value.first == "\"" {
            var i = value.index(after: value.startIndex)
            while i < value.endIndex, value[i] != "\"" {
                if value[i] == "\\" { i = value.index(after: i) }
                if i < value.endIndex { i = value.index(after: i) }
            }
            if i < value.endIndex {
                let whole = value[...i]
                return ((try? JSONDecoder().decode(String.self, from: Data(whole.utf8))) ?? String(whole.dropFirst().dropLast()), value[value.index(after: i)...])
            }
        } else if let m = value.prefixMatch(of: /'((?:[^']|'')*)'/) { return (String(m.1).replacing("''", with: "'"), value[m.range.upperBound...]) }
        var end = inList ? value.firstIndex(of: ",") ?? value.endIndex : value.endIndex
        if let note = value[..<end].firstRange(of: /\s#/) { end = note.lowerBound }
        return (value[..<end].trimmingCharacters(in: .whitespaces), value[end...])
    }

    // The engine changes values. A new name or another shape takes over the same lines here.

    private static func lines(_ text: String) -> [String] { text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) } }
    private static func place(of name: String, in lines: [String]) -> Range<Int>? {
        let bare = { (i: Int) in lines[i].trimmingCharacters(in: .newlines) }
        guard lines.count > 1, bare(0) == "---", let end = lines.indices.dropFirst().first(where: { bare($0) == "---" }),
              let start = (1..<end).first(where: { bare($0).wholeMatch(of: key)?.1.lowercased() == name.lowercased() }) else { return nil }
        // Its list goes along. A comment or a gap stays.
        return start..<((start + 1..<end).first { bare($0).wholeMatch(of: /\s*-\s.*|\s+\S.*/) == nil } ?? end)
    }
    /// Puts `made`, a note with this one property, in the place of the property called `name`.
    static func replacing(_ name: String, with made: String, in text: String) -> String? {
        var all = lines(text)
        let new = lines(made)
        guard let at = place(of: name, in: all), let end = new.dropFirst().firstIndex(of: "---") else { return nil }
        let tail = all[at.lowerBound].hasSuffix("\r") ? "\r" : ""
        all.replaceSubrange(at, with: new[1..<end].map { $0 + tail })
        return all.joined(separator: "\n")
    }
    /// The same property under the name that `made` has. Its value keeps every byte.
    static func renaming(_ name: String, like made: String, in text: String) -> String? {
        var all = lines(text)
        let new = lines(made)
        guard new.count > 1, new[1].hasSuffix(": x"), let at = place(of: name, in: all)?.lowerBound, let colon = all[at].firstIndex(of: ":") else { return nil }
        all[at] = String(new[1].dropLast(3)) + all[at][colon...]
        return all.joined(separator: "\n")
    }
    /// What the values become in another shape, or nil when something would be lost.
    func values(as kind: Kind) -> [String]? {
        let now = values.filter { !$0.isEmpty }, one = now.count == 1 ? now[0] : ""
        switch kind {
        case .list: return now
        case .text: return now.isEmpty ? [] : [now.joined(separator: ", ")]
        case .date: return now.isEmpty || Days.date(one) != nil ? now : nil
        case .number: return now.isEmpty || Double(one) != nil ? now : nil
        case .check: return now.isEmpty ? ["false"] : ["true", "false"].contains(one.lowercased()) ? now : nil
        }
    }
}
private extension JSONEncoder {
    static let plain: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = .withoutEscapingSlashes
        return e
    }()
}

/// The properties of the open note, each one typed right where it stands. Empty while it has none.
struct PropertiesCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var size
    let document: Document
    @ScaledMetric(relativeTo: .subheadline) private var glyph: CGFloat = 26
    private var fields: PropertyFields { document.fields }
    private var narrow: Bool { size.isAccessibilitySize }

    var body: some View {
        if !document.properties.isEmpty || fields.adding {
            VStack(alignment: .leading, spacing: 10) {
                Text("Properties").font(.subheadline.weight(.medium)).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(document.properties) { p in
                        row(fields.active(name: p.name)) { name(p) } value: { value(p) }
                    }
                    if fields.adding {
                        let over = fields.wanted != nil && fields.wanted != .name(nil) // it keeps the keyboard until the next field has it
                        row(!over) { name(nil) } value: { Text("Empty").foregroundStyle(.muted).frame(minHeight: Metrics.target) }
                            .frame(height: over ? 0 : nil).clipped().opacity(over ? 0 : 1)
                    }
                    Button { fields.begin(.name(nil)) } label: {
                        Label("Add property", systemImage: "plus").foregroundStyle(.muted).frame(minHeight: Metrics.target).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 8)
                }
                .font(.subheadline)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.ink.opacity(0.06), in: .rect(cornerRadius: 22))
                .padding(.horizontal, -8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .task { await fields.learn() }
        }
    }
    private func row(_ active: Bool, @ViewBuilder name: () -> some View, @ViewBuilder value: () -> some View) -> some View {
        // Large type gets the whole width for each half.
        let split = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return split {
            name().frame(width: narrow ? nil : 140, alignment: .leading)
            value().padding(.leading, narrow ? 8 : 0).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.trailing, 8)
        .background { if active { RoundedRectangle(cornerRadius: 12).fill(.ink.opacity(0.05)).strokeBorder(.ink.opacity(0.22), lineWidth: 1.5) } }
    }
    private func name(_ p: NoteProperty?) -> some View {
        HStack(alignment: .top, spacing: 2) {
            if let p {
                Menu {
                    if !NoteProperty.isFixedList(p.name) {
                        Picker("Type", selection: Binding { fields.kind(p) } set: { fields.turn(p, into: $0) }) {
                            ForEach(NoteProperty.Kind.allCases.filter { $0 == fields.kind(p) || p.values(as: $0) != nil }, id: \.self) { Label($0.rawValue, systemImage: NoteProperty.symbol("", $0)).tag($0) }
                        }
                    }
                    Button("Remove property", systemImage: "trash", role: .destructive) { fields.remove(p.name) }
                } label: { icon(NoteProperty.symbol(p.name, fields.kind(p))) }
                    .tint(.ink)
                    .accessibilityLabel("Type of \(p.name)")
            } else { icon("text.alignleft") }
            InlineField(spot: .name(p?.name), fields: fields, value: p?.name ?? "", label: p.map { "Name of \($0.name)" } ?? "New property", prompt: p == nil ? "Name" : "", color: .muted)
        }
    }
    private func icon(_ symbol: String) -> some View { Image(systemName: symbol).foregroundStyle(.muted).frame(width: glyph, alignment: .leading).padding(.leading, 8).frame(height: Metrics.target).contentShape(.rect) }

    @ViewBuilder private func value(_ p: NoteProperty) -> some View {
        let first = p.values.first ?? ""
        switch fields.kind(p) {
        case .list:
            Flow(spacing: 10) {
                ForEach(Array(p.values.enumerated()), id: \.offset) { i, text in
                    if fields.active(.value(p.name, i)) { InlineField(spot: .value(p.name, i), fields: fields, value: text, label: text, fills: false) } else { chip(p, i, text) }
                }
                // It is always there, so a tap opens no new line.
                InlineField(spot: .value(p.name, nil), fields: fields, value: "", label: "Add to \(p.name)", prompt: p.values.isEmpty ? "Empty" : "", fills: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture { fields.begin(.value(p.name, nil)) }
        case .check:
            let on = first.lowercased() == "true"
            Button { fields.set(p.name, [on ? "false" : "true"]) } label: {
                Image(systemName: on ? "checkmark.square.fill" : "square").imageScale(.large).foregroundStyle(on ? Color.accent : .muted).frame(width: Metrics.target, height: Metrics.target, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(p.name)
            .accessibilityValue(on ? "On" : "Off")
        case .date: day(p, Days.date(first), rest: String(first.dropFirst(10)))
        case let kind:
            if let link = NoteProperty.link(first), !fields.active(.value(p.name, nil)) {
                HStack(spacing: 0) {
                    follow(link)
                    Color.clear.frame(height: Metrics.target).contentShape(.rect).onTapGesture { fields.begin(.value(p.name, nil)) }
                        .accessibilityLabel("Edit \(p.name)").accessibilityAddTraits(.isButton)
                }
            } else { InlineField(spot: .value(p.name, nil), fields: fields, value: first, label: p.name, prompt: "Empty", number: kind == .number) }
        }
    }
    private func day(_ p: NoteProperty, _ date: Date?, rest: String) -> some View {
        HStack(spacing: 4) {
            Button { fields.calendar = p.name } label: {
                Text(date.map { $0.formatted(date: .numeric, time: .omitted) } ?? "Empty").foregroundStyle(date == nil ? Color.muted : .ink).monospacedDigit().frame(minHeight: Metrics.target).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .popover(isPresented: Binding { fields.calendar == p.name } set: { if !$0, fields.calendar == p.name { fields.calendar = nil } }) {
                VStack(spacing: 0) {
                    DatePicker(p.name, selection: Binding { date ?? .now } set: { fields.set(p.name, [Days.day($0) + rest]); fields.calendar = nil }, displayedComponents: .date)
                        .datePickerStyle(.graphical).labelsHidden().frame(width: 300)
                    HStack {
                        if date != nil { Button("Clear") { fields.hold(p.name, .date); fields.set(p.name, []); fields.calendar = nil } }
                        Spacer()
                        Button("Today") { fields.set(p.name, [Days.day(.now) + rest]); fields.calendar = nil }
                    }
                    .frame(width: 290, height: Metrics.target)
                }
                .padding(12)
                .tint(.accent)
                .presentationCompactAdaptation(.popover)
            }
            if let date {
                Button { Task { await model.openDay(date) } } label: { Image(systemName: "link").foregroundStyle(.muted).frame(width: 36, height: Metrics.target).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open the daily note of this day")
            }
        }
    }
    private func chip(_ p: NoteProperty, _ i: Int, _ text: String) -> some View {
        let edit = { fields.begin(.value(p.name, i)) }
        return HStack(spacing: 2) {
            Group {
                if let link = NoteProperty.link(text) { follow(link) }
                else if p.name.lowercased() == "tags" {
                    Button { Task { await model.workspace.search("#" + text) } } label: { Text(text).foregroundStyle(.accent).frame(minHeight: Metrics.target) }.buttonStyle(.plain)
                } else { Button(action: edit) { Text(text).foregroundStyle(.ink).multilineTextAlignment(.leading).frame(minHeight: Metrics.target) }.buttonStyle(.plain) }
            }
            .contextMenu { Button("Edit", systemImage: "pencil", action: edit) }
            Button { fields.drop(p.name, i) } label: { Image(systemName: "xmark").font(.caption).foregroundStyle(.muted).frame(width: 30, height: Metrics.target).contentShape(.rect) }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(text)")
        }
    }
    private func follow(_ link: (to: String, shown: String)) -> some View {
        Button { Task { if let name = await document.follow(link.to) { await model.create(name) } } } label: {
            Text(link.shown).underline().foregroundStyle(.accent).multilineTextAlignment(.leading).frame(minHeight: Metrics.target).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Chips that wrap. Each one is as tall as a finger, so lines need no gap.
struct Flow: Layout {
    let spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(subviews, width: proposal.width ?? .infinity).size
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, at) in zip(subviews, place(subviews, width: b.width).points) { view.place(at: .init(x: b.minX + at.x, y: b.minY + at.y), proposal: .init(width: b.width, height: nil)) }
    }
    private func place(_ views: Subviews, width: CGFloat) -> (size: CGSize, points: [CGPoint]) {
        var (x, y, line, wide): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var points: [CGPoint] = []
        for v in views {
            let s = v.sizeThatFits(.init(width: width, height: nil))
            if x > 0, x + s.width > width {
                // An empty place squeezes in at the end, so a full line is not followed by a blank one.
                if s.width <= InlineField.slim { x = width - s.width } else { x = 0; y += line; line = 0 }
            }
            points.append(.init(x: x, y: y))
            x += s.width + spacing
            line = max(line, s.height)
            wide = max(wide, x - spacing)
        }
        return (.init(width: wide, height: y + line), points)
    }
}
