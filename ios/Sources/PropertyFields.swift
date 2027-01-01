import Observation
import SwiftUI

/// Typing into the properties: which place has the keyboard, and what its text becomes.
@MainActor @Observable
final class PropertyFields {
    /// A name or a value. Without a name it is the new property, without a number the value itself or the next one of a list.
    enum Spot: Hashable { case name(String?), value(String, Int?) }
    struct Field: Equatable {
        let spot: Spot
        var text: String
        /// What is typed up to the cursor.
        var before: String
        var caret: CGRect = .zero
        /// What follows an open [[ at the cursor.
        var link: String? { PropertyFields.openLink(in: before) }
    }
    nonisolated static func openLink(in text: String) -> String? { text.firstMatch(of: /\[\[([^\[\]|#\n]*)$/).map { String($0.1) } }

    private(set) var field: Field?
    /// The place that gets the keyboard as soon as it is on screen.
    private(set) var wanted: Spot?
    private(set) var adding = false
    /// The date whose calendar is open.
    var calendar: String?
    /// What other notes use, most used names first.
    private(set) var known: [(name: String, kind: NoteProperty.Kind, values: [String])] = []
    /// A type chosen for a value that does not tell it.
    private var held: [String: NoteProperty.Kind] = [:]
    /// Made by “Add tag”. It goes again when nothing was added.
    @ObservationIgnored private var fleeting: String?
    @ObservationIgnored weak var input: InlineInput?
    @ObservationIgnored private unowned let document: Document
    @ObservationIgnored private let model: AppModel
    /// Changes run one after another.
    @ObservationIgnored private var work: Task<Void, Never>?

    init(_ document: Document, _ model: AppModel) { (self.document, self.model) = (document, model) }

    func active(_ spot: Spot) -> Bool { field?.spot == spot || wanted == spot }
    func active(name: String) -> Bool {
        switch field?.spot ?? wanted { case .name(name), .value(name, _): true; default: false }
    }
    func property(_ name: String) -> NoteProperty? { document.properties.first { $0.name.lowercased() == name.lowercased() } }
    func kind(_ p: NoteProperty) -> NoteProperty.Kind {
        if p.kind == .list { return .list }
        if let kind = held[p.name], p.values(as: kind) != nil, kind != .list { return kind }
        return p.values.isEmpty ? known.first { $0.name == p.name }?.kind ?? p.kind : p.kind
    }
    func hold(_ name: String, _ kind: NoteProperty.Kind) { held[name] = kind }

    /// Names, types and values of the other notes, for what is offered while typing.
    func learn() async {
        guard let all = try? await model.notebook.labels() else { return }
        var names: [String: (count: Int, kinds: [NoteProperty.Kind: Int], values: Set<String>)] = [:]
        for note in all {
            for p in note.properties {
                var one = names[p.name] ?? (0, [:], [])
                one.count += 1
                if p.list || !p.values.isEmpty { one.kinds[NoteProperty.kind(p.name, p.values, list: p.list), default: 0] += 1 }
                one.values.formUnion(p.values)
                names[p.name] = one
            }
            if !note.tags.isEmpty { names["tags", default: (0, [:], [])].values.formUnion(note.tags.map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }) }
        }
        for name in ["tags", "aliases"] where names[name] == nil { names[name] = (0, [:], []) }
        known = names.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.map { name, one in
            let kind = one.kinds.max { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }?.key
            return (name, kind ?? NoteProperty.kind(name, [], list: false), one.values.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        }
    }

    // The keyboard comes and goes

    func begin(_ spot: Spot) {
        guard document.loaded, !document.missing else { return }
        if model.prefs.source { model.prefs.source = false } // the card is not on a page of source
        if spot == .name(nil) { adding = true }
        if field?.spot != spot { wanted = spot }
        document.edit()
    }
    /// Goes to a property, and makes it first when the note has none of that name.
    func begin(adding name: String) {
        enqueue {
            if self.property(name) == nil {
                await self.document.set(.init(name: name, values: [], kind: NoteProperty.kind(name, [], list: false)))
                self.fleeting = name
            }
            if let p = self.property(name) { self.begin(.value(p.name, nil)) }
        }
    }
    func began(_ spot: Spot, in input: InlineInput) {
        guard document.editor != nil else { // VoiceOver's reader makes way for the page, which has the same field
            wanted = spot
            return document.edit()
        }
        self.input = input
        wanted = nil
        if spot != .name(nil) { adding = false }
        field = Field(spot: spot, text: input.text, before: input.before)
        document.panel = nil
        document.edit()
        Task { await learn() }
        DispatchQueue.main.async { self.document.editor?.layoutIfNeeded(); self.place(); self.document.editor?.glideToCaret() }
    }
    func typed() {
        guard field != nil, let input else { return }
        field?.text = input.text
        field?.before = input.before
        place()
    }
    /// Where the cursor is on the screen, for the menu beside it.
    func place() {
        guard let now = input?.caret, field != nil, field?.caret != now else { return }
        field?.caret = now
    }
    func ended(_ spot: Spot) {
        guard let last = field, last.spot == spot else { return }
        field = nil
        enqueue { await self.keep(last) }
    }
    /// Before the note is left.
    func settle() async {
        if let last = field { field = nil; enqueue { await self.keep(last) } }
        await work?.value
        wanted = nil
    }
    /// The app may be closed any moment. The keyboard stays.
    func flush() async {
        if let field, case .value(let name, nil) = field.spot, let p = property(name), kind(p) != .list, field.link == nil { enqueue { await self.keep(field) } }
        await work?.value
    }

    /// Return. In a name it goes on to the value, in a list to the next one, and otherwise it is done.
    func enter() {
        if let take = document.take { return take() }
        guard let now = field else { return }
        let text = now.text.trimmingCharacters(in: .whitespaces)
        switch now.spot {
        case .name where !text.isEmpty: choose(name: text)
        case .value(let name, .some): enqueue { await self.keep(now); self.begin(.value(name, nil)) }
        case .value(let name, nil) where !text.isEmpty && property(name).map(kind) == .list: choose(value: text)
        default: Task { await document.finish() }
        }
    }
    func choose(name: String) {
        input?.put(name) // it is let go of later, with the same name
        guard let now = field else { return }
        enqueue {
            await self.keep(now)
            guard let p = self.property(name) else { self.adding = false; return }
            switch self.kind(p) {
            case .date: await self.document.finish(); self.calendar = p.name
            case .check: await self.document.finish()
            default: self.begin(.value(p.name, nil))
            }
        }
    }
    func choose(value: String) {
        guard var now = field, case .value(let name, let i) = now.spot else { return }
        now.text = value
        let list = property(name).map(kind) == .list
        input?.put(list && i == nil ? "" : value)
        enqueue { await self.keep(now) }
        if i != nil { begin(.value(name, nil)) }
    }
    /// Puts a link in the place of the open [[ and what follows it.
    func choose(link name: String) {
        guard let field, let query = field.link else { return }
        let rest = field.text.dropFirst(field.before.count), made = field.before.dropLast(query.count + 2) + "[[\(name)]]"
        if rest.isEmpty, made.hasPrefix("[["), NoteProperty.link(String(made)) != nil { choose(value: String(made)) } else { input?.put(String(made + rest), caret: made.utf16.count) }
    }
    /// Backspace with nothing before it takes the last value of a list.
    func back() {
        guard case .value(let name, nil) = field?.spot, let p = property(name), kind(p) == .list, !p.values.isEmpty else { return }
        drop(name, p.values.count - 1)
    }

    // What a text becomes

    private func enqueue(_ next: @escaping @MainActor () async -> Void) {
        let last = work
        work = Task { await last?.value; await next() }
    }
    private func keep(_ now: Field) async {
        var text = now.text.trimmingCharacters(in: .whitespaces)
        switch now.spot {
        case .name(nil):
            if text.isEmpty { adding = false; return }
            if property(text) == nil {
                if known.isEmpty { await learn() }
                let kind = NoteProperty.isFixedList(text) ? .list : known.first { $0.name == text }?.kind ?? .text
                await document.set(.init(name: text, values: kind == .check ? ["false"] : [], kind: kind))
            }
            if field?.spot != .name(nil), wanted != .name(nil) { Task { if self.wanted == nil { self.adding = false } } } // a next field takes the keyboard first
        case .name(let old?):
            guard !text.isEmpty, text != old, let p = property(old) else { return }
            if text.lowercased() != old.lowercased(), property(text) != nil { model.problem = "This note already has “\(text)”."; return }
            if let kind = held[old] { held[text] = kind }
            await document.rename(p.name, to: text)
        case .value(let name, let i):
            guard let p = property(name) else { return }
            if let m = text.wholeMatch(of: /\[\[([^\[\]]*)\]?/) { text = m.1.isEmpty ? "" : "[[\(m.1)]]" } // left open
            if name.lowercased() == "tags" { text = String(text.drop { $0 == "#" }) }
            var values = p.values
            if kind(p) != .list { values = text.isEmpty ? [] : [text] }
            else if let i { if values.indices.contains(i) { if text.isEmpty { values.remove(at: i) } else { values[i] = text } } }
            else if !text.isEmpty, !values.contains(text) { values.append(text) }
            if values != p.values { await document.set(.init(name: p.name, values: values, kind: p.kind)) }
            if fleeting == p.name {
                if !values.isEmpty { fleeting = nil } else if !active(name: p.name) { fleeting = nil; await document.set(p, remove: true) }
            }
        }
    }
    func set(_ name: String, _ values: [String]) { enqueue { if let p = self.property(name) { await self.document.set(.init(name: p.name, values: values, kind: p.kind)) } } }
    func drop(_ name: String, _ i: Int) {
        enqueue {
            guard var p = self.property(name), p.values.indices.contains(i) else { return }
            p.values.remove(at: i)
            await self.document.set(p)
        }
    }
    func remove(_ name: String) {
        enqueue { if let p = self.property(name) { self.held[p.name] = nil; await self.document.set(p, remove: true) } }
    }
    func turn(_ old: NoteProperty, into kind: NoteProperty.Kind) {
        enqueue {
            guard let p = self.property(old.name), let values = p.values(as: kind) else { return }
            self.held[p.name] = kind
            if kind == .list || p.kind == .list { await self.document.reshape(.init(name: p.name, values: values, kind: kind)) }
            else if values != p.values { await self.document.set(.init(name: p.name, values: values, kind: kind)) }
        }
    }
}

/// One place to type in the card. It is the same view before and after the tap, so nothing moves.
struct InlineField: UIViewRepresentable {
    let spot: PropertyFields.Spot
    let fields: PropertyFields
    let value: String
    let label: String
    var prompt = ""
    var color = Color.ink
    /// Takes the whole width, or only what the text needs.
    var fills = true
    var number = false

    /// Width of an empty place.
    nonisolated static let slim: CGFloat = 8

    func makeUIView(context: Context) -> InlineInput {
        let v = InlineInput()
        v.delegate = context.coordinator
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return v
    }
    func updateUIView(_ v: InlineInput, context: Context) {
        context.coordinator.spot = spot
        if case .value(_, nil) = spot { context.coordinator.next = !fills } else { context.coordinator.next = false }
        v.fields = fields
        v.textColor = UIColor(color)
        v.tintColor = UIColor(.accent)
        v.prompt.text = prompt
        v.accessibilityLabel = label
        v.keyboardType = number ? .numbersAndPunctuation : .default
        v.returnKeyType = switch spot { case .name: .next; default: .default }
        if !v.isFirstResponder, v.text != value { v.put(value, tell: false) }
        if fields.wanted == spot { v.arrive() }
        _ = fields.field?.spot == spot ? fields.field?.text : nil // typing asks for a new size
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView v: InlineInput, context: Context) -> CGSize? {
        let most = proposal.width.map { $0.isFinite && $0 > 0 ? $0 : 200 } ?? 200
        v.center(in: Metrics.target)
        let fit = v.sizeThatFits(.init(width: most, height: .greatestFiniteMagnitude))
        let wish = v.text.isEmpty ? (v.prompt.text ?? "").isEmpty ? Self.slim : v.prompt.intrinsicContentSize.width + 4 : ceil(v.attributedText.size().width) + 4
        return .init(width: fills ? most : min(most, wish), height: max(Metrics.target, ceil(fit.height)))
    }
    func makeCoordinator() -> Coordinator { Coordinator(spot, fields) }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var spot: PropertyFields.Spot
        let fields: PropertyFields
        init(_ spot: PropertyFields.Spot, _ fields: PropertyFields) { (self.spot, self.fields) = (spot, fields) }
        func textViewDidBeginEditing(_ v: UITextView) { if let v = v as? InlineInput { fields.began(spot, in: v) } }
        func textViewDidEndEditing(_ v: UITextView) {
            fields.ended(spot)
            if next { (v as? InlineInput)?.put("", tell: false) } // it is an item of its own now
        }
        /// The empty place after the items of a list.
        var next = false
        func textViewDidChange(_ v: UITextView) { (v as? InlineInput)?.prompt.isHidden = !v.text.isEmpty; fields.typed() }
        func textViewDidChangeSelection(_ v: UITextView) { if v.isFirstResponder { fields.typed() } }
        func textView(_ v: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if text == "\n" { fields.enter(); return false }
            if case .value(let name, nil) = spot, name.lowercased() == "tags", [" ", ","].contains(text) { // no tag has one
                if !v.text.isEmpty { fields.enter() }
                return false
            }
            guard text.contains(where: \.isNewline) else { return true }
            v.insertText(text.split(whereSeparator: \.isNewline).joined(separator: " "))
            return false
        }
    }
}

final class InlineInput: UITextView {
    weak var fields: PropertyFields?
    let prompt = UILabel()

    init() {
        super.init(frame: .zero, textContainer: nil)
        font = .preferredFont(forTextStyle: .subheadline)
        adjustsFontForContentSizeCategory = true
        backgroundColor = .clear
        isScrollEnabled = false
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        autocorrectionType = .no
        autocapitalizationType = .none
        prompt.font = font
        prompt.adjustsFontForContentSizeCategory = true
        prompt.textColor = UIColor(.muted)
        prompt.isAccessibilityElement = false
        addSubview(prompt)
    }
    required init?(coder: NSCoder) { nil }

    /// One line stands in the middle of a row.
    func center(in height: CGFloat) {
        let top = max(4, ((height - (font?.lineHeight ?? 18)) / 2).rounded(.down))
        if textContainerInset.top != top { textContainerInset = .init(top: top, left: 0, bottom: top, right: 0) }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        prompt.frame = .init(x: 0, y: textContainerInset.top, width: max(bounds.width, prompt.intrinsicContentSize.width), height: font?.lineHeight ?? 18)
    }
    func put(_ new: String, caret: Int? = nil, tell: Bool = true) {
        text = new
        prompt.isHidden = !new.isEmpty
        if let caret { selectedRange = NSRange(location: caret, length: 0) }
        if tell { fields?.typed() }
    }
    var before: String { (text as NSString).substring(to: min(selectedRange.location, (text as NSString).length)) }
    /// On the screen.
    var caret: CGRect? {
        guard window != nil, let end = selectedTextRange?.end else { return nil }
        return convert(caretRect(for: end), to: nil)
    }
    private var waiting = false
    func arrive() {
        guard !waiting, !isFirstResponder else { return }
        waiting = true
        // A keyboard that moves in the middle of an update drops that update.
        DispatchQueue.main.async { [weak self] in
            self?.waiting = false
            if let self, window != nil { becomeFirstResponder() }
        }
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, !isFirstResponder { fields.map { f in if let c = delegate as? InlineField.Coordinator, f.wanted == c.spot { arrive() } } }
    }
    override func deleteBackward() {
        if text.isEmpty { fields?.back() } else { super.deleteBackward() }
    }
}

/// Above the keyboard while a property has it.
struct PropertyToolbar: View {
    let document: Document
    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    GlyphButton("Add property", "plus.circle", size: 48) { document.fields.begin(.name(nil)) }
                    if case .value = document.fields.field?.spot { GlyphButton("Link to a note", "link", size: 48) { document.fields.input?.insertText("[[") } }
                    GlyphButton("Go to the text", "text.insert", size: 48) { document.editor?.start(.body) }
                }
                .padding(.horizontal, 4)
                .glassEffect(.regular.interactive(), in: .capsule)
                Spacer()
                GlyphButton("Done", "xmark", size: 48) { Task { await document.finish() } }.glassEffect(.regular.interactive(), in: .circle)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }
}
