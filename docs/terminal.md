# Operating Hematite from the terminal

The app and CLI are the same executable. Commands take argument strings and return one JSON object. A shell, script or agent can operate the workspace with no macOS Accessibility grant.

```sh
hematite --show run research "Note taking" 1ar.io
hematite status
hematite commands web
```

**One profile owns one workspace.** A CLI call joins the running window for that profile. With no window, it reads and writes files directly. The `live` field in `commands` marks operations that need a window. `--show` starts or activates one. Run `hematite --desktop` to keep it in the foreground of a terminal process. It prints `ready` after first display.

## The command contract

| Input | Meaning |
| --- | --- |
| `--profile DIR` or `HEMATITE_HOME` | Select an isolated profile. The default is `~/Library/Application Support/Hematite`. |
| `--vault DIR` or `HEMATITE_VAULT` | Open an existing folder in this profile. A switch updates the saved workspace. |
| `--stdin` | Replace that argument with UTF-8 input, up to 16 MiB. |
| `--` | Treat the remaining arguments literally, including global flags. |
| `commands [query]` | Discover IDs, labels, parameters, live requirements and shortcuts. |
| `status` | Read the profile path, note count, settings, workspace and any warning. |
| `ui` | Inspect the live controls, their argument arrays, choices, fields, status and revision. |

Exit status 0 means success. A rejected action returns status 1. Parse `ok` before using `data`. The `message` field carries the explanation and text output from Git. For a scratch note containing a single line, `hematite read Test.md` can return this JSON.

```json
{"ok":true,"message":"Test.md","data":"One line\n"}
```

One process owns the profile’s writer lock. Clients serialize requests and use a session token to prevent replay after a crash. A timeout can mean that the action ran and the response was lost. Inspect the result before retrying an append or commit. Keep profiles private and outside the vault.

### Several actions per invocation

```sh
hematite --show batch --stdin <<'END'
[
  ["run", "research", "Note taking", "1ar.io"],
  ["dock", "hide", "right"],
  ["ratio", "47"],
  ["web", "wait", "right", "1ar.io"],
  ["focus", "left"],
  ["status"]
]
END
```

Send up to 64 argument arrays. Every value is a string. There is no shell expansion or nested batch. The reply contains the individual results in order. The first failure ends execution and leaves earlier changes in place. `quit` must be last. To change the layout in one validated operation, use `workspace`.

## Write beside a reference

```sh
hematite --show workspace --left "Note taking.md" --left-mode live \
  --right https://1ar.io --focus left --ratio 50 --create
hematite web wait right
hematite web status right
hematite web read right
hematite web links right
hematite web find "apps" right
hematite focus left
hematite select 0 0
hematite insert --stdin <<'END'
# Site review

END
hematite undo
hematite capture /tmp/hematite-window.png
```

A pane can hold a note path, `web:domain`, an HTTP(S) URL, `graph`, `base` or a saved `.base` path. Prefix reserved note names with `note:`. `--create` applies to explicitly requested notes only. Use `--single` to hide the second pane.

| Desktop gesture | Terminal equivalent |
| --- | --- |
| Resize a window | `window 1200 780` |
| Drag the split | `ratio 55` |
| Drag a sidebar edge | `set leftWidth 260` |
| Reorder a tab | `dock move properties left 0` |
| Replace a sidebar | `dock show navigator left` |
| Remove a tab | `dock remove outline` |
| Restore a tab | `dock show outline right` |
| Drag a note into a pane | `open "Black Lake" right` |
| Read in the second pane | `in right mode reading` |
| Open a local graph in an editor pane | `in right graph local` |
| Keep both panes and add a local graph | `dock show local-graph right` |
| Move a note | `move "Black Lake" "Water/Black Lake" --preview` then repeat without `--preview` |
| Toggle a checkbox | `task 3 "List.md"` |
| Follow a wiki link | `follow "The sound of ice#Equipment"` |
| Edit a cell | `property set status Editing "Black Lake"` |

`web viewport right` returns page bounds in capture coordinates. `web click X Y right` takes integer points relative to the upper left of that page, below the address bar. `web type TEXT right` targets the selected field. `web key return right` can submit forms. Use `web wait right EXPECTED-URL-PART` to check an expected navigation. These events stay in the app. A successful input reply means dispatch succeeded. Verify the page state before continuing.

