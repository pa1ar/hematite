# Find related notes

**Story:** P1 wants to follow a connection while keeping a reference open. P2 needs the same paths from the terminal. (J2)

```mermaid
flowchart TD
  D[Another editor updates the vault] --> H
  H[Find a note] --> I[Switcher or Navigator]
  I --> J{Matches?}
  J -->|No| K[Clear the filter]
  K --> I
  J -->|Yes| L[Open note]
  L --> M[Follow links in graph or compare properties in Bases]
  L -->|Local graph| LG[Keep a graph in either sidebar]
  LG -->|Focus changes or app reopens| LC{Note visible?}
  LC -->|No| I
  LC -->|Yes| LD{Connected notes?}
  LD -->|None| N
  LD -->|Yes| LE[Show the note and its neighbors]
  LE -->|Click a neighbor| L
  LE -->|Open in pane| M
  LE -->|Remove tab| N
  LE -->|Missing target| I
  L --> N1[Drag to a folder or choose Move note]
  N1 --> N2{Confirm destination and link edits?}
  N2 -->|Yes| N3[Move note and repair affected wiki links]
  N2 -->|Cancel| N
  I -->|Cancel| N[Return to editor]
```

## Must hold

- File changes outside the app reach the note index. An unsaved draft blocks an automatic refresh until it is safe.
- Docking keeps the editor contents and focus. Moving the tab leaves one copy in the chosen sidebar.
- The focused note wins. If a web page or Base has focus, use the visible note beside it. Following a neighbor keeps the reference open.
- The sidebar and the [terminal](../terminal.md) use the same direct neighbors. Unresolved links stay in Links.
- A destination cannot replace another file. Previewing a move writes nothing.
- Filtering is reversible. Inspecting a link or table must not change a note.
