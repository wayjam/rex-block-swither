# Rex Block Switcher

Browse and preview the sessions, windows, and blocks on the current Rex Server. Requires Rex 1.1 with API revision 69 or later.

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
| `↑` / `↓`, `j` / `k` | Move through the tree |
| `←` / `→`, `h` / `l` | Collapse or expand |
| `[` / `]` | Scroll the preview |
| `r` | Refresh the tree and preview |
| `Enter` | Jump to the selected session, window, or block |
| `Esc` / `q` | Close and return to the original focus |

`*` marks the starting location. Moving through the tree updates the preview without changing focus. Session and window rows preview their focused block. When screen capture is unavailable, the preview shows the block name and flavor. Cross-session jumps use the connected Rex client that opened the switcher.
