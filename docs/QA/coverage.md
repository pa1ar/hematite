# Workspace coverage

Expected evidence for the [workspace journey](workspace-flow.md). The shipped executable is the API. The [Mac suite](../../test.sh) runs in a logged-in desktop session.

| Step | Automated CLI | Native events or controls | Operated and visual check |
| --- | --- | --- | --- |
| W1 | workspace.py split, local web form and bounds | Native AppKit view capture | Check real 1ar.io beside a note |
| W2 | workspace.py modes and Unicode | desktop_tests.blood text and conflict | Inspect all three modes |
| W3 | workspace.py palette and stale id | desktop_tests.blood keyboard | Inspect query and selected result |
| W4 | workspace.py persisted dock and link-safe move | desktop_tests.blood drag events for Navigator and Local graph | Verify tab position on both sides and after reopening |
| W5 | workspace.py tables, graph data and focused note in splits | Native canvas hit tests and button activation | Inspect names, directions, crowded layouts and table values |
| W6 | workspace.py default theme, existing preferences, picker parity and live config | Native theme hit tests, selection attributes and highlighted links | Check the [theme picker](../shots/blood/settings.png) and light appearance |
| W7 | git.py temporary repositories | workspace.py Git commands | Check Git panel on a synthetic vault |
| W8 | workspace.py optional plugin | Palette and Undo | Inspect Markdown before and after |
| W9 | workspace.py concurrency, file notifications and restart | Process restart | No visual difference expected |
| [Carry](../flows/carry.md) | sync.py two Mac profiles against the real Worker. test.mjs API, races and restart | ios.py parity, collisions and file safety in a simulator | Simulator walk, and files on a physical iPhone over Tailscale |
| [Encrypted sync](../sync.md) | encryption.py storage privacy, recovery, upgrade, integrity errors and revision checks | ios.py opens a Mac pairing and sends an edit, creation and deletion back to Blood | [Settings](../shots/encryption/paired-after.png), Paste, setup file and a task edit on an iPhone Air simulator |

The package build typechecks and lints the full engine. No physical keyboard, mouse or VoiceOver session is claimed. Desktop behavior outside the app, including macOS permission dialogs, is outside the automated suite.
