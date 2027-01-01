# Save a checkpoint

**Story:** P1 and P2 want to preserve and compare a note with its previous state. (J3)

```mermaid
flowchart TD
  O[Changes to keep] --> P[Inspect status and exclusions]
  P --> Q{Ready?}
  Q -->|Yes| R[Commit locally]
  Q -->|No| S[Keep edits]
  R --> H[Choose a revision of the active note]
  H --> T[Inspect previous text]
  T --> U{Safe to restore?}
  U -->|Yes| V[Restore into working tree]
  U -->|No| S
```

## Must hold

- No implicit remote operations. Keep unrelated staged edits intact.
