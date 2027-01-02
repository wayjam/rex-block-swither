local M = {}
local choices = {
  { id = "jump", label = "Switch" },
  { id = "rename", label = "Rename" },
  { id = "new", label = "New window" },
}

local function filter(s)
  s.rows, s.index = {}, 1
  for _, choice in ipairs(choices) do
    if choice.id == "jump" or s.item.kind ~= "Host" then
      local label = s.item.kind == "Host" and "Expand host" or choice.label
      local score, hits = s.matches.score(s.text, label)
      if score then s.rows[#s.rows + 1] = { id = choice.id, label = label, hits = hits } end
    end
  end
end

function M.open(item, matches)
  local session = item
  while session.parent and session.kind ~= "Session" do session = session.parent end
  local s = { item = item, session = session, text = "", matches = matches }
  filter(s)
  return s
end

local function activate(s)
  if s.intent then
    if s.intent == "rename" and not s.text:match("%S") then return end
    return s.intent, s.text:match("%S") and s.text or nil
  end
  local row = s.rows[s.index]
  if not row then return end
  if row.id == "jump" then return "jump" end
  s.intent, s.text = row.id, ""
end

function M.key(s, event)
  local key, text = event.key, event.text
  if key == "escape" or key == "esc" then
    if not s.intent and s.text == "" then return "cancel" end
    s.intent, s.text = nil, ""
  elseif key == "enter" or key == "return" then
    return activate(s)
  elseif key == "up" or key == "down" then
    if not s.intent then s.index = math.max(1, math.min(#s.rows, s.index + (key == "up" and -1 or 1))) end
    return
  elseif key == "backspace" then
    s.text = s.text:sub(1, (utf8.offset(s.text, -1) or 1) - 1)
  else
    if not text or text == "" then text = #key == 1 and key or "" end
    if text == "" or text:find("%c") or utf8.len(s.text .. text) > 128 then return end
    s.text = s.text .. text
  end
  if not s.intent then filter(s) end
end

function M.mouse(s, ev)
  local rect = s.rect
  if not rect then return end
  if ev.kind == "wheel" then return M.key(s, { key = ev.dy > 0 and "down" or "up" }) end
  if ev.kind ~= "press" or ev.button ~= "left" then return end
  local dx, dy = ev.x - rect.x, ev.y - rect.y
  if dx < 0 or dx >= rect.w or dy < 0 or dy >= 8 then return "cancel" end
  if s.intent then
    if dy == 5 then return activate(s) end
  elseif s.rows[dy - 2] then
    s.index = dy - 2
    return activate(s)
  end
end

function M.draw(frame, s, styles, pulse)
  local w = math.min(48, frame.width - 2)
  local x, y = math.floor((frame.width - w) / 2) + 1, math.floor((frame.height - 8) / 2) + 1
  s.rect = { x = x, y = y, w = w }
  local function line(i, text, style)
    frame:print(x, y + i, (style or styles.panel)("│ " .. rex.text.pad(rex.text.truncate(text, w - 4), w - 4) .. " │"))
  end
  local title = s.intent == "new" and "New window" or s.intent == "rename" and "Rename" or "Actions"
  frame:print(x, y, (pulse and styles.flash or styles.border)("┌ " .. title .. " " .. string.rep("─", w - #title - 4) .. "┐"))
  local target = s.intent == "new" and s.session or s.item
  line(1, target.kind .. " · " .. target.label)
  line(2, (s.intent and "> " or "/ ") .. rex.text.truncate_left(s.text .. "█", w - 6), styles.border)
  for i = 1, 3 do
    local row = not s.intent and s.rows[i]
    if row then
      local style = i == s.index and styles.selected or styles.panel
      line(i + 2, "", style)
      s.matches.print(frame, x + 2, y + 2 + i, w - 4, row.label, row.hits, style, styles.match)
    elseif i == 1 then
      line(3, s.intent == "new" and "Title (optional)" or s.intent and "Enter a new name" or "No matches")
    elseif i == 3 and s.intent then line(5, "Confirm", styles.selected)
    else line(i + 2, "") end
  end
  line(6, "Enter OK  Esc Back", styles.border)
  frame:print(x, y + 7, styles.border("└" .. string.rep("─", w - 2) .. "┘"))
end

return M
