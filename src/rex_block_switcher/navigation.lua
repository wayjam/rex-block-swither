local M = {}

local directions = { h = "left", j = "down", k = "up", l = "right" }
local arrows = { left = true, right = true, up = true, down = true }
local shortcuts = {
  ["/"] = "search", ["?"] = "help", [":"] = "actions", q = "close", r = "refresh",
  home = "first", g = "first", ["end"] = "last", G = "last", ["shift+g"] = "last",
  ["["] = "scroll_up", ["]"] = "scroll_down",
}

function M.command(c, event)
  local key, text = event.key, event.text
  local escape = key == "escape" or key == "esc"
  if c.mode == "help" then
    if escape or key == "?" or text == "?" or key == "q" then return "dismiss" end
    return
  end
  if escape then
    if c.mode ~= "browse" then return "browse" end
    if c.zoom then return "zoom" end
    if c.query ~= "" then return "clear" end
    return "close"
  end
  if key == "tab" then return c.grid and "tree" or "grid" end
  if key == "enter" or key == "return" then return "jump" end
  if c.mode == "search" then
    if key == "backspace" then return "erase" end
    if arrows[key] then
      if c.grid or key == "up" or key == "down" then return key end
      return
    end
    if not text or text == "" then text = #key == 1 and key or "" end
    if text ~= "" and not text:find("[%z\1-\31\127]") then return "insert", text end
    return
  end
  key = directions[key] or key
  if key == "p" and not c.grid then return c.mode == "preview" and "browse" or "preview" end
  if c.mode == "preview" then
    if key == "down" then return "scroll_down" end
    if key == "up" then return "scroll_up" end
    if key == "left" then return "browse" end
    if key == "right" then return end
  end
  if arrows[key] then return key end
  if c.grid and (key == "space" or text == " ") then return "zoom" end
  return shortcuts[text] or shortcuts[key]
end

function M.move_grid(c, direction)
  local row = c.rows[c.index]
  if not row or not row.band then return end
  local bands = c.layout.bands
  if direction == "left" then
    if row.col > 0 then c.index = c.index - 1 end
  elseif direction == "right" then
    if row.col + 1 < bands[row.band].count then c.index = c.index + 1 end
  else
    local band = bands[row.band + (direction == "up" and -1 or 1)]
    if band then c.index = band.first + math.min(row.col, band.count - 1) end
  end
end

return M
