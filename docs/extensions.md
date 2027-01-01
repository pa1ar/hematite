# An unchanged Obsidian command plugin

Hematite runs [Sort and Permute Lines 0.9.0](https://github.com/vinzent03/obsidian-sort-and-permute-lines/releases/tag/0.9.0) on demand. The app contains a [Blood adapter](../engine/extensions.blood). The upstream JavaScript runs unchanged in a fresh macOS JavaScriptCore context for each action. Nothing is loaded from a vault’s plug-in directory.

## Try it in a fresh profile

Download the release’s `main.js` to a location of your choice. The example uses a temporary profile so that it leaves the normal workspace alone.

```sh
export HEMATITE_HOME="$(mktemp -d)"
hematite plugin enable "$HOME/Downloads/main.js"
hematite plugin list
hematite new List --stdin <<'END'
Zebra
Ant
Ant
END
hematite plugin preview permute-unique
hematite --show plugin run sort-alphabetically 1 3
hematite read
hematite undo
hematite plugin disable
hematite quit
```

The accepted file is 6,556 bytes. Its SHA-256 digest is `7f2c18028dc325b5d41c425bd91a3be350a00ca907f7988a8f6d50aa75f1ad8e`. The installer copies it into the selected profile. The adapter verifies the source again before execution. Disabling hides the actions and stops execution. It leaves the local copy in place.

## Scope

The adapter supplies the part of the Obsidian command and editor interface needed by this release. It exposes an in-memory string and accepts the plugin’s edit. Hematite owns the filesystem write and the editor’s undo record. There is no arbitrary package loader, Node API or DOM.

| Action | Command ID after `plugin run` |
| --- | --- |
| Alphabetical order | `sort-alphabetically` |
| Order with checkboxes | `sort-alphabetically-with-checkboxes` |
| Order by length | `sort-length` |
| Reverse | `permute-reverse` |
| Shuffle | `permute-shuffle` |
| Remove duplicate lines | `permute-unique` |

Select text in an editable page or specify inclusive line numbers starting at one. With neither, the command applies to the whole body. YAML frontmatter is excluded. Read-only mode blocks changes. Preview first when order matters.

The [acceptance suite](../tests/workspace.py) checks real transformations, preserved metadata, selection, Undo and rejection of changed bytes when `HEMATITE_SORT_PLUGIN` points to the pinned release. Without that optional file the suite checks rejection of an unknown module. The plugin is never bundled.
