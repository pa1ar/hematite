# Hematite guide

[Hematite](../README.md) runs locally on Apple silicon Macs and iPhones. The Mac app and CLI are written in [Blood](https://blood-lang.org/). AppKit draws the workspace. Website panes use the system WebKit.

## First run

Open `Hematite.app` or run `hematite --show`. The first launch seeds a private copy of [Fieldwork](../Fieldwork/) in the profile. Start there or use a disposable copy of a vault. Edits write directly to Markdown files. Keep independent backups.

[Blood](shots/blood/editor.png) is the default theme for new profiles. It pairs the [language website’s crimson accents](shots/blood/reference.png) with the dark surfaces of [Switchblade](https://github.com/anomalyco/switchblade). Existing profiles keep their saved theme and CSS. Choose Blood in [Settings](shots/blood/settings.png) or run `hematite theme blood`.

```sh
hematite commands
hematite status
hematite --show workspace --left "Note taking.md" --left-mode live \
  --right https://1ar.io --focus left --create
hematite web wait right
hematite web read right
hematite append "Note taking.md" --stdin <<'END'

- [ ] Review the screening notes
END
```

Commands return JSON. A running window receives changes immediately. With the window closed, file and layout commands work offline. Add `--show` for a visible editor or web controls. The [terminal guide](terminal.md) covers batches, custom actions and the on-disk files.

### Write beside a website

```sh
hematite --show run research "Note taking" 1ar.io
```

This opens a writable note on the left and [1ar.io](https://1ar.io) on the right. It creates a missing note and preserves an existing one. Choose **Write beside a website** in the palette or press ⇧⌘R to enter its two parameters.

![A Markdown draft alongside 1ar.io](shots/blood/workspace.png)

### Upgrading from Spicule

Run the build and installation commands below. The installer links the new default profile to the previous one when it exists and the new path is free. Existing Markdown files stay in place. Update any scripts to call `hematite` and use the `HEMATITE_` environment variables described in the [terminal guide](terminal.md).

## The workspace

| Task | Keyboard or control | Command |
| --- | --- | --- |
| Find a note | [Quick switcher](shots/blood/quick.png) ⌘O | `quick ice` |
| Run a command | [Command palette](shots/blood/palette.png) ⌘P | `palette git` |
| Write Markdown | [Source](shots/blood/source.png) ⌘1 | `mode source` |
| Edit with formatting | [Live preview](shots/blood/editor.png) ⌘2 | `mode live` |
| Read a note | [Reading](shots/blood/reading.png) ⌘3 | `mode reading` |
| Compare notes | Split ⌘\ | `run compare "Black Lake" "Blue hour"` |
| Browse folders and tags | [Notebook Navigator](shots/blood/reading.png) | `navigator '#fieldwork'` |
| Trace links | [Graph](shots/blood/graph.png) ⌘G | `graph local` |
| Follow links while writing | [Local graph](shots/local-graph/right.png) in either sidebar | `dock show local-graph right` |
| Edit a collection | [Bases](shots/blood/base.png) | `base open` |
| Version a note | [History](shots/blood/history.png) | `panel history` |
| Change appearance | [Settings](shots/blood/settings.png) ⌘, | `theme blood` |
| Try a style | [Live CSS](shots/blood/css.png) | `panel css` |

Drag sidebar tabs between docks. Drag a note into either pane or onto a folder. Moving a file asks for confirmation after previewing the destination and link repairs. Drag the divider to adjust the split. The same operations are exposed as `dock move`, `open`, `move` and `ratio`.

Choose **Local graph** from a sidebar’s ellipsis menu or the command palette. The red node in Blood marks the current note. Click a neighbor to follow it while keeping the other pane open. The [terminal guide](terminal.md#local-graph-in-a-sidebar) covers the same controls and the saved layout.

## On an iPhone

The [iPhone app](../ios/) is a native SwiftUI notebook with the same files, search and links. It works offline. The layout follows Obsidian 1.16 for iPhone ([navigation](https://obsidian.md/help/navigation), [sidebars](https://obsidian.md/help/sidebar)) in the Blood colors. The optional [sync service](sync.md) runs on your Mac behind Tailscale or on Cloudflare with one Worker and one R2 bucket.

New setups encrypt the notebook on each device. The service sees opaque identifiers and ciphertext. [Upgrade a legacy pairing](sync.md#upgrade-an-existing-vault) with `hematite sync encrypt` after bringing both devices up to date. Keep the recovery file outside the vault.

| Pull down for commands | Type `/` in a line | Format and insert |
| --- | --- | --- |
| ![Commands over a note, with the pinned one first](shots/iphone/commands.png) | ![Templates and blocks above the cursor](shots/iphone/slash.png) | ![Formatting in the keyboard's place](shots/iphone/format.png) |
| ![A note with properties](shots/iphone/note.png) | ![Files by folder](shots/iphone/files.png) | ![Calendar with week numbers](shots/iphone/calendar.png) |
| Properties | Left sidebar | Right sidebar |

Pull any page down to open the commands. Hold one to pin it to the top. Type `/` in a line for templates, tables, callouts and everything else. Notes in `Templates` are the templates, and `{{date}}`, `{{time}}` and `{{title}}` are filled in.

Type `[[` in the text or in a property to link a note. Tap a property name or value to edit it. Suggestions come from other notes. Tap the icon to change the type or remove the property.

Tap a word to start editing without shifting the lines on the page. Marks show only around the cursor. Swipe right for files, bookmarks, tags, properties and search. Swipe left for backlinks, links, the outline and a calendar that opens daily and weekly notes. Swipe the bottom bar to change tabs. Hold a note in the list to rename, move or delete it. Renaming and merging repair links. Settings, bookmarks and pins stay on the iPhone. Attachments are not supported yet.

The phone links the [Blood engine](../engine/) as a static library. Its [interface for Swift](../engine/mobile.blood) exposes indexing, search, links, mentions, rename and merge with link repair, property edits and sync decisions. Swift handles files, networking and the interface.

## Build and verify

Use an Apple silicon Mac running macOS 14 or newer. Install the Xcode command line tools. Run the following commands from the repository root.

### Mac

The [installer](../scripts/install-blood.sh) downloads [Blood 0.0.28](https://github.com/anomalyco/blood/releases/tag/v0.0.28) and its matching standard library, verifies the archive checksum and unpacks it into `.toolchain/`. Skip it if that version of `blood` is already on your path.

```sh
bash scripts/install-blood.sh
bash build.sh
open dist/Hematite.app
```

The app and CLI are the same executable. Try `dist/Hematite.app/Contents/MacOS/Hematite status` directly. For a permanent command, run `bash install.sh` and add `~/.local/bin` to your path.

The installer links the signed local bundle to `~/Applications/Hematite.app` and the executable to `~/.local/bin/hematite`. It refuses to overwrite other files. The links follow the next local build.

### iPhone

The iPhone build uses the same Blood installation. It also needs Xcode with an iOS 26 or newer SDK and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The simulator build needs no signing team.

```sh
bash ios/build.sh sim
```

To install on your own paired iPhone, sign in to Xcode and provide your own team ID, unique bundle identifier and device ID. The build uses automatic provisioning.

```sh
DEVELOPMENT_TEAM=YOUR_TEAM_ID BUNDLE_ID=com.example.hematite \
  PHONE=YOUR_DEVICE_ID bash ios/build.sh install
```

### Tests

Run the Mac suite in a logged-in desktop session. It builds the app, opens a temporary workspace and starts a local Worker. The tests use Python 3, Node.js and [Wrangler 4](https://developers.cloudflare.com/workers/wrangler/). Set `HEMATITE_SORT_PLUGIN` to the [pinned JavaScript file](extensions.md) to include the optional extension test.

```sh
bash test.sh
```

For cross-platform tests, build the Mac app first and choose an iOS simulator in Xcode. Use its identifier below. The runner compares the iPhone app with the Mac app on a temporary vault.

```sh
SIMULATOR=YOUR_SIMULATOR_ID python3 -B tests/ios.py
```

## Mac architecture

```text
Terminal argv or JSON batch      AppKit controls and gestures
              |                             |
              +------- command registry ----+
                              |
                       shared workspace
                 /            |             \
        Markdown + Bases    profile      local Git
                 |
       index and file notifications
```

[Product map](MAP.md) / [Terminal contract](terminal.md) / [Base syntax](bases.md) / [Local history](git.md) / [Sync](sync.md) / [Extensions](extensions.md) / [Acceptance evidence](QA/) / [Measurements](performance.md)

## Experimental boundaries

- Use [sync](sync.md) only with disposable copies. An interrupted upload or an unsupported rename can lose edits. Keep independent backups.
- The editor implements a Markdown subset. The live view reveals markup on the active line. Reading preserves source offsets.
- Notebook Navigator is a native implementation of the browsing workflow. It does not import the community plugin’s configuration.
- The [extension adapter](extensions.md) runs one unchanged, verified Obsidian release through system JavaScriptCore. It is off by default.
- [Bases](bases.md) supports table views.
- The editor graph draws up to 128 nodes. The sidebar pages through eight direct neighbors at a time. `graph data local` returns all direct neighbors.
- Checked saves and a conflict banner protect normal concurrent edits. A separate process can still write between the final check and replacement. A multi-file move cannot survive every interruption atomically.
- The runtime bridge assumes the Apple arm64 calling convention. This local build is ad hoc signed. It has no installer or notarized distribution.

See the [remaining compatibility gaps](backlog/obsidian-parity.md) before trying an existing vault.
