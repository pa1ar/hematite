# Acceptance testing

The release target is a logged-in Apple silicon Mac. The editor uses AppKit and the embedded browser uses the system WebKit. The terminal and the desktop can share a profile. No remote service or account is required. The sync and iPhone runners start the real Worker on loopback with a throwaway token. [Legacy sync](../../tests/sync.py) verifies the original clients. [Encrypted sync](../../tests/encryption.py) checks the v2 protocol. [iPhone acceptance](../../tests/ios.py) exercises both devices together.

Run `bash test.sh` after changing the command contract or desktop. For iOS use `SIMULATOR=device-id python3 -B tests/ios.py`. The [build guide](../guide.md#build-and-verify) lists the prerequisites. The Mac suite opens a real window. Only ephemeral directories are writable fixtures. Never point these tests at an existing profile or personal vault. The Git fixture sets its own repository identity and never contacts a remote.

The [journey](workspace-flow.md) connects P1 the writer with P2 the terminal operator. See [coverage](coverage.md) for what the checks prove. AppKit tests construct local events inside the test process. They do not require Accessibility permission. Use the app's own `capture` command for evidence. Inspect screenshots at full resolution, including keyboard focus, ellipses, scrolling, the active pane, overlays and both appearances.

- The network-independent automated suite uses a disposable loopback page.
- Live web acceptance reads the public 1ar.io homepage without submitting anything.
- Extension acceptance requires the pinned release via `HEMATITE_SORT_PLUGIN`. Otherwise the suite tests refusal of an unrecognized file.
- No third-party plugin is installed by default.
- Keep small screenshot evidence in [shots](../shots/). Keep real notes out of artifacts.
