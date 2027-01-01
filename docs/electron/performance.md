# First open on an M5 Max

Five launches per app with alternating launch order on 30 December 2026. Each run used a fresh profile and a new local copy of 14 Fieldwork notes plus 986 short linked logs. Files were just written and likely in the OS cache. Obsidian 1.16.2 used stock settings. Marrow used Electron 45.8.3 with the release Blood engine and the pinned plugin. The measurements preceded packaging and the final cursor and dialog fixes.

| Median | Marrow | Obsidian |
| --- | ---: | ---: |
| Workspace reported ready | 289 ms | 422 ms |
| Target note editable with index available | 301 ms | 666 ms |
| Switch note, including two animation frames | 26.7 ms | 26.7 ms |
| Process tree RSS after 1.2 seconds | 461 MiB | 591 MiB |

Startup includes process launch and debugger attachment. The workspace signals differ. Marrow has already parsed all notes at first render. Obsidian reports layout ready before all metadata is available. The second row waits for the same passage in the source editor and all 1,000 parsed notes in Marrow or 1,000 resolved-link cache entries in Obsidian. Obsidian does more indexing and editor work. This comparison cannot isolate the effect of Blood.

Switches use programmatic file opens with content verification. There were 20 per run. Frame timing limits resolution. The 95th percentiles were 26.9 ms and 28 ms respectively. RSS sums the process tree and can double-count shared pages. It measures neither private memory nor peak use.

The [raw results](bench.json) are from the earlier Electron project. The [current benchmark](../performance.md) measures the native app.
