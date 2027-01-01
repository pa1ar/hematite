import Testing
import UIKit
@testable import Hematite

/// A tap, a cursor or a sync never moves the text that is being looked at.
@MainActor @Suite(.serialized) struct Page {
    static let note = """
    # Title

    See [[Salt marsh]] with **bold**, *italic*, `code`, ~~old~~, ==marked== and a [link](https://example.com).

    Plain text.
    ## Part without a gap
    - One [[Hydrophone|link]]
    \t- Nested
    10. Ten
    - [ ] Open
    - [x] Done

    > Quoted
    still quoted

    > [!tip] Keep it dry
    > Salt is **bad**.

    ```swift
    let a = 1
    ```

    | A | B |
    | --- | --- |
    | 1 | 2 |

    ---
    Note[^1] and #tag

    [^1]: Foot
    """
    private func show(_ text: String) -> (UIWindow, EditorView) {
        let scene = UIApplication.shared.connectedScenes.first as! UIWindowScene
        let window = UIWindow(windowScene: scene), v = EditorView(live: true)
        window.frame = .init(x: 0, y: 0, width: 402, height: 500)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        v.frame = window.bounds
        window.rootViewController!.view.addSubview(v)
        v.showsTitle = false
        v.load(text)
        v.layoutIfNeeded()
        return (window, v)
    }
    @Test func theCursorChangesNoLineHeight() {
        let (window, v) = show(Self.note)
        defer { window.isHidden = true }
        let lines = v.lines, table = lines.indices.filter { lines[$0].kind == .table }
        let before = lines.indices.map(v.frame(ofLine:))
        #expect(lines.map(\.kind).contains(.task(true)) && table.count == 3)
        v.becomeFirstResponder()
        for i in lines.indices where !table.contains(i) {
            for at in lines[i].range.location..<max(lines[i].range.location + 1, NSMaxRange(lines[i].range) - 1) {
                v.selectedRange = NSRange(location: at, length: 0)
                v.followCaret()
                let now = lines.indices.map(v.frame(ofLine:))
                // Only showing a link's address may wrap its own line once more.
                let grown = now[i].height - before[i].height
                #expect(i == 2 || grown == 0, "line \(i) at \(at)")
                #expect(zip(before, now).enumerated().allSatisfy { j, p in p.1.minY == p.0.minY + (j > i ? grown : 0) }, "line \(i) at \(at)")
            }
        }
        // Only the line with the cursor shows its marks.
        let heading = lines[5].range.location
        let size = { (v.textStorage.attribute(.font, at: heading, effectiveRange: nil) as! UIFont).pointSize }
        for (at, shows) in [(heading + 5, true), (v.textStorage.length, false)] {
            v.selectedRange = NSRange(location: at, length: 0)
            v.followCaret()
            #expect((size() > 1) == shows)
        }
        v.resignFirstResponder()
        #expect(lines.indices.map(v.frame(ofLine:)) == before)
    }
    @Test func thePageStaysWhereItIs() {
        let (window, v) = show(Self.note + String(repeating: "\n\nMore text here.", count: 30))
        defer { window.isHidden = true }
        let table = v.lines.firstIndex { $0.kind == .table }!, code = v.lines.firstIndex { $0.kind == .code }!
        v.frame.size.height = 1000 // room for any text size the simulator is set to
        v.writing = true
        v.contentOffset.y = v.frame(ofLine: table).minY - 260
        v.becomeFirstResponder()
        for line in [table, code, table + 3, code] {
            let y = v.contentOffset.y
            v.selectedRange = NSRange(location: v.lines[line].range.location + 2, length: 0)
            v.followCaret()
            v.layoutIfNeeded()
            RunLoop.main.run(until: .now + 0.1)
            #expect(v.contentOffset.y == y, "line \(line)")
        }
        // Lines that arrive above the screen push nothing down.
        let marker = v.lines.firstIndex { $0.kind == .rule }!
        v.contentOffset.y = v.frame(ofLine: marker).minY - 100
        let y = v.frame(ofLine: marker).minY - v.contentOffset.y
        v.load("New line from the Mac\n\n" + v.text)
        v.layoutIfNeeded()
        #expect(v.lines[marker + 2].kind == .rule)
        #expect(abs(v.frame(ofLine: marker + 2).minY - v.contentOffset.y - y) < 1)
    }
    /// [[ offers notes while it is open, and selected words stay as the text of the link.
    @Test func linksAreTypedInTheText() {
        let (window, v) = show("See marsh and [[Hydrophone]]\n\n```\n[[no\n```\n")
        defer { window.isHidden = true }
        v.becomeFirstResponder()
        v.selectedRange = NSRange(location: 4, length: 5)
        v.beginLink()
        #expect(v.openLink()?.query == "marsh")
        if let open = v.openLink() { v.finishLink("Salt marsh", over: open.range) }
        #expect(v.text.hasPrefix("See [[Salt marsh|marsh]] and [[Hydrophone]]"))
        v.selectedRange = NSRange(location: 34, length: 0) // passing through a finished link
        #expect(v.openLink() == nil)
        v.selectedRange = NSRange(location: (v.text as NSString).range(of: "[[no").location + 4, length: 0)
        #expect(v.openLink() == nil)
        v.selectedRange = NSRange(location: 0, length: 0)
        v.insertText("[[")
        #expect(v.openLink()?.query == "")
        if let open = v.openLink() { v.finishLink("Low tide", over: open.range) }
        #expect(v.text.hasPrefix("[[Low tide]]See"))
    }
    /// Styling only what changed gives the same page as styling all of it.
    @Test func typingStylesLikeOpening() {
        let (window, v) = show("Text\n")
        defer { window.isHidden = true }
        v.becomeFirstResponder()
        for piece in ["```\n", "- [ ] a\n", "| A |\n", "| - |\n", "> q\n", "```\n", "plain\n"] {
            v.selectedRange = NSRange(location: 0, length: 0)
            v.insertText(piece)
            v.restyle()
            let (other, fresh) = show(v.text)
            fresh.becomeFirstResponder()
            fresh.selectedRange = v.selectedRange
            fresh.followCaret()
            #expect(v.lines == fresh.lines && v.lines == PageLine.scan(v.text as NSString, live: true), "after \(piece)")
            #expect(v.lines.indices.map(v.frame(ofLine:)) == fresh.lines.indices.map(fresh.frame(ofLine:)), "after \(piece)")
            other.isHidden = true
            v.becomeFirstResponder()
        }
    }
    /// A key has to fit into a frame, also in a very long note.
    @Test func typingInALongNoteIsQuick() {
        let (window, v) = show(String(repeating: Self.note + "\n\n", count: 100))
        defer { window.isHidden = true }
        v.becomeFirstResponder()
        v.selectedRange = NSRange(location: v.lines[v.lines.count / 2].range.location, length: 0)
        v.insertText("a")
        v.didType()
        var times: [Duration] = []
        for _ in 0..<15 { times.append(ContinuousClock().measure { v.insertText("a"); v.didType() }) }
        #expect(times.sorted()[7] < .milliseconds(100))
    }
}
