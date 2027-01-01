# Properties and Bases

Open [a table](shots/bases.png) from the ribbon or a terminal. The native [query engine](../engine/bases.blood) reads a subset of [Obsidian’s Base syntax](https://obsidian.md/help/bases/syntax). A saved Base is a YAML file inside the vault. Each row points to Markdown. Editing a property cell updates that note’s frontmatter.

```sh
hematite property set status Editing "The sound of ice"
hematite base new "Field notes" --stdin <<'END'
properties:
  file.name:
    displayName: Field note
views:
  - type: table
    name: Overview
    order: [file.name, status, file.backlinks]
  - type: table
    name: Linked
    filters: file.hasLink(this.file)
    order: [file.name, file.folder]
END
hematite base views
hematite base context "The sound of ice"
hematite base view Linked
hematite base rows
hematite base view Overview
hematite base filter 'status == "Editing"'
hematite base sort status asc
hematite base source
```

## Views

- `base open` gives an unsaved table of all Markdown notes.
- `base list` finds saved Bases.
- `base open "Field notes.base"` selects the first table view in the file.
- `base view NAME` switches to another named table and clears temporary sorting and filtering.
- `base context NOTE` points `this.file` at a note. Clear the argument to restore the Base file as context.
- `base filter EXPR` narrows the file’s filters with an expression. A plain word identifies a property.
- `base rows` returns the table. The paths in `data.paths` correspond to `data.rows` by index.
- `base page N` changes the visible page. Page numbers start at zero.
- `base source --stdin` validates a replacement before writing. Add the expected old YAML as the final argument to reject a stale replacement.
- `panel base-source` opens the live YAML editor. This requires a saved Base.

## Property edits

`property list [note]` reads a note’s fields. `property set key value [note]` changes one. `property remove key [note]` removes one. Property names ignore case. Lists use `a, b`. Put items containing commas in a quoted array such as `["Doe, Jane", "Bo"]`. The fields `tags`, `aliases` and `cssclasses` are always lists.

Edits preserve unrelated lines and the note body. The writer refuses ambiguous frontmatter, including duplicate keys, nested values, multiline blocks, anchors, commented lists and missing closing fences.

## Expression support

| Area | Implemented subset |
| --- | --- |
| YAML sections | `filters`, `formulas`, `properties` with display names, `views` |
| Tables | `name`, `filters`, `order`, `sort`, `limit`, `groupBy`, `groupOrder` |
| Logic | Nested `and`, `or` and `not`, comparisons, arithmetic, brackets and list indexes |
| File fields | `name`, `basename`, `path`, `folder`, `ext`, `size`, `mtime` in UTC, `tags`, `links`, `backlinks` |
| File functions | `hasTag`, `hasLink`, `inFolder`, `hasProperty` |
| Context | `this.file`, `this.file.name` and note properties through `this.note` |
| Global functions | `if`, `list`, `link`, `date`, `number`, `min`, `max` |
| Values | String matching, replacement, joining, conversion, emptiness, uniqueness, rounding, numeric formatting and date components |

## Limits

Only table views render. Groups affect ordering and row visibility without separate headings. Attachments are excluded. Column dimensions and summaries are ignored. Unsupported expressions include `file.embeds`, `file.ctime`, `file.properties`, date arithmetic, regular expressions and higher-order list operations. The parser rejects unsupported YAML structures. Functions applied to an incompatible type may give empty values. Some string comparisons fold ASCII case only.
