# Rex Block Switcher

Browse and preview the sessions, windows, and blocks on this Rex Server and on the other hosts in `rex hosts`. Requires Rex 1.1 with API revision 69 or later.

Install with [rexipe](https://github.com/wayjam/rexipe):

```sh
rexipe add git:git@github.com:wayjam/rex-block-swither.git
```

Open **Switch Session / Window / Block…** from the Rex Command Palette. To open it with your own prefix, add a binding to `init.lua`. This example uses `Ctrl+a`, then `s`.

```lua
rex.bind("ctrl+a>s", "rex_block_switcher_open")
```

| Key | Action |
|---|---|
| `↑` / `↓`, `j` / `k` | Move through the tree or the filtered list |
| `←` / `→`, `h` / `l` | Collapse or expand |
| `/` | Start fuzzy search |
| `[` / `]` | Scroll the preview |
| `r` | Refresh the tree and preview |
| `Enter` | Jump to the selected session, window, or block |
| `Esc` | Clear the filter, or close when the filter is empty |
| `q` | Close and return to the original focus |

While search is open, typed characters extend the query. `Backspace` deletes one character, `↑` / `↓` move the selection, `Enter` jumps, and `Esc` returns to the tree and keeps the filter. Matches are sessions, windows, and blocks. Each match shows its window and session.

| Mouse | Action |
|---|---|
| Click the search row | Start fuzzy search |
| Click a tree row | Select it |
| Click the fold glyph | Collapse or expand that row |
| Double-click a tree row | Jump to it |
| Wheel over the tree | Move the selection |
| Wheel over the preview | Scroll the preview |
| Click a pane in a window preview | Select that block |
| Double-click a pane | Jump to that block |

`*` marks the starting location. `[Z]` marks a zoomed pane. Moving through the tree updates the preview without changing focus. A block row previews that block. A window or session row previews the window, and a window with more than one visible block draws each block in its layout rectangle. Minimized floating layers stay out of that preview. When screen capture is unavailable, the preview shows the block name and flavor. Cross-session jumps use the connected Rex client that opened the switcher.

When `rex hosts` lists other servers, the tree starts with a Host row for localhost and one row for each other host. A host that is the same machine as an earlier row is left out. An unreachable host stays in the tree with its error and no children. Enter or a double-click on a Host row expands it. A jump to another host uses the Rex app whose label matches the app that opened the switcher. If that app is not connected to the host, the switcher asks it to connect, then selects the session on that host.
