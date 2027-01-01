import SwiftUI

/// UITextView, because SwiftUI's editor cannot turn off smart quotes and dashes.
/// Those silently rewrite Markdown. The title scrolls with the text and renames the file.
///
/// Reading and writing are this one view, so a tap on the text moves nothing.
struct SourceEditor: UIViewRepresentable {
    @Environment(AppModel.self) private var model
    @Environment(Stage.self) private var stage
    @Bindable var document: Document
    let rename: (String) async -> Bool
    let open: (URL) -> Void
    /// How far down the page a finger has moved it while reading.
    let scrolled: (CGFloat, Bool) -> Void

    func makeUIView(context: Context) -> EditorView {
        let source = model.prefs.source
        let v = EditorView(live: !source)
        v.delegate = context.coordinator
        v.rename = rename
        v.open = open
        v.toggle = { line in document.toggle(line + (source ? 0 : document.frontLines)) }
        v.began = { [weak v] in if let v { document.began(in: v); v.writing = document.editing } }
        v.spellCheckingType = model.prefs.spelling ? .default : .no
        if !source {
            v.card = UIHostingConfiguration { [weak v] in
                PropertiesCard(document: document).environment(model).environment(stage).onGeometryChange(for: CGSize.self, of: \.size) { _ in v?.setNeedsLayout() }
            }.margins(.all, 0).makeContentView()
        }
        v.inner = { [weak v] in document.fields.field != nil ? document.fields.input.flatMap { input in input.caret.flatMap { v?.convert($0, from: nil) } } : nil }
        v.laid = { if document.fields.field != nil { DispatchQueue.main.async { document.fields.place() } } }
        v.keys = { [weak v] in
            UIHostingConfiguration { EditorPanels(document: document) { id in model.run(id, from: stage) } back: { v?.deleteBackward() } enter: { v?.pressReturn() } }.margins(.all, 0).makeContentView()
        }
        v.accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Commands") { _ in stage.open(.commands); return true }]
        v.showsTitle = document.showsTitle
        v.title = Notebook.title(document.path)
        v.load(document.text)
        v.arrive = { v in
            if let place = document.place { v.contentOffset.y = place + v.textContainerInset.top }
            document.place = nil
            if let line = document.target { v.scroll(toLine: max(0, line - (source ? 0 : document.frontLines)), animated: false) }
            DispatchQueue.main.async { document.takeFocus() }
        }
        document.editor = v
        return v
    }
    func updateUIView(_ v: EditorView, context: Context) {
        v.showsTitle = document.showsTitle
        v.title = Notebook.title(document.path)
        v.writing = document.editing
        v.show(panel: document.panel != nil)
        if v.markedTextRange == nil { v.load(document.text) }
        if let line = document.target {
            let there = v.arrive != nil, at = line - (model.prefs.source ? 0 : document.frontLines)
            DispatchQueue.main.async {
                document.target = nil
                v.scroll(toLine: max(0, at), animated: !there)
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(document, stage, scrolled) }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        let document: Document
        let stage: Stage
        let scrolled: (CGFloat, Bool) -> Void
        init(_ document: Document, _ stage: Stage, _ scrolled: @escaping (CGFloat, Bool) -> Void) { (self.document, self.stage, self.scrolled) = (document, stage, scrolled) }
        func textViewDidBeginEditing(_ v: UITextView) { (v as? EditorView)?.began() }
        func textViewDidChange(_ v: UITextView) {
            document.text = v.text
            (v as? EditorView)?.didType()
            look(v)
        }
        func textViewDidChangeSelection(_ v: UITextView) {
            (v as? EditorView)?.followCaret()
            look(v)
        }
        /// A slash or [[ at the cursor, and the kind of line for the format panel.
        private func look(_ v: UITextView) {
            guard let v = v as? EditorView, v.markedTextRange == nil else { return }
            let found = v.isFirstResponder ? v.openLink() ?? v.slash() : nil
            if document.typed != found { document.typed = found }
            if found?.kind == .link, document.panel != nil { document.panel = nil } // a name needs the keyboard
            let level = v.level
            if document.level != level { document.level = level }
        }
        func scrollViewDidScroll(_ v: UIScrollView) {
            let y = v.contentOffset.y + v.adjustedContentInset.top
            if v.isTracking { stage.pull = max(0, -y) }
            if !document.editing { scrolled(y, v.isTracking) }
            if document.typed != nil, let v = v as? EditorView { look(v) }
            document.fields.place()
        }
        func scrollViewDidEndDragging(_ v: UIScrollView, willDecelerate: Bool) { stage.release() }
        func textView(_ v: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard let v = v as? EditorView else { return true }
            v.willType()
            if text.isEmpty, range.length == 1, v.dropMarks(endingAt: NSMaxRange(range)) { return false }
            guard text == "\n", range.length == 0 else { return true }
            if document.typed != nil, let take = document.take { take(); return false }
            return !v.continueList(at: range.location)
        }
    }
}

@MainActor
final class EditorView: UITextView {
    enum Style { case bold, italic, strike, highlight, code, plain, heading(Int), quote, bullet, number, task }

