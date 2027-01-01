# Obsidian compatibility

The [native workspace](../../README.md) runs one [verified editor extension](../extensions.md). Expand compatibility only against fixtures with observable behavior.

1. Add durable draft journals and crash-safe recovery for multi-file moves. Conflict copies and local Git history currently require an explicit action.
2. Extend Markdown support to embedded notes, block references and attached media. Cover multiline code spans before expanding link repair to more syntax.
3. Support independent tab stacks and additional split directions beyond the current two panes.
4. Add more Base view types and close the [expression gaps](../bases.md).
5. Extend the native theme reader with more Obsidian variables and reusable theme files. Imported themes currently depend on selectors the Mac app does not have.
6. Test another real command plugin. Isolate any untrusted extension in a restricted helper before allowing user-supplied packages. DOM and Node plugins still require substantial host APIs.
7. Compare Notebook Navigator folders, tags, sorting and shortcuts with the upstream community plugin. The current native mode does not read its settings.
8. Track remaining [Obsidian core plugins](https://help.obsidian.md/plugins), including Canvas, bookmarks beyond pins, slides and audio recording.
9. Measure a large, changing vault with an active website and include WebKit helper memory separately. The [current benchmark](../performance.md) measures local notes.
