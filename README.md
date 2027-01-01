# Hematite

An experimental Markdown notebook for Mac and iPhone. Both apps work offline and build independently from a shared [Blood](https://blood-lang.org/) engine.

```text
                   Blood engine
       Markdown, search, links, sync rules
                        │
           ┌────────────┴────────────┐
         macOS                      iOS
    Blood + AppKit            SwiftUI + Blood
```

The iPhone app links the [engine](engine/mobile.blood) as a static library. The Mac app doubles as a CLI. This command opens a [note beside a website](docs/guide.md#write-beside-a-website).

```sh
hematite --show run research "Note taking" 1ar.io
```

Try the [sample vault](Fieldwork/) first. Edits write directly to your files.

[Build and test](docs/guide.md#build-and-verify) / [Mac](docs/guide.md#the-workspace) / [iPhone](docs/guide.md#on-an-iphone) / [CLI](docs/terminal.md) / [Experimental sync](docs/sync.md) / [Limitations](docs/guide.md#experimental-boundaries) / [MIT](LICENSE)