    var rename: (String) async -> Bool = { _ in true }
    var open: (URL) -> Void = { _ in }
    /// Ticks the task on a line of the text.
    var toggle: (Int) -> Void = { _ in }
    var began: () -> Void = {}
    var title = "" { didSet { if title != oldValue { titleView.text = title; setNeedsLayout() } } }
    var showsTitle = true { didSet { if showsTitle != oldValue { titleView.isHidden = !showsTitle; setNeedsLayout() } } }
    private let titleView = UITextView()
    /// Marks are hidden except where the cursor is.
    let live: Bool
    /// The properties, between the title and the text.
    var card: UIView? { didSet { if let card { addSubview(card) } } }
    /// Where a property is being typed, on this page.
    var inner: () -> CGRect? = { nil }
    /// The card may have moved the field.
    var laid: () -> Void = {}
    /// Builds the panels that replace the keyboard.
    var keys: () -> UIView = { UIView() }
    private static var keyboard: CGFloat = 320
    /// The toolbar is lower than the bar it replaces.
    var writing = false { didSet { if writing != oldValue { contentInset.bottom = writing ? Metrics.bar - 16 : Metrics.bar } } }
    private let page = PageLayout()
    private(set) var lines: [PageLine] = []

    init(live: Bool) {
        self.live = live
        let storage = NSTextStorage(), container = NSTextContainer(size: .init(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        storage.addLayoutManager(page)
        page.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        store = storage
        page.page = self
        font = Self.body
        textColor = UIColor(.ink)
        backgroundColor = .clear
        textContainerInset = .init(top: Metrics.header + 8, left: Metrics.margin + 4, bottom: 24, right: Metrics.margin + 4)
        contentInset.bottom = Metrics.bar
        verticalScrollIndicatorInsets = .init(top: Metrics.header, left: 0, bottom: Metrics.bar, right: 0)
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        keyboardDismissMode = .none // a pull often ends over the keyboard, and it asks for commands
        alwaysBounceVertical = true
        isFindInteractionEnabled = true
        accessibilityLabel = "Markdown source"
        addTitle()
        let tap = UITapGestureRecognizer(target: self, action: #selector(press))
        tap.delegate = spots
        addGestureRecognizer(tap)
        NotificationCenter.default.addObserver(self, selector: #selector(measure), name: UIResponder.keyboardDidShowNotification, object: nil)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (v: EditorView, _) in v.titleView.font = PageStyle.title; v.restyle(all: true) }
    }
    required init?(coder: NSCoder) { nil }
    /// The view does not keep the storage of its own container alive.
    private var store: NSTextStorage?

    /// A panel is as tall as the keyboard it replaces.
    @objc private func measure(_ note: Notification) {
        guard inputView == nil, let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect, frame.height > 240 else { return }
        Self.keyboard = frame.height
    }
    func show(panel: Bool) {
        guard panel != (inputView != nil) else { return }
        if panel {
            let host = UIInputView(frame: .init(x: 0, y: 0, width: bounds.width, height: Self.keyboard), inputViewStyle: .keyboard)
            let keys = keys()
            keys.frame = host.bounds
            keys.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            host.addSubview(keys)
            inputView = host
        } else { inputView = nil }
        reloadInputViews()
        if panel, !isFirstResponder { becomeFirstResponder() }
    }

    static var body: UIFont { .preferredFont(forTextStyle: .body) }

    // Title

    private func addTitle() {
        titleView.font = PageStyle.title
        titleView.textColor = UIColor(.heading)
        titleView.backgroundColor = .clear
        titleView.isScrollEnabled = false
        titleView.textContainerInset = .zero
        titleView.textContainer.lineFragmentPadding = 0
        titleView.returnKeyType = .next
        titleView.smartQuotesType = .no
        titleView.smartDashesType = .no
        titleView.accessibilityLabel = "Note name"
        titleView.delegate = titleKeeper
        addSubview(titleView)
    }
    private lazy var titleKeeper = TitleKeeper(self)
    private final class TitleKeeper: NSObject, UITextViewDelegate {
        weak var editor: EditorView?
        init(_ editor: EditorView) { self.editor = editor }
        func textView(_ v: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard text.contains(where: \.isNewline) else { return true }
            if text == "\n" { editor?.becomeFirstResponder() }
            return false
        }
        func textViewDidBeginEditing(_ v: UITextView) { editor?.began() }
        func textViewDidChange(_ v: UITextView) { editor?.setNeedsLayout() }
        func textViewDidEndEditing(_ v: UITextView) {
            guard let editor, let wanted = v.text else { return }
            Task { await editor.commitTitle(wanted) } // read now, the view may be refreshed before this runs
        }
    }
    /// Renames the file once the title is done. An unusable name goes back to the old one.
    func commitTitle(_ typed: String? = nil) async {
        let wanted = (typed ?? titleView.text ?? "").trimmingCharacters(in: .whitespaces)
        guard showsTitle, wanted != title else { return }
        let old = title
        title = wanted // a second call finds nothing to do
        if wanted.isEmpty { title = old } else if await !rename(wanted) { title = old }
    }
    /// Distance from the first line of the text, or nil at the top of the page.
    var place: CGFloat? { window != nil && contentOffset.y + adjustedContentInset.top > 8 ? contentOffset.y - textContainerInset.top : nil }
    /// Runs once, before the page is seen.
    var arrive: ((EditorView) -> Void)?
    private var size = CGSize.zero
    override func layoutSubviews() {
        let side = max(Metrics.margin + 4, (bounds.width - 660) / 2) // a wide screen keeps a readable line
        if textContainerInset.left != side { (textContainerInset.left, textContainerInset.right) = (side, side) }
        let width = bounds.width - 2 * side
        var top = Metrics.header + 8
        if showsTitle, width > 0 {
            let height = ceil(titleView.sizeThatFits(.init(width: width, height: .greatestFiniteMagnitude)).height)
            titleView.frame = .init(x: side, y: top, width: width, height: height)
            top += height + 20
        }
        if let card, width > 0 {
            let height = ceil(card.systemLayoutSizeFitting(.init(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height)
            card.frame = .init(x: side, y: top, width: width, height: height)
            if height > 1 { top += height + 20 }
        }
        if textContainerInset.top != top {
            // The card found its height, or a property came. What is being read below it stays.
            let (grown, scrolled) = (top - textContainerInset.top, place != nil)
            textContainerInset.top = top
            if scrolled { contentOffset.y += grown }
        }
        let (old, now) = (size, bounds.size)
        size = now
        if old.width != now.width, width > 0, lines.contains(where: { $0.kind == .table }) { restyle(all: true) }
        super.layoutSubviews()
        if let first = arrive, window != nil, width > 0 {
            arrive = nil
            page.ensureLayout(for: textContainer)
            first(self)
        }
        for (start, grid) in grids { grid.view.frame = page.frame(of: NSRange(location: start, length: 1)).offsetBy(dx: side, dy: top) }
        laid()
        if now.height < old.height, isFirstResponder || inner() != nil { // the keyboard is coming up, and the page goes along
            glideToCaret()
        }
    }
    func glideToCaret() {
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.35, delay: 0, options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]) { self.showCaret() }
    }
    /// The smallest move that brings the cursor between the buttons and the keyboard.
    func showCaret() {
        guard let caret = inner() ?? selectedTextRange.map({ caretRect(for: $0.end) }) else { return }
        let inset = adjustedContentInset
        let high = contentOffset.y + inset.top + Metrics.header, low = contentOffset.y + bounds.height - inset.bottom
        var y = contentOffset.y
        if caret.maxY + 8 > low { y += caret.maxY + 8 - low } else if caret.minY - 8 < high { y -= high - caret.minY + 8 }
        y = max(y, -inset.top)
        if abs(y - contentOffset.y) > 0.5 { contentOffset.y = y }
    }
    func scroll(toLine line: Int, animated: Bool) {
        layoutIfNeeded()
        guard lines.indices.contains(line) else { return }
        let end = max(-adjustedContentInset.top, contentSize.height + adjustedContentInset.bottom - bounds.height)
        let y = page.frame(of: lines[line].range).minY + textContainerInset.top - Metrics.header - 12 - adjustedContentInset.top
        setContentOffset(.init(x: 0, y: min(max(y, -adjustedContentInset.top), end)), animated: animated && !UIAccessibility.isReduceMotionEnabled)
    }
    /// The first line below the buttons, or nil at the top of the page.
    var topLine: Int? {
        guard contentOffset.y + adjustedContentInset.top > 8 else { return nil }
        let y = contentOffset.y + adjustedContentInset.top + Metrics.header + 12 - textContainerInset.top
        return y <= 0 ? nil : line(at: page.characterIndexForGlyph(at: page.glyphIndex(for: .init(x: 1, y: y), in: textContainer)))
    }
    /// In the coordinates of the page, which scrolls.
    func frame(ofLine i: Int) -> CGRect { page.frame(of: lines[i].range).offsetBy(dx: textContainerInset.left, dy: textContainerInset.top) }
    var caretLine: Int { line(at: selectedRange.location) ?? 0 }
    override func caretRect(for position: UITextPosition) -> CGRect {
        var rect = super.caretRect(for: position)
        let caret = page.caret(at: offset(from: beginningOfDocument, to: position), near: rect.midY - textContainerInset.top)
        rect.origin.y = caret.y + textContainerInset.top
        rect.size.height = caret.height
        return rect
    }
    func start(_ focus: Document.Focus) {
        layoutIfNeeded()
        switch focus {
        case .title where showsTitle:
            titleView.becomeFirstResponder()
            titleView.selectAll(nil)
            return
        case .title, .body: selectedRange = NSRange(location: text.split(whereSeparator: \.isNewline).count <= 1 ? textStorage.length : 0, length: 0)
        case .end: selectedRange = NSRange(location: textStorage.length, length: 0)
        case .line(let line):
            let range = lines.indices.contains(line) ? lines[line].range : NSRange(location: textStorage.length, length: 0)
            let words = string.substring(with: range).trimmingCharacters(in: .newlines)
            selectedRange = NSRange(location: range.location + (words as NSString).length, length: 0)
        }
        becomeFirstResponder()
        showCaret()
    }

    // Links and boxes answer a tap of their own. Any other tap places the cursor.

    private enum Spot { case link(URL), task(Int) }
    private func spot(at point: CGPoint) -> Spot? {
        let at = CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
        guard live, textStorage.length > 0, at.y >= 0, at.y < page.usedRect(for: textContainer).maxY else { return nil }
        let glyph = page.glyphIndex(for: at, in: textContainer), index = page.characterIndexForGlyph(at: glyph)
        guard let i = line(at: index) else { return nil }
        if case .task = lines[i].kind, at.x < PageStyle.indent(lines[i]) { return .task(i) }
        guard !isFirstResponder else { return nil } // while writing, a link is text
        guard let link = textStorage.attribute(.opens, at: index, effectiveRange: nil) as? URL,
              page.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).insetBy(dx: -6, dy: -6).contains(at) else { return nil }
        return .link(link)
    }
    private lazy var spots = Spots(self)
    private final class Spots: NSObject, UIGestureRecognizerDelegate {
        weak var editor: EditorView?
        init(_ editor: EditorView) { self.editor = editor }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let editor, !(touch.view.map { v in editor.covers.contains { v.isDescendant(of: $0) } } ?? false) else { return false }
            return editor.spot(at: touch.location(in: editor)) != nil
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { other is UITapGestureRecognizer || other is UILongPressGestureRecognizer }
    }
    private var covers: [UIView] { [titleView] + (card.map { [$0] } ?? []) + grids.values.map(\.view) }
    @objc private func press(_ tap: UITapGestureRecognizer) {
        switch spot(at: tap.location(in: self)) {
        case .link(let url): open(url)
        case .task(let i):
            guard isFirstResponder, case .task(let done) = lines[i].kind else { return toggle(i) }
            put(done ? " " : "x", over: NSRange(location: lines[i].range.location + lines[i].marks - 3, length: 1), select: selectedRange)
        case nil: break
        }
    }

    // Commands

    private var string: NSString { textStorage.string as NSString }
    private func put(_ new: String, over range: NSRange, select: NSRange) {
        if !isFirstResponder { becomeFirstResponder() } // the title may have been in use
        guard let from = position(from: beginningOfDocument, offset: range.location), let to = position(from: from, offset: range.length), let span = textRange(from: from, to: to) else { return }
        replace(span, withText: new)
        selectedRange = select
        delegate?.textViewDidChange?(self)
    }
    /// A slash after a space or at the start of a line, with what follows it.
    func slash() -> Document.Typed? {
        let at = selectedRange
        guard at.length == 0 else { return nil }
        let line = string.lineRange(for: NSRange(location: at.location, length: 0))
        let before = string.substring(with: NSRange(location: line.location, length: at.location - line.location))
        guard let m = before.firstMatch(of: /(?:^|\s)(\/(?:[^\s\/][^\/]{0,40})?)$/), let end = selectedTextRange?.end else { return nil }
        let length = (String(m.1) as NSString).length
        return .init(kind: .command, query: String(m.1.dropFirst()), range: NSRange(location: at.location - length, length: length), caret: convert(caretRect(for: end), to: nil))
    }
    /// An open [[ with what follows it up to the cursor.
    func openLink() -> Document.Typed? {
        let at = selectedRange
        guard at.length == 0, let i = line(at: at.location), ![.code, .fence, .front].contains(lines[i].kind), let end = selectedTextRange?.end else { return nil }
        let line = string.lineRange(for: NSRange(location: at.location, length: 0))
        guard let query = PropertyFields.openLink(in: string.substring(with: NSRange(location: line.location, length: at.location - line.location))) else { shown = nil; return nil }
        let length = (query as NSString).length + 2
        // The cursor passes through a link that is already there.
        if string.substring(with: NSRange(location: at.location, length: NSMaxRange(line) - at.location)).prefixMatch(of: /[^\[\]\n]*\]\]/) != nil { return nil }
        return .init(kind: .link, query: query, range: NSRange(location: at.location - length, length: length), caret: convert(caretRect(for: end), to: nil))
    }
    /// Words that were selected stay as the text of the link.
    private var shown: String?
    func beginLink() {
        let range = selectedRange, words = string.substring(with: range)
        shown = words.isEmpty ? nil : words
        let text = "[[" + words
        put(text, over: range, select: NSRange(location: range.location + (text as NSString).length, length: 0))
    }
    func finishLink(_ name: String, over range: NSRange) {
        let link = shown.map { $0 == name ? "[[\(name)]]" : "[[\(name)|\($0)]]" } ?? "[[\(name)]]"
        shown = nil
        put(link, over: range, select: NSRange(location: range.location + (link as NSString).length, length: 0))
    }
    func erase(_ range: NSRange) { put("", over: range, select: NSRange(location: range.location, length: 0)) }
    var level: Int {
        let line = string.substring(with: string.lineRange(for: NSRange(location: selectedRange.location, length: 0)))
        return line.prefixMatch(of: #/(\#{1,6})\s/#)?.1.count ?? 0
    }
    func pressReturn() {
        if delegate?.textView?(self, shouldChangeTextIn: selectedRange, replacementText: "\n") ?? true { insertText("\n") }
    }
    /// Puts a block on lines of its own.
    func insertBlock(_ block: String, caret: Int, select: Int = 0) {
        let line = selectedLines(), empty = string.substring(with: line).trimmingCharacters(in: .whitespaces).isEmpty
        let lead = empty ? "" : "\n\n"
        let at = empty ? line : NSRange(location: NSMaxRange(line), length: 0)
        let rest = NSMaxRange(at) < string.length ? "" : "\n"
        put(lead + block + rest, over: at, select: NSRange(location: at.location + (lead as NSString).length + caret, length: select))
    }
    func insertWebLink() {
        let range = selectedRange, shown = string.substring(with: range)
        let text = "[\(shown)](https://)"
        put(text, over: range, select: NSRange(location: range.location + (shown.isEmpty ? 1 : (text as NSString).length - 1), length: 0))
    }
    func insertFootnote() {
        let used = text.matches(of: /\[\^(\d+)\]/).compactMap { Int($0.1) }
        let mark = "[^\((used.max() ?? 0) + 1)]"
        let at = selectedRange.location + selectedRange.length, all = string
        let rest = all.substring(from: at)
        let tail = mark + rest + (rest.hasSuffix("\n") || (rest.isEmpty && all.hasSuffix("\n")) ? "\n" : "\n\n") + mark + ": "
        put(tail, over: NSRange(location: at, length: all.length - at), select: NSRange(location: at + (tail as NSString).length, length: 0))
        scrollRangeToVisible(selectedRange)
    }
    func selectLine() { selectedRange = selectedLines() }
    func deleteLine() {
        let range = string.lineRange(for: selectedRange)
        put("", over: range, select: NSRange(location: range.location, length: 0))
    }
    func moveLine(_ by: Int) {
        let here = string.lineRange(for: selectedRange), caret = selectedRange
        let next = by < 0 ? here.location - 1 : NSMaxRange(here)
        guard next >= 0, next < string.length else { return }
        let other = string.lineRange(for: NSRange(location: next, length: 0))
        let bare = { (r: NSRange) in self.string.substring(with: r).trimmingCharacters(in: .newlines) }
        let both = NSUnionRange(here, other)
        let end = string.substring(with: both).hasSuffix("\n") ? "\n" : ""
        let moved = by < 0 ? bare(here) + "\n" + bare(other) + end : bare(other) + "\n" + bare(here) + end
        let shift = by < 0 ? -other.length : (bare(other) as NSString).length + 1
        put(moved, over: both, select: NSRange(location: caret.location + shift, length: min(caret.length, (bare(here) as NSString).length)))
    }
    func step(_ way: UITextLayoutDirection) {
        guard let from = selectedTextRange, let to = position(from: way == .left || way == .up ? from.start : from.end, in: way, offset: 1) else { return }
        selectedTextRange = textRange(from: to, to: to)
        scrollRangeToVisible(selectedRange)
    }
    func apply(_ style: Style) {
        switch style {
        case .bold: wrap("**")
        case .italic: wrap("*")
        case .strike: wrap("~~")
        case .highlight: wrap("==")
        case .code: wrap("`")
        case .plain: prefix("")
        case .heading(let n): prefix(String(repeating: "#", count: n) + " ")
        case .quote: prefix("> ")
        case .bullet: prefix("- ")
        case .number: prefix("1. ")
        case .task: prefix("- [ ] ")
        }
    }
    private func wrap(_ mark: String) {
        let range = selectedRange, n = (mark as NSString).length, all = string
        let outer = NSRange(location: range.location - n, length: range.length + 2 * n)
        if outer.location >= 0, NSMaxRange(outer) <= all.length {
            let around = all.substring(with: outer)
            if around.hasPrefix(mark), around.hasSuffix(mark), around.count >= 2 * mark.count {
                return put(all.substring(with: range), over: outer, select: NSRange(location: outer.location, length: range.length))
            }
        }
        put(mark + all.substring(with: range) + mark, over: range, select: NSRange(location: range.location + n, length: range.length))
    }
    private static let marker = /^([ \t]*)(#{1,6} |> |[-*+] \[[ xX]\] |[-*+] |\d{1,9}[.)] )?/
    /// The selected lines, without the final line break.
    private func selectedLines() -> NSRange {
        var range = string.lineRange(for: selectedRange)
        while range.length > 0, [10, 13].contains(string.character(at: NSMaxRange(range) - 1)) { range.length -= 1 }
        return range
    }
    private func edit(_ change: (String) -> String) {
        let range = selectedLines(), at = selectedRange
        let old = string.substring(with: range)
        let new = old.components(separatedBy: "\n").map(change).joined(separator: "\n")
        let grown = (new as NSString).length - range.length
        let select = at.length > 0 ? NSRange(location: range.location, length: (new as NSString).length)
            : NSRange(location: max(range.location, at.location + grown), length: 0)
        put(new, over: range, select: select)
    }
    /// Sets the kind of line. The same command again makes it plain.
    private func prefix(_ mark: String) {
        edit { line in
            guard let m = line.prefixMatch(of: Self.marker) else { return line }
            let old = m.2.map(String.init) ?? ""
            return m.1 + (old == mark ? "" : mark) + line.dropFirst(m.0.count)
        }
    }
    func indent(_ deeper: Bool) {
        edit { line in
            if deeper { return "\t" + line }
            return line.hasPrefix("\t") ? String(line.dropFirst()) : String(line.dropFirst(min(4, line.prefix { $0 == " " }.count)))
        }
    }
    /// Return in a list starts the next item, or ends the list on an empty one.
    func continueList(at location: Int) -> Bool {
        let line = string.lineRange(for: NSRange(location: location, length: 0))
        let before = string.substring(with: NSRange(location: line.location, length: location - line.location))
        guard let m = before.prefixMatch(of: Self.marker), let mark = m.2, !mark.hasPrefix("#") else { return false }
        if m.0.count == before.count {
            put("", over: NSRange(location: line.location, length: location - line.location), select: NSRange(location: line.location, length: 0))
            return true
        }
        var next = String(mark)
        if let n = Int(mark.prefix { $0.isNumber }) { next = "\(n + 1)" + mark.drop { $0.isNumber } }
        else if mark.contains("[") { next = mark.prefix(1) + " [ ] " }
        let text = "\n" + m.1 + next
        put(text, over: NSRange(location: location, length: 0), select: NSRange(location: location + (text as NSString).length, length: 0))
        return true
    }

    /// Backspace behind a drawn mark takes the whole mark.
    func dropMarks(endingAt end: Int) -> Bool {
        guard live, let i = line(at: end), lines[i].kind.drawsMarks, lines[i].marks > 0, lines[i].range.location + lines[i].marks == end else { return false }
        put("", over: NSRange(location: lines[i].range.location, length: lines[i].marks), select: NSRange(location: lines[i].range.location, length: 0))
        return true
    }

    // Styling. The text itself never changes, and neither does a line's height when the cursor comes or goes.

    func line(at index: Int) -> Int? { lines.isEmpty ? nil : PageLine.index(of: index, in: lines) }
    func block(around i: Int) -> ClosedRange<Int> {
        var (a, b) = (i, i)
        while !lines[a].first, a > 0 { a -= 1 }
        while !lines[b].last, b < lines.count - 1 { b += 1 }
        return a...b
    }
    /// Where the marks show. A selection keeps the place it started from, so text does not move under the finger.
    private var caret: Int?
    private func touches(_ range: NSRange) -> Bool { caret.map { $0 >= range.location && $0 <= NSMaxRange(range) } ?? false }
    func touches(_ line: PageLine) -> Bool {
        guard let caret else { return false }
        return caret >= line.range.location && (caret < NSMaxRange(line.range) || (caret == NSMaxRange(line.range) && caret == textStorage.length && !string.hasSuffix("\n")))
    }
    /// What was styled last, to find what changed since.
    private var styled: [unichar] = []

    private static func units(_ text: NSString) -> [unichar] {
        var all = [unichar](repeating: 0, count: text.length)
        text.getCharacters(&all, range: NSRange(location: 0, length: text.length))
        return all
    }
    private static func common(_ a: [unichar], _ b: [unichar]) -> (head: Int, tail: Int) {
        let most = min(a.count, b.count)
        var head = 0, tail = 0
        while head < most, a[head] == b[head] { head += 1 }
        while tail < most - head, a[a.count - 1 - tail] == b[b.count - 1 - tail] { tail += 1 }
        return (head, tail)
    }

    /// Takes over the text of the file. Only the part that differs is replaced, and the page stays where it is.
    func load(_ new: String) {
        guard text != new else { return }
        let old = Self.units(string), next = Self.units(new as NSString), same = Self.common(old, next)
        let range = NSRange(location: same.head, length: old.count - same.head - same.tail)
        let with = (new as NSString).substring(with: NSRange(location: same.head, length: next.count - same.head - same.tail))
        let (at, grown) = (selectedRange, next.count - old.count)
        // The text under the buttons stays there when a sync adds lines above it.
        let held = window == nil ? nil : topLine.map { (lines[$0].range.location, page.frame(of: lines[$0].range).minY) }
        still {
            busy = true
            textStorage.replaceCharacters(in: range, with: with)
            undoManager?.removeAllActions()
            let moved = at.location >= NSMaxRange(range) ? at.location + grown : min(at.location, same.head)
            if window != nil { selectedRange = NSRange(location: min(max(0, moved), next.count), length: 0) }
            busy = false
            restyle()
        }
        if let (place, y) = held {
            let now = place >= NSMaxRange(range) ? place + grown : place
            if let i = line(at: now) { contentOffset.y += page.frame(of: lines[i].range).minY - y }
        }
    }
    /// Styles what changed since the last time, and every line that reads differently because of it.
    func restyle(all: Bool = false) {
        guard markedTextRange == nil else { return }
        if all { page.plain = Room(Self.body, spacing: 6) }
        if isFirstResponder, selectedRange.length == 0 { caret = selectedRange.location }
        let text = Self.units(string), same = Self.common(styled, text), before = lines
        let change = same.head..<(text.count - same.tail), grown = text.count - styled.count
        styled = text
        guard !all, live, !before.isEmpty, text.count > 0 else {
            lines = PageLine.scan(string, live: live)
            return style(Array(lines.indices))
        }
        let scan = PageLine.scan(string, live: live, known: before, change: change, grown: grown)
        lines = scan.lines
        let from = line(at: change.lowerBound) ?? 0, to = line(at: change.upperBound) ?? 0, shift = lines.count - before.count
        let changed = scan.fresh.filter { i in
            if (from...to).contains(i) { return true }
            let old = i < from ? i : i - shift
            return !before.indices.contains(old) || !before[old].looks(like: lines[i])
        }
        style(changed)
    }
    /// While lines are being laid out the page is short for a moment, and UIKit scrolls up to fit it.
    private func still(from y: CGFloat? = nil, _ work: () -> Void) {
        let y = y ?? contentOffset.y
        work()
        page.ensureLayout(for: textContainer)
        guard window != nil, abs(contentOffset.y - y) > 0.1 else { return }
        contentOffset.y = max(-adjustedContentInset.top, min(y, contentSize.height + adjustedContentInset.bottom - bounds.height))
    }
    /// Where the page stood before UIKit put in what was typed.
    private var typed: CGFloat?
    func willType() { typed = contentOffset.y }
    func didType() {
        still(from: typed) { restyle() }
        typed = nil
        if isFirstResponder { showCaret() }
    }
    private func style(_ some: [Int]) { still { paint(some) } }
    private func paint(_ some: [Int]) {
        guard !some.isEmpty || lines.isEmpty else { return }
        busy = true
        textStorage.beginEditing()
        for i in some { style(lines[i]) }
        textStorage.endEditing()
        busy = false
        layGrids()
        for i in some where lines[i].kind.isBlock {
            let block = block(around: i)
            page.invalidateDisplay(forCharacterRange: NSUnionRange(lines[block.lowerBound].range, lines[block.upperBound].range))
        }
        typingAttributes = base(PageLine(range: .init(), kind: .body)).plain
        setNeedsLayout()
    }
    private func base(_ line: PageLine) -> (font: UIFont, plain: [NSAttributedString.Key: Any]) {
        let body = Self.body
        let mono = UIFont.monospacedSystemFont(ofSize: body.pointSize * 0.9, weight: .regular)
        var color = Color.ink
        let font: UIFont
        switch line.kind {
        case .heading(let n): (font, color) = (PageStyle.heading(n), .heading)
        case .quote: (font, color) = (live ? PageStyle.with(body, .traitItalic) : body, .quote)
        case .callout where live && line.first: (font, color) = (.preferredFont(forTextStyle: .headline), .accent)
        case .code: font = mono
        case .fence: (font, color) = (live ? .monospacedSystemFont(ofSize: 11, weight: .regular) : mono, .muted)
        case .front: (font, color) = (mono, .muted)
        case .table: font = mono
        case .task(true): (font, color) = (body, .muted)
        default: font = body
        }
        let paragraph = NSMutableParagraphStyle()
        let indent = live ? PageStyle.indent(line) : 0
        (paragraph.firstLineHeadIndent, paragraph.headIndent) = (indent, indent)
        if live, line.kind.isBlock, line.kind != .quote, line.kind != .table { paragraph.tailIndent = -12 }
        // The room comes from the plain font, so code on a line is no taller than words.
        let tall = switch line.kind { case .heading, .fence: font; case .callout where line.first: font; default: body }
        let room = live ? PageStyle.room(line, tall) : Room(tall, spacing: 6)
        return (font, [.font: font, .foregroundColor: UIColor(color), .paragraphStyle: paragraph, .room: room])
    }
    private static let hidden: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 0.1), .foregroundColor: UIColor.clear, .backgroundColor: UIColor.clear, .underlineStyle: 0, .strikethroughStyle: 0]

    private func style(_ line: PageLine) {
        let (font, plain) = base(line), muted = UIColor(.muted)
        var attributes = plain
        let here = touches(line)
        switch line.kind {
        case .table where live:
            if let grid = grid(of: line) {
                attributes.merge(Self.hidden) { $1 }
                attributes[.room] = Room(font, spacing: 0, height: line.first ? grid : 0.01)
            }
        case .rule where live: attributes[.foregroundColor] = here ? muted : .clear
        case .rule: attributes[.foregroundColor] = muted
        case .fence where live: attributes[.foregroundColor] = here ? muted : .clear
        default: break
        }
        textStorage.setAttributes(attributes, range: line.range)
        switch line.kind {
        case .table, .rule, .fence, .code, .front, .blank: return
        default: break
        }
        let marks = NSRange(location: line.range.location, length: line.marks)
        let words = NSRange(location: NSMaxRange(marks), length: line.range.length - line.marks)
        if line.kind == .task(true) { textStorage.addAttributes([.strikethroughStyle: 1, .strikethroughColor: muted], range: words) }
        if marks.length > 0 {
            let hide = live && (line.kind.drawsMarks || line.under != nil || !here)
            textStorage.addAttributes(hide ? Self.hidden : [.foregroundColor: muted], range: marks)
        }
        if live, line.first, case .callout = line.kind, let m = Self.callout.firstMatch(in: textStorage.string, range: words) {
            // Without a title the type is the title.
            let show = touches(m.range), bare = m.range(at: 4).length == 0
            for i in 1...3 where show || !bare || i != 2 { textStorage.addAttributes(show ? [.foregroundColor: muted] : Self.hidden, range: m.range(at: i)) }
        }
        var code: [NSRange] = []
        for (pattern, span) in PageStyle.spans {
            pattern.enumerateMatches(in: textStorage.string, range: words) { match, _, _ in
                guard let match, !code.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) else { return }
                let range = match.range
                self.paint(span, range, match, font: font)
                if span == .code { code.append(range) }
                guard match.numberOfRanges > 2 else { return }
                let hide = self.live && !self.touches(range)
                for i in 1...2 { self.textStorage.addAttributes(hide ? Self.hidden : [.foregroundColor: muted], range: match.range(at: i)) }
            }
        }
    }
    private static let callout = try! NSRegularExpression(pattern: #"\G(\[!)([\w-]+)(\][+-]?[ ]*)([^\n\r]*)"#)
    private func paint(_ span: PageStyle.Span, _ range: NSRange, _ match: NSTextCheckingResult, font: UIFont) {
        let all = string
        /// The words keep what an outer style gave them.
        func add(_ trait: UIFontDescriptor.SymbolicTraits) {
            let inner = NSRange(location: NSMaxRange(match.range(at: 1)), length: match.range(at: 2).location - NSMaxRange(match.range(at: 1)))
            let now = textStorage.attribute(.font, at: inner.location, effectiveRange: nil) as? UIFont
            textStorage.addAttribute(.font, value: PageStyle.with(now.map { $0.pointSize > 1 ? $0 : font } ?? font, trait), range: inner)
        }
        func link(_ url: URL?, line: Bool = true) {
            var look: [NSAttributedString.Key: Any] = [.foregroundColor: UIColor(.accent)]
            if line { look[.underlineStyle] = 1 }
            if let url { look[.opens] = url }
            textStorage.addAttributes(look, range: range)
        }
        func inner(_ scheme: String, _ target: String) -> URL? { URL(string: scheme + ":" + (target.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")) }
        switch span {
        case .bold: add(.traitBold)
        case .italic: add(.traitItalic)
        case .strike: textStorage.addAttribute(.strikethroughStyle, value: 1, range: range)
        case .mark: textStorage.addAttributes([.backgroundColor: UIColor(.accent), .foregroundColor: UIColor(.ground)], range: range)
        case .code: textStorage.addAttributes([.font: UIFont.monospacedSystemFont(ofSize: font.pointSize * 0.9, weight: .regular), .backgroundColor: UIColor(.rule)], range: range)
        case .wiki:
            let whole = all.substring(with: range).dropFirst(2).dropLast(2)
            link(inner(MarkdownBlock.scheme, String(whole.split(separator: "|", maxSplits: 1).first ?? "")))
        case .web: link(URL(string: String(all.substring(with: match.range(at: 2)).dropFirst(2).dropLast())))
        case .url: link(URL(string: all.substring(with: range)))
        case .tag: link(inner(MarkdownBlock.tagScheme, String(all.substring(with: range).dropFirst())), line: false)
        case .note: textStorage.addAttributes([.font: UIFont.preferredFont(forTextStyle: .caption1), .baselineOffset: 5, .foregroundColor: UIColor(.accent)], range: range)
        }
    }

    // Tables stand as grids until the cursor is in them.

    private var grids: [Int: (text: String, view: UIView, height: CGFloat)] = [:]
    private func rows(of line: PageLine) -> (start: Int, range: NSRange, text: String)? {
        guard let i = self.line(at: line.range.location) else { return nil }
        let block = block(around: i), range = NSUnionRange(lines[block.lowerBound].range, lines[block.upperBound].range)
        return (range.location, range, string.substring(with: range).trimmingCharacters(in: .newlines))
    }
    /// Height of the grid that covers this line, or nil while its source is being edited.
    private func grid(of line: PageLine) -> CGFloat? {
        let width = bounds.width - textContainerInset.left - textContainerInset.right
        guard width > 0, let (start, range, text) = rows(of: line), !touches(NSRange(location: range.location, length: max(0, range.length - 1))) else { return nil }
        if let known = grids.values.first(where: { $0.text == text && $0.view.tag == Int(width) }) { return known.height }
        let view = UIHostingConfiguration { [weak self] in
            TableGrid(text: text).foregroundStyle(.ink).tint(.accent)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                .onTapGesture { self?.enter(text) }
                .environment(\.openURL, OpenURLAction { url in self?.open(url); return .handled })
        }.margins(.all, 0).makeContentView()
        view.tag = Int(width)
        let height = ceil(view.systemLayoutSizeFitting(.init(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height)
        grids[start]?.view.removeFromSuperview()
        grids[start] = (text, view, height)
        return height
    }
    /// Moves each grid to where its rows are now, and drops those whose rows are gone or open.
    private func layGrids() {
        guard live, !grids.isEmpty || lines.contains(where: { $0.kind == .table }) else { return }
        var spare = Dictionary(grouping: grids.values, by: \.text), now: [Int: (text: String, view: UIView, height: CGFloat)] = [:]
        for line in lines where live && line.kind == .table && line.first {
            guard let (start, range, text) = rows(of: line), !touches(NSRange(location: range.location, length: max(0, range.length - 1))),
                  let one = spare[text]?.popLast() else { continue }
            now[start] = one
        }
        for old in spare.values.joined() { old.view.removeFromSuperview() }
        for new in now.values where new.view.superview == nil { addSubview(new.view) }
        grids = now
    }
    private func enter(_ text: String) {
        guard let start = grids.first(where: { $0.value.text == text })?.key, let i = line(at: start) else { return }
        selectedRange = NSRange(location: start + (string.substring(with: lines[i].range).trimmingCharacters(in: .newlines) as NSString).length, length: 0)
        becomeFirstResponder()
    }

    func followCaret() {
        guard live, markedTextRange == nil, !busy else { return }
        let before = caret
        if !isFirstResponder { caret = nil } else if selectedRange.length == 0 {
            var at = selectedRange.location
            // Before a bullet there is nothing to type into.
            if let i = line(at: at), lines[i].kind.drawsMarks, at < lines[i].range.location + lines[i].marks, NSMaxRange(lines[i].range) <= textStorage.length {
                let words = lines[i].range.location + lines[i].marks
                at = before == words && at == words - 1 && i > 0 ? lines[i].range.location - 1 : words
                busy = true
                selectedRange = NSRange(location: at, length: 0)
                busy = false
            }
            caret = at
        }
        guard caret != before, styled.count == textStorage.length else { return }
        let some = Set([before, caret].compactMap { $0 }.compactMap { line(at: $0) }.flatMap { lines[$0].kind == .table ? Array(block(around: $0)) : [$0] })
        style(some.sorted())
    }
    private var busy = false
    /// The keyboard goes away. When a field on the page lets go of it, UIKit offers it to the page.
    func letGo() {
        leaving = true
        endEditing(true)
        leaving = false
    }
    private var leaving = false
    override var canBecomeFirstResponder: Bool { !leaving && super.canBecomeFirstResponder }
    @discardableResult
    override func becomeFirstResponder() -> Bool {
        defer { followCaret() }
        return super.becomeFirstResponder()
    }
    @discardableResult
    override func resignFirstResponder() -> Bool {
        defer { followCaret() }
        return super.resignFirstResponder()
    }
}
