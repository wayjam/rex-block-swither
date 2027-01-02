# Rex Block Switcher

Browse and preview the sessions, windows, and blocks on this Rex Server and on the other hosts in `rex hosts`. Requires Rex 1.1 with API revision 69 or later.

Install with [rexipe](https://github.com/wayjam/rexipe):

```sh
rexipe add --adapter native git:git@github.com:wayjam/rex-block-swither.git
```

Open **Switch Session / Window / Block…** from the Rex Command Palette. To open it with your own prefix, add a binding to `init.lua`. This example uses `Ctrl+a`, then `s`.

```lua
rex.bind("ctrl+a>s", "rex_block_switcher_open")
```

The switcher opens in Tree. Click **Grid** or press `Tab` to change views. The filter stays active. When you return to Tree, the switcher expands the path to the selected window or block.

To start in Grid with Rexipe, add this option to the plugin's section in `plugins.toml`. `min_width` sets the minimum card width in columns. `height` sets the preferred card height in rows.

```toml
opts = { view = "grid", grid = { min_width = 38, height = 12 } }
```

For a manual Lua installation, pass the options to `setup`.

```lua
require("rex_block_switcher").setup({
  view = "grid",
  grid = { min_width = 38, height = 12 },
})
```

| Key | Action |
|---|---|
| `↑` / `↓`, `j` / `k` | Move through the tree or the filtered list. In grid view, move between cards |
| `←` / `→`, `h` / `l` | Collapse or expand. In grid view, move between cards |
| `Tab` | Switch between tree view and grid view |
| `?` | Open shortcuts. Press `Esc` or click outside to dismiss |
| `:` | Open Actions for the selected target |
| `p` | Focus the Tree preview. Scroll with `j` and `k`. Press `Esc` to return to the same row |
| `Space` | Enlarge the selected card. Grid view only |
| `/` | Start fuzzy search |
| `[` / `]` | Scroll the preview |
| `r` | Refresh the tree and preview |
| `Enter` | Jump to the selected session, window, or block |
| `Esc` | Leave the current mode, restore a zoomed card, clear the filter, then close on successive presses |
| `q` | Close and return to the original focus |

While search is open, typed characters extend the query. `Backspace` deletes one character, `↑` / `↓` move the selection, `Enter` jumps, and `Esc` returns to the current view and keeps the filter. In tree view, matches are sessions, windows, and blocks. Each match shows its window and session. In grid view, a match keeps the window card and selects the matching block inside it.

Search highlights matched characters in the path. `S`, `W`, and `B` identify session, window, and block results. Grid headings distinguish local and remote sessions. `>` marks the selection, `*` marks the starting window, and `●` marks a focused block. The header counts pending and offline hosts. Open Tree to see connection errors.

Press `:` or click **Actions**. Type to filter the commands, then press `Enter` or click a command. **Switch** opens the selected target. **Rename** changes its label. **New window** creates a shell in the selected session and selects its card or row. Leave the title blank for an automatic name. Press `Enter` to jump to it. On a host row, the only command is **Expand host**.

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
| Click a grid card or a pane inside it | Select that window or block |
| Double-click a grid card or pane | Jump to that window or block |
| Wheel in grid view | Move between rows or scroll the enlarged card |

`*` marks the starting location. `[Z]` marks a zoomed pane. Moving through the tree updates the preview without changing focus. A block row previews that block. A window or session row previews the window, and a window with more than one visible block draws each block in its layout rectangle. Minimized floating layers stay out of that preview. When screen capture is unavailable, the preview shows the block name and flavor. Cross-session jumps use the connected Rex client that opened the switcher.

Grid view shows one card per window, grouped by host and session. A card draws each visible block in its layout rectangle. Only the cards on screen are captured, and the selected card is captured first. `r` clears those captures and loads them again.

When `rex hosts` lists other servers, the tree starts with a Host row for localhost and one row for each other host. A host that is the same machine as an earlier row is left out. An unreachable host stays in the tree with its error and no children. Enter or a double-click on a Host row expands it. A jump to another host uses the Rex app whose label matches the app that opened the switcher. If that app is not connected to the host, the switcher asks it to connect, then selects the session on that host.
