# Carry the notebook

**Story:** P1 is away from the Mac and wants to read or add to the same notes, with or without a signal. (J4)

```mermaid
flowchart TD
  A[Thought away from the Mac] --> B[Open the iPhone app]
  B --> C{Set up?}
  C -->|No| D[Sample notes, all actions work]
  D --> D1[Mac creates an encrypted pairing or imports a recovery file]
  D1 --> E[Left sidebar, gear, paste the setup from the Mac]
  E -->|Cancel| D
  E -->|Refused| F[Reason shown, try again]
  F --> E
  E -->|Accepted| G[Own notes arrive in a separate folder]
  C -->|Yes| H[Last note, or another from the sidebar, tabs or switcher]
  G --> H
  H --> I[Read, tick a task, follow a link or backlink]
  H --> Q[Pull down for any command, pinned ones first]
  Q --> J
  Q --> H
  H --> J[Tap the text or a property to edit, slash for blocks, two brackets for links, plus to create]
  J --> K[(Saved on the iPhone)]
  I --> K
  K --> L{Server reachable?}
  L -->|No| M[Offline shown, keep working]
  M -->|Later| L
  L -->|Yes| V{Encrypted records verified?}
  V -->|No| W[Keep local copy and check credentials or restore storage]
  W --> L
  V -->|Yes| N{Changed on both sides?}
  N -->|No| O[Same note on the Mac]
  N -->|Yes| P[Both versions kept and listed in Settings]
  P --> H
```

## Must hold

- Every action works without a network. Saving never waits for one.
- No sync step discards text. A collision keeps both notes, a deletion keeps a copy on each device.
- A new note needs no name first. Its title is the file name, and renaming repairs links to it.
- Opening another note, tab, vault or sidebar saves the draft first.
- Sample notes never mix with synced ones. One vault syncs, and opening another leaves it untouched.
- A command has one name in the pane, the slash menu and the keyboard panels.
- Names, values, types and links of properties are typed in their card, never on another page. Editing changes only their own lines.
- Reading and writing are one page. A tap, the keyboard or a sync never moves the line being read. Only a cursor the keyboard would cover scrolls.
- Going back to a note returns to where it was left.
- New pairings use end-to-end encryption. The phone labels older plaintext connections.
- Key and token stay out of command replies. The iPhone uses its Keychain. The Mac uses private files.
- Losing the key stops encrypted sync. Use the private recovery file or pair again from the Mac.
- Mac, iPhone and [terminal](../sync.md) use the same search, link and collision rules.
