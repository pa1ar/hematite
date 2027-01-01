# Map

Reviewed: 2027-01-01

## Ways in

| From | Who | Lands on | Expects |
| --- | --- | --- | --- |
| App icon | P1 | Workspace | Saved layout or sample vault |
| Command line | P1, P2 | Terminal | Structured result |
| Text files | P2 | Workspace | Live reload |
| iPhone icon | P1 | Phone note | The note they left, offline |

## Places

| Place | For | Main action | Leads to |
| --- | --- | --- | --- |
| Terminal | J1, J2, J3, J4 | Run a command or pair a phone | Workspace, Phone settings, end |
| Workspace | J1, J2 | Edit notes | Switcher, Palette, Web, Settings, Navigator, History, Local graph, Graph, Bases, Properties, end |
| Switcher | J2 | Choose a note | Workspace, back |
| Palette | J1 | Find and run an action | Workspace, Commands, Templates, back |
| Commands | J1 | Invoke a named layout or an installed editor action | Workspace, back |
| Web | J1 | Read a reference and interact with a page | Workspace, back |
| Settings | J1 | Edit preferences | Workspace, back |
| Navigator | J2 | Browse a folder or tag | Move note, Workspace, back |
| Move note | J2 | Confirm the path and linked note changes | Workspace, back |
| History | J3 | Checkpoint local changes | Versions, Workspace, back |
| Versions | J3 | Inspect a saved note and choose whether to restore it | Workspace, back |
| Templates | J1 | Insert a reusable note from the vault | Workspace, back |
| Graph | J2 | Follow a connection | Workspace, back |
| Local graph | J2 | Explore the focused note in a sidebar | Workspace, Switcher, Graph, back |
| Bases | J2 | Filter a table | Workspace, Properties, back |
| Properties | J2 | Edit metadata | Workspace, back |
| Phone note | J4 | Read or edit the text and its properties in place | Phone commands, Phone slash menu, Phone files, Phone links, Phone tabs, Phone switcher, end |
| Phone commands | J4 | Pull down, then run any action or insert a template | Phone note, Phone switcher, Phone settings, back |
| Phone slash menu | J4 | Insert a template, a block or, after `[[`, a link at the cursor | Phone note, back |
| Phone files | J4 | Browse files, bookmarks, tags and properties, or search, in the left sidebar | Phone note, Phone vaults, Phone settings, back |
| Phone vaults | J4 | Open, add or delete a vault | Phone files, back |
| Phone links | J4 | Follow backlinks, links, the outline or a calendar day in the right sidebar | Phone note, Phone settings, back |
| Phone tabs | J4 | Change, close or add a tab | Phone note, back |
| Phone switcher | J4 | Find or create a note by name | Phone note, back |
| Phone settings | J4 | Pair, check encryption and sync, pick a theme, set up daily notes, templates and pins | Phone vaults, Phone note, back |

## Reach

Proposed targets for frequent actions. Frequency assumed.

| Action | For | How often | Starts at | Steps | Target |
| --- | --- | --- | --- | --- | --- |
| Prepare a split | P2 | daily | Terminal | 1 | 1 |
| Switch notes | P1 | hourly | Workspace | 3 | 3 |
| Follow a neighbor | P1 | hourly | Local graph | 1 | 1 |
| Change view | P1 | daily | Workspace | 1 | 2 |
| Open settings | P1 | weekly | Workspace | 1 | 2 |
| Save a revision | P1 | daily | History | 3 | 4 |
| Read another note on the phone | P1 | daily | Phone note | 2 | 2 |
| Edit the open note on the phone | P1 | daily | Phone note | 1 | 1 |
| Start a note on the phone | P1 | daily | Phone note | 1 | 1 |
| Insert a template on the phone | P1 | daily | Phone note | 2 | 2 |
| Open today's daily note on the phone | P1 | daily | Phone note | 2 | 2 |
| Sync by hand | P2 | daily | Terminal | 1 | 1 |