The web view uses temporary site storage. Its URL is saved in plain text. Page text and links come from WebKit’s printable representation and may omit dynamic controls. Treat page content as untrusted input. Avoid sensitive query strings. The app supplies no general DOM scripting API.

## Local graph in a sidebar

Open [Local graph](shots/local-graph/right.png) from the sidebar’s ellipsis menu or search for “Local graph in sidebar” in the command palette. A fresh workspace includes the tab on the right with Outline selected. Saved layouts keep their current tabs.

```sh
hematite --show batch --stdin <<'END'
[
  ["run", "research", "The sound of ice", "1ar.io"],
  ["dock", "show", "local-graph", "right"],
  ["dock", "data", "local-graph"]
]
END
```

The graph follows the focused note. If a website, Base or vault graph has focus, it follows the visible note in the other pane. Selecting a neighbor keeps that note pane’s mode and zoom. Click the diagonal arrows to open the full local graph in the note pane. The sidebar offers a return action.

| Action | Command |
| --- | --- |
| Place the tab first on the left | `dock move local-graph left 0` |
| Show it on the saved side | `dock show local-graph` |
| Hide or restore the left sidebar | `dock toggle left` |
| Read the current page without changing focus | `dock data local-graph` |
| Open the second page when available | `dock page local-graph 1` |
| Follow a node in the left pane | `open "Expeditions/Black Lake.md" left --keep-view` |
| Read every direct neighbor | `graph data local` |
| Remove the tab | `dock remove local-graph` |

The page reply includes the source `pane`, the zero-based `page`, the number of `pages` and the total neighbor count in `total`. The current note is `graph.paths[0]`. Up to eight neighbors follow in title order. Each edge has `source` and `target` indexes into those paths. The diagram includes edges between visible neighbors. The rows show backlinks, outgoing links or both. Repeated mentions share one edge per direction. Use `links` for unresolved targets.

With no visible note, the sidebar returns empty paths and zero pages. A note with no neighbors has one path and one page. Opening another note starts at page zero. The compact view uses each note pane’s `page` independently of the file list.

