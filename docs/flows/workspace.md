# Arrange a workspace

**Story:** P1 and P2 need a note on the left and a site on the right. (J1)

```mermaid
flowchart TD
  A[Need a reference] --> B[Choose note and URL]
  B --> C{Valid and safe to switch?}
  A --> X[Find a saved command in the palette or terminal]
  X --> Y[Supply its parameters]
  A --> R[Pass an ordered command list on stdin]
  R --> S{Action succeeds?}
  S -->|Yes| T[Return its result and continue]
  T --> W{Any commands left?}
  W -->|Yes| S
  W -->|No| Q[Return results in order]
  S -->|No| U[Return the failed step and prior results]
  Y --> C
  X --> Z[Choose an installed editor action]
  Z --> V{Verified plugin and editable note?}
  V -->|Yes| E
  V -->|No| D
  C -->|No| D[Keep draft and report error]
  D --> B
  C -->|Yes| E[Persist layout]
  E --> F[Open side by side]
  F --> L[Inspect the web page and its bounds]
  L --> M[Follow a link or fill the page form]
  M --> N[Read the page and verify the outcome]
  F --> J[Optionally insert a template into the draft]
  J --> K[Verify the expanded Markdown]
  B -->|Cancel| G[Keep current layout]
```

## Must hold

- A batch keeps successful earlier changes. A failure stops subsequent actions.
- Web input stays within the requested web pane. Refuse coordinates outside the pane or behind a panel.
- Editing preferences from disk updates the same workspace. Offline commands work without launching a window.
- Only a deliberately enabled, verified editor extension can process the current note. Opening a vault never loads scripts from it.
- A custom command receives each parameter as a single string. No shell is involved.
