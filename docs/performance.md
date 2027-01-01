# Opening a thousand notes on an M5 Max

These measurements predate the rename from Spicule to Hematite. The results are unchanged.

**Hematite 0.2.0 reached first display in 194 ms and used 120.5 MiB of resident memory** in the notes-only test. These are medians over five launches. The sample vault contains [14 Fieldwork notes](../Fieldwork/) and 986 linked logs. Each run creates a clean local profile and fresh files. The file contents are likely in the operating system cache.

| Build | Ready signal | RSS after 1.2 s | Date |
| --- | ---: | ---: | --- |
| [Hematite 0.2.0](workspace-benchmark.json) | 194 ms | 120.5 MiB | 31 Dec 2026 |
| [Hematite 0.1](native.json) | 149 ms | 110.5 MiB | 30 Dec 2026 |
| [Original Electron prototype](electron/bench.json) | 301 ms | 461 MiB | 30 Dec 2026 |
| [Obsidian 1.16.2](electron/bench.json) | 666 ms | 591 MiB | 30 Dec 2026 |

The [native runner](../bench.py) starts timing just before spawning the packaged executable. The app scans Markdown, builds the window and calls AppKit display before it prints `ready`. The test confirms that the index contains 1,000 notes after sampling RSS. Startup ranged from 190 to 197 ms. A separate CLI process querying the live quick switcher for `Log 500` took a median 82 ms end to end. That includes process launch and the command channel. It does not measure keyboard latency.

The [earlier comparison](electron/performance.md) on this machine included debugger attachment. Obsidian’s layout signal arrived after 422 ms. Its 666 ms figure waits for an editable target and 1,000 entries in the resolved-link cache. Hematite computes links for the active view and implements fewer features. The measurements describe each tested build and harness. They do not isolate the effect of using Blood.

The native sample measures a single process with no website open and no optional extension. A website starts WebKit helpers. No web workload was included in these numbers. The previous Electron and Obsidian runs sum process RSS, which can count shared pages more than once. RSS is neither peak nor private memory.

The ad hoc signed Hematite bundle occupied 1,704 KiB on disk including the example vault. It uses the system frameworks already on the Mac.

```sh
python3 bench.py
```

## The iPhone and sync, 1 Jan 2027

1,000 notes, 857 KiB of text, release build in the iPhone 18 Pro **simulator** on the same M5 Max. A physical phone will be slower. Medians of 21 runs, single runs for opening and rechecking the folder. Run `tests/ios.py` to repeat.

| On the iPhone | Time |
| --- | ---: |
| Open the folder, hash and index every note | 38 ms |
| Recheck an unchanged folder | 4.7 ms |
| Index 1,000 notes in Blood | 1.9 ms |
| Search, few matches | 0.06 ms in Blood, 13 ms in plain Swift |
| Search, all 1,000 match | 0.68 ms in Blood, 1.5 ms in plain Swift |
| Links and headings of one note | 0.12 ms |
| Decide a sync of 1,000 unchanged notes | 3.2 ms |
| Smallest call into Blood | under 1 µs |

The Swift search is the obvious `lowercased().contains` over the same texts with the same results. Most of the gap comes from the Blood index keeping lowercase text ready and from Swift's Unicode string handling. A tuned Swift index could close it. Both are fast enough at this size, so shared behavior is the better reason to use Blood here.

| Sync with 14 notes, service on the same Mac | Time |
| --- | ---: |
| `hematite sync`, nothing changed | 20 ms |
| `hematite sync`, one edit | 36 ms |
| List 1,100 notes from the service | 11 to 22 ms |

The static library is 1.24 MB per platform. The installed app is 2.2 MB. The local service uses about 460 MiB of resident memory, nearly all of it Wrangler and its runtime. The Worker itself is 5.9 KiB.

See [acceptance evidence](QA/) for functional checks. The archived runs are retained separately so a new measurement never replaces the historical comparison.