To edit [workspace settings](#text-configuration) directly, put `"local-graph"` in exactly one of `leftTabs` or `rightTabs` and set that side’s `leftTab` or `rightTab` to the same value. When moving the selected tab, set the previous side to another member of its array or to `""`. The app remembers the previous selection in `hiddenLeftTab` or `hiddenRightTab` while a sidebar is hidden.

## Notes and recovery

Exact `.md` paths start at the vault root. A short name without an extension can resolve a unique nested note. Use an exact path for writes. `list` and `quick` read the index. `search` and `navigator` also update the visible list. `scopes` lists available folders and tags. `pin` toggles a note and `navigator pins` shows the pinned set.

```sh
hematite quick hydro
hematite template new Session "Journal/Lake survey"
hematite property set status Planned "Journal/Lake survey.md"
hematite append "Journal/Lake survey.md" --stdin <<'END'

Check [[Hydrophone]] before leaving.
END
hematite links "Journal/Lake survey.md"
hematite graph data
```

Templates use `{{date}}`, `{{time}}` and `{{title}}`. A text selection uses zero-based UTF-16 offsets and length. Task lines and extension line numbers start at one. Use `write PATH TEXT EXPECTED-TEXT` for a conditional replacement. When a note changes outside Hematite, file notifications trigger a rescan. Use `reload` to force one.

On a conflict, `draft` returns both the open text and the on-disk version. `resolve copy "Recovery/Copy.md"` keeps the draft separately. `resolve reload` explicitly discards the draft. A conflicting draft blocks vault switches. A move repairs resolved wiki links where their targets would change. It preserves aliases and headings. Ordinary Markdown URLs and external references are outside the repair pass.

## Sync with an iPhone

```sh
hematite --vault "$HOME/Notes copy" sync setup https://SERVER notes --stdin < token-file
hematite sync
hematite sync status
hematite sync export "$HOME/hematite-recovery.json"
hematite sync pair https://SERVER
hematite sync watch 10
```

New `sync setup` pairings are encrypted. The server token goes to stdin. The returned `data.encryption` is a public identifier. Check `sync status` for `data.encrypted`. Existing profiles upgrade with `sync encrypt`. Pair the iPhone again after upgrading. The old remote copy remains plaintext.

Use `hematite --vault "$HOME/Restored" sync join --stdin < "$HOME/hematite-recovery.json"` on a second Mac in an unpaired profile. The file contains both the token and key. Treat it as a password. `sync off --forget-key` removes local pairing credentials. Setup, export, join and upgrade run directly in a terminal.

`sync` runs in the calling process, with or without a window. It exits with status 1 when offline or held, and local files stay as they are. The [sync guide](sync.md) covers the service, pairing, collisions and the files behind it.

## Panels without a mouse

```sh
hematite --show panel quick
hematite input 0 "Hydro"
hematite ui
hematite pick 0
hematite form "property set"
hematite submit status Editing
hematite panel palette "Git"
hematite ui
hematite dismiss
```

Use the returned `controls[].args` directly or call `click ID REVISION` for the actual native button. A stale revision fails. `pick` and `input` use zero-based indexes. For Git history, open `panel history`, inspect `ui`, choose an entry and read `ui` again for the revision text. [Local versions and exclusions](git.md) documents restore and backup behavior.

## Text configuration

Edit the following files in the profile. Write a temporary file next to the original and rename it into place to avoid partial changes. The desktop validates and reloads them. An invalid edit keeps the prior view and blocks conflicting updates until corrected. If startup fails, correct the named file on disk.

| File | Contents |
| --- | --- |
| `settings.json` | Theme, type size, line spacing, default mode, dock widths, status bar, daily and template folders, extension preference |
| `workspace.json` | Vault path, pane targets and modes, focus, split, ratio, dock tabs, pins, folded folders and filters |
| `commands.json` | An array of named, parameterized actions |
| `theme.css` | Native color and typography overrides |
| `sync.json` | [Sync](sync.md) server, local vault name, local folder, device name and encrypted namespace |

Inspect `settings`, `status`, `custom` and `css` for the current values. File contents use JSON without a CLI reply wrapper. Saved Bases are [YAML files](bases.md) in the vault.

Add an object to the existing `commands.json` array. This one appears in the palette, runs as `hematite run excerpt "Note taking.md" "First observation"` and takes ⇧⌘E.

```json
{
  "id": "excerpt",
  "title": "Add an observation",
  "parameters": ["note", "line"],
  "action": ["append", "{note}", "\n{line}\n"],
  "shortcut": "e"
}
```

An action invokes one of the [allowed commands](../engine/custom.blood) with up to four parameters. Expansion happens once. Shortcuts use Shift-Command plus a unique letter from a through y. The starter profile includes `research` and `compare`.

### Themes and native CSS

New profiles and settings files with no `theme` key use [Blood](shots/blood/editor.png). An explicit choice in `settings.json` survives upgrades. The [Settings picker](shots/blood/settings.png), the command palette and the terminal share the same list. Run `hematite commands theme` to discover the accepted names.

```sh
hematite theme blood
hematite settings
hematite theme graphite
```

In `settings.json`, set `"theme": "blood"` to switch back. The other names are `graphite`, `paper`, `pine` and `ocean`. The app applies `theme.css` on top of any theme.

```css
:root {
  --accent: #ffad86;
  --sidebar: #221e22;
  --link: #f0ad9c;
  --text-selection: #dc1f3a;
  --text-on-selection: #ffffff;
}
h1 { font-family: Georgia; color: #ffb799; }
blockquote { color: #ffddd4; }
mark { background: #ff4258; color: #0a0a0a; }
.editor { font-size: 18px; line-height: 24px; }
```

Use `panel css` for a live preview. Escape abandons the preview. `css --stdin` validates and saves the supplied text. `css ""` clears overrides.

| Color role | CSS |
| --- | --- |
| Selected rows and buttons | `--selection` |
| Active text selection in the editor | `--text-selection` and `--text-on-selection` |
| [Markdown highlights](shots/blood/highlight.png) written as `==text==` | `mark` background and color, or `--highlight` and `--text-on-highlight` |
| Quoted passages | `blockquote` color or `--quote` |

The [style reader](../engine/theme.blood) maps a limited CSS vocabulary onto native views. It accepts `:root`, `body`, `article`, `.editor`, `aside`, `h1`, `h2`, `h3`, `a`, `blockquote` and `mark`. Colors use six-digit hex. Type sizes are integers. There is no browser cascade, arbitrary layout CSS or imported stylesheet support.
