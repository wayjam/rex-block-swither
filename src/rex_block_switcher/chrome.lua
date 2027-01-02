local M = {}
local styles = {
  title = rex.tui.style{ fg = "#62c8d1", bold = true },
  focus = rex.tui.style{ fg = "#93d5a0", bold = true },
  match = rex.tui.style{ fg = "#ffda86", bg = "#453923", bold = true },
  selected = rex.tui.style{ fg = "#ffffff", bg = "#284d63", bold = true },
  dim = rex.tui.style{ fg = "#a0a8b4" },
  warning = rex.tui.style{ fg = "#ffbd73" },
  flash = rex.tui.style{ fg = "#0f1b24", bg = "#62c8d1", bold = true },
  panel = rex.tui.style{ fg = "#d0e0e8", bg = "#12212b" },
  border = rex.tui.style{ fg = "#62c8d1", bg = "#12212b", bold = true },
}
M.styles = styles

function M.header(frame, c)
  local tabs = {}
  c.layout.tabs = tabs
  local active = c.palette and "actions" or c.mode == "help" and "help" or c.grid and "grid" or "tree"
  local function tab(name, x, text)
    local style = name == active and (c.pulse and styles.flash or styles.selected) or styles.dim
    tabs[name] = { x = x, y = 1, w = #text, h = 1 }
    frame:print(x, 1, style(text))
  end
  tab("tree", 2, " Tree ")
  tab("grid", 9, " Grid ")
  tab("help", 16, " ? ")
  local edge = 20
  if frame.width >= 40 then
    tab("actions", 20, " : Actions ")
    edge = 32
  end
  local count = #c.rows
  local meta = (count > 0 and c.index or 0) .. "/" .. count
  if c.zoom then meta = "Zoom  " .. meta end
  if c.pending_hosts > 0 then meta = "Loading hosts " .. c.pending_hosts .. "  " .. meta end
  if c.loading then meta = "Loading…" end
  if c.offline > 0 then meta = c.offline .. " offline  " .. meta end
  meta = rex.text.truncate(meta, frame.width - edge)
  frame:print(frame.width - rex.text.width(meta), 1, styles.dim(meta))
end

local hints = {
  search = "Search  Esc Keep filter  Enter Jump  Tab View  Backspace Delete",
  preview = "Preview  j/k Scroll  Esc Back  Tab Grid  ? Help",
  help = "Help  Esc Close",
  grid = "Tab Tree  Space Zoom  / Search  hjkl Move  Enter Jump  ? Help  r Refresh",
  tree = "Tab Grid  p Preview  / Search  ↑↓ Move  ←→ Fold  Enter Jump  ? Help  r Refresh",
}

function M.footer(frame, c, item)
  local w, h = frame.width - 2, frame.height
  local status = item and (item.kind .. " · " .. item.label) or ""
  local style = styles.dim
  if c.error or c.jumping or c.saving then
    status, style = tostring(c.error or c.saving or "Switching…"):gsub("%c", " "), styles.warning
  end
  frame:print(2, h - 1, style(rex.text.truncate(status, w)))
  local hint = hints[c.mode] or hints[c.grid and "grid" or "tree"]
  if c.mode == "browse" and c.zoom then hint = "Esc Back  Space Restore  [ ] Scroll  Enter Jump" end
  if c.palette then hint = "Enter Confirm  Esc Back" end
  frame:print(2, h, styles.title(rex.text.truncate(hint, w)))
end

local common = { ":       Actions", "Tab     Tree / Grid", "/       Search", "Enter   Jump", "r       Refresh", "g / G   First / last", "[ ]     Scroll preview", "q       Close" }
function M.help(frame, c)
  local w, h = math.min(frame.width - 2, 42), math.min(frame.height, #common + 6)
  local x, y = math.floor((frame.width - w) / 2) + 1, math.floor((frame.height - h) / 2) + 1
  c.layout.help = { x = x, y = y, w = w, h = h }
  local function line(offset, text, style)
    frame:print(x, y + offset, style("│" .. rex.text.pad(rex.text.truncate(" " .. text, w - 2), w - 2) .. "│"))
  end
  local heading = c.pulse and styles.flash or styles.border
  frame:print(x, y, heading("┌ Shortcuts " .. string.rep("─", w - 13) .. "┐"))
  line(1, c.grid and "hjkl    Move card" or "j / k   Move row", styles.panel)
  line(2, c.grid and "Space   Zoom / restore" or "h / l   Fold / expand", styles.panel)
  line(3, c.grid and "Wheel   Move or scroll" or "p       Preview focus", styles.panel)
  for i = 1, h - 6 do line(i + 3, common[i], styles.panel) end
  line(h - 2, "Esc / ? Close help", styles.border)
  frame:print(x, y + h - 1, styles.border("└" .. string.rep("─", w - 2) .. "┘"))
end

return M
