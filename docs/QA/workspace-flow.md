# W. Prepare and recover a notebook

P1 is a writer. P2 is a terminal operator. Start with a new profile and an isolated copy of the bundled Fieldwork vault. The public website check can be replaced with a local test page for repeatability. All steps are critical except W5 and W8, which measure usability and compatibility. Evidence and automation are mapped in [coverage](coverage.md).

| ID | Actor and entry | Expected result and handoff | Failure or retry |
| --- | --- | --- | --- |
| W1 | P2 runs the research preset with a new note and a site | P1 gets a writable note on the left with a working web pane on the right | Reject unsafe addresses before creating files. Refuse out-of-bounds page input. |
| W2 | P1 types in the editor and changes mode from the header | P2 reads the exact Markdown. Source and live allow edits. Reading blocks typing. | Undo restores Unicode. On a disk conflict preserve both versions via a copy. |
| W3 | P1 opens Quick switcher or Command palette and types a query | Results narrow. Return opens a note or requests parameters. | Escape leaves the current note unchanged. Reject stale control ids. |
| W4 | P1 drags a sidebar tab and the split divider. P1 drops a note on a folder. | P2 sees the new dock and widths in the workspace. | Hide and restore a dock. Invalid placement leaves the layout intact. Confirm a move before rewriting links. |
| W5 | P1 follows a neighbor from Local graph in a sidebar, then uses Graph and Bases | P2 reads the same paths and links. A node opens in the note pane and preserves the reference. Editing a cell updates note properties. | Handle a missing note. Page through dense graphs. Clear filters. Reject malformed YAML without replacing the Base. |
| W6 | P2 edits the profile while P1 has Settings open | The theme and named actions change in place. Preview live CSS without saving. | Cancel reverts a preview. Reject invalid files without overwriting them. |
| W7 | P1 uses Git to version a note after setting exclusions | P2 checks the tree and restores an older revision. The working version remains recoverable. | Refuse unrelated repositories. Preserve partially staged files. |
| W8 | P2 enables the verified extension. P1 chooses an action from the palette | Only the chosen lines change and Undo restores the original note. | Refuse tampered code before running it. Disabling hides commands. |
| W9 | P2 sends concurrent append requests then restarts the app | P1 sees every update once after relaunch. | A dead session cannot replay old requests. Use a new process to recover. |
