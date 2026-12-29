local FLAVOR = "com.rex-block-switcher.switcher"
local styles = {
  title = rex.tui.style{ fg = "#62c8d1", bold = true },
  selected = rex.tui.style{ fg = "#ffffff", bg = "#284d63", bold = true },
  dim = rex.tui.style{ fg = "#a0a8b4" },
  warning = rex.tui.style{ fg = "#ffbd73" },
}

local function clean(text)
  if type(text) ~= "string" then return "" end
  return (text:gsub("[%z\1-\31\127]", " "))
end

local function label(value, fallback)
  local text = clean(value)
  return text:match("%S") and text or fallback
end

local function node(kind, id, name, parent)
  local result = { kind = kind, id = id, label = name, parent = parent, children = {} }
  if parent then parent.children[#parent.children + 1] = result end
  return result
end

local function snapshot(self)
  local list, err = rex.call("session.list", {})
  if not list then return nil, err end
  local roots, by_id = {}, {}
  for _, info in ipairs(list.sessions or {}) do
    local sid = info.session_id
    local view, view_error = rex.call("session.view", { session_id = sid })
    local session = node("Session", sid, label(view and view.label or info.label, "Session " .. (#roots + 1)))
    session.active_window_id = view and view.active_window_id
    session.error = view_error
    roots[#roots + 1], by_id[sid] = session, session
    for wi, raw_window in ipairs(view and view.windows or {}) do
      local wid = raw_window.window_id
      local window = node("Window", wid, label(raw_window.label, "Window " .. wi), session)
      window.focused_block_id = raw_window.focused_block_id
      by_id[wid] = window
      for _, layer in ipairs(raw_window.layers or {}) do
        for _, raw_block in ipairs(layer.blocks or {}) do
          if raw_block.flavor ~= FLAVOR and raw_block.block_id ~= self.id then
            local bid = raw_block.block_id
            local block = node("Block", bid, label(raw_block.label, "Block " .. (#window.children + 1)), window)
            block.flavor = raw_block.flavor
            by_id[bid] = block
          end
        end
      end
    end
  end
  return { roots = roots, by_id = by_id }
end

local function preview_target(model, item, origin)
  if item.kind == "Session" then
    item = model.by_id[item.active_window_id] or item.children[1]
  end
  if item and item.kind == "Window" then
    local focused = model.by_id[item.focused_block_id] or model.by_id[origin]
    item = focused and focused.parent == item and focused or item.children[1]
  end
  return item
end

local function preview(self)
  local c = self.cache
  c.preview_request = c.preview_request + 1
  local request = c.preview_request
  local selected = c.rows[c.index]
  local target = selected and preview_target(c.model, selected.item, c.origin_block)
  c.preview_target, c.preview_lines, c.preview_scroll = target, nil, 0
  c.preview_note = target and "Loading preview…" or "No block to preview"
  if not target then return end

  rex.after(0.035, function()
    if c.closed or c.preview_request ~= request then return end
    local result = rex.call("block.method", {
      session_id = target.parent.parent.id,
      block_id = target.id,
      method = "format",
      args = {
        format = "text", trim = true, max_bytes = 16384,
        area = { from = { tag = "active", x = 0, y = 0 } },
      },
    })
    local content = result and result.content
    local note = result and "Screen is empty" or "Screen preview unavailable"
    if c.closed or c.preview_request ~= request then return end
    local lines = {}
    if type(content) == "string" and content:match("%S") then
      for line in (content .. "\n"):gmatch("([^\n]*)\n") do
        lines[#lines + 1] = clean(line)
      end
    end
    c.preview_lines, c.preview_note = lines, note
    self:redraw()
  end)
end

local function rebuild(self, selected_id)
  local c = self.cache
  local rows, index = {}, nil
  local function walk(item, depth)
    rows[#rows + 1] = { item = item, depth = depth }
    if item.id == selected_id then index = #rows end
    if c.expanded[item.id] then
      for _, child in ipairs(item.children) do walk(child, depth + 1) end
    end
  end
  for _, root in ipairs(c.model.roots) do walk(root, 0) end
  c.rows, c.index = rows, index or math.max(1, math.min(c.index, #rows))
  preview(self)
end

local function load(self)
  local c = self.cache
  if c.loading then return end
  c.loading, c.error = true, nil
  self:redraw()
  rex.after(0, function()
    if c.closed then return end
    local model, err = snapshot(self)
    if c.closed then return end
    c.loading = false
    if not model then
      c.error = err or "Could not list sessions"
    else
      local selected = c.rows[c.index]
      local id = selected and selected.item.id
      c.model = model
      if not selected then
        local session = model.by_id[c.origin_session]
        local current = model.by_id[c.origin_block]
        if current and session then
          c.expanded[session.id], c.expanded[current.parent.id] = true, true
        elseif session then
          c.expanded[session.id] = true
        end
        id = current and current.id or session and session.id
      end
      rebuild(self, id)
    end
    self:redraw()
  end)
end

local function jump(self, item)
  local c = self.cache
  c.jumping, c.error = true, nil
  self:redraw()
  rex.after(0, function()
    if c.closed then return end
    local function leave()
      local block = item.kind == "Block" and item or nil
      local window = block and block.parent or (item.kind == "Window" and item or nil)
      local session = window and window.parent or item
      local sid = session.id
      local view, err = rex.call("session.view", { session_id = sid })
      if not view then return nil, err end
      local wid = window and window.id or view.active_window_id
      local target_window, target_layer
      for _, entry in ipairs(view.windows or {}) do
        if entry.window_id == wid then target_window = entry; break end
      end
      if wid and not target_window then return nil, "Window no longer exists. Press r to refresh." end
      if block then
        for _, layer in ipairs(target_window.layers or {}) do
          for _, entry in ipairs(layer.blocks or {}) do
            if entry.block_id == block.id then target_layer = layer; break end
          end
          if target_layer then break end
        end
        if not target_layer then return nil, "Block no longer exists. Press r to refresh." end
      end

      if sid ~= c.origin_session then
        if not c.client_id or not rex.call("client.inspect", { client_id = c.client_id }) then
          return nil, "Opening client disconnected. Reopen from the Rex app to switch sessions."
        end
        local ok, why = rex.call("client.perform", {
          client_id = c.client_id, action = "session.select",
          args = { session_id = sid, window_id = wid }, timeout_ms = 3000,
        })
        if not ok then return nil, why end
      end
      if c.closed then return true end
      if block then
        if target_layer.state == "minimized" then
          local ok, why = rex.call("session.set_layer_state", {
            session_id = sid, layer_id = target_layer.layer_id, state = "normal",
          })
          if not ok then return nil, why end
        end
        return rex.call("session.focus_block", { session_id = sid, block_id = block.id })
      end
      if wid and sid == c.origin_session then
        local ok, why = rex.call("session.focus_window", { session_id = sid, window_id = wid })
        if not ok then return nil, why end
        -- A cancelled or confirmed current-window selection should land on the opener.
        if c.origin_block and target_window.focused_block_id == self.id then
          return rex.call("session.focus_block", { session_id = sid, block_id = c.origin_block })
        end
      end
      return true
    end
    local ok, err = leave()
    if c.closed then return end
    c.jumping = false
    if ok then self:close() else
      c.error = err or "Could not switch target"
      self:redraw()
    end
  end)
end

local function draw_preview(self, frame, x, y, w, h)
  local c = self.cache
  if w < 1 or h < 1 then return end
  local target = c.preview_target
  local title = target and ("Preview · " .. target.label) or "Preview"
  frame:print(x, y, styles.title(rex.text.truncate(title, w)))
  if h < 2 then return end
  local row = c.rows[c.index]
  if row and row.item.error then
    frame:print(x, y + 1, styles.warning(rex.text.truncate(clean(row.item.error), w)))
    return
  end
  if not c.preview_lines or #c.preview_lines == 0 then
    frame:print(x, y + 1, styles.dim(rex.text.truncate(c.preview_note or "Select a target", w)))
    if target and target.flavor and h > 2 then
      frame:print(x, y + 2, styles.dim(rex.text.truncate(clean(target.flavor), w)))
    end
    return
  end
  c.preview_height = h - 1
  c.preview_scroll = math.min(c.preview_scroll, math.max(0, #c.preview_lines - c.preview_height))
  for i = 1, c.preview_height do
    local line = c.preview_lines[i + c.preview_scroll]
    if line then frame:print(x, y + i, rex.text.truncate(line, w)) end
  end
end

local function draw_tree(self, frame, w, h)
  local c = self.cache
  if #c.rows == 0 then
    frame:print(2, 3, styles.dim(rex.text.truncate(c.loading and "Loading sessions…" or "No sessions", w)))
    return
  end
  c.top = math.min(c.top, c.index)
  c.top = math.max(1, c.top, c.index - h + 1)
  local origin = c.model.by_id[c.origin_block]
  for i = 1, h do
    local row = c.rows[c.top + i - 1]
    if not row then break end
    local item = row.item
    local is_current = item.id == c.origin_block or item.id == c.origin_session or (origin and origin.parent == item)
    local glyph = #item.children == 0 and "·" or (c.expanded[item.id] and "▾" or "▸")
    local active = c.top + i - 1 == c.index
    local text = string.format("%s %s%s %s%s", active and ">" or " ", string.rep("  ", row.depth), glyph,
      item.label, is_current and "  *" or "")
    text = rex.text.truncate(text, w)
    frame:print(2, i + 2, active and styles.selected(rex.text.pad(text, w)) or text)
  end
end

rex.block_type{
  name = FLAVOR,
  title = "Block Switcher",
  create = function(self)
    local c = self.cache
    local opts = self.options or {}
    c.origin_session, c.origin_block, c.client_id = opts.session_id, opts.block_id, opts.client_id
    c.rows, c.expanded, c.index, c.top, c.preview_request = {}, {}, 1, 1, 0
    load(self)
  end,
  close = function(self)
    self.cache.closed = true
  end,
  draw = function(self, frame)
    local c, w, h = self.cache, frame.width, frame.height
    if w < 2 or h < 1 then return end
    frame:print(2, 1, styles.title(rex.text.truncate("Session / Window / Block", w - 1)))
    c.small = h < 7 or w < 26
    if c.small then
      if h > 1 then frame:print(2, h, styles.dim(rex.text.truncate("Esc Close · Resize", w - 1))) end
      return
    end
    local body = h - 4
    if w >= 76 then
      local split = math.min(46, math.floor(w * 0.38))
      draw_tree(self, frame, split - 2, body)
      for y = 2, h - 2 do frame:print(split, y, styles.dim("│")) end
      draw_preview(self, frame, split + 2, 2, w - split - 2, body + 1)
    else
      local tree_height = math.floor(body / 2)
      draw_tree(self, frame, w - 2, tree_height)
      draw_preview(self, frame, 2, tree_height + 3, w - 2, body - tree_height)
    end
    if c.jumping or c.error then
      frame:print(2, h - 1, styles.warning(rex.text.truncate(clean(c.error or "Switching…"), w - 2)))
    elseif c.rows[c.index] then
      local item = c.rows[c.index].item
      frame:print(2, h - 1, styles.dim(rex.text.truncate(item.kind .. " · " .. item.label, w - 2)))
    end
    local hint = w >= 76 and "↑↓ Move   ←→ Fold / Expand   Enter Switch   [ ] Preview   r Refresh   Esc Close"
      or "↑↓ Move  ←→ Fold  Enter Go  Esc Close"
    frame:print(2, h, styles.title(rex.text.truncate(hint, w - 2)))
  end,
  key = function(self, event)
    local c, key = self.cache, event.key
    if c.jumping then return end
    if key == "escape" or key == "esc" or key == "q" then self:close(); return end
    if c.loading or c.small then return end
    if key == "r" then load(self); return end
    local row = c.rows[c.index]
    if not row then return end
    local item = row.item
    local old, previous_rows = c.index, c.rows
    if key == "up" or key == "k" then c.index = math.max(1, old - 1)
    elseif key == "down" or key == "j" then c.index = math.min(#c.rows, old + 1)
    elseif key == "home" or key == "g" then c.index = 1
    elseif key == "end" or key == "G" or key == "shift+g" then c.index = #c.rows
    elseif key == "right" or key == "l" then
      if #item.children > 0 then
        if c.expanded[item.id] then c.index = old + 1
        else c.expanded[item.id] = true; rebuild(self, item.id) end
      end
    elseif key == "left" or key == "h" then
      if c.expanded[item.id] then c.expanded[item.id] = nil; rebuild(self, item.id)
      elseif item.parent then rebuild(self, item.parent.id) end
    elseif key == "enter" or key == "return" then jump(self, item); return
    elseif key == "[" or key == "]" or event.text == "[" or event.text == "]" then
      local delta = (key == "[" or event.text == "[") and -1 or 1
      c.preview_scroll = math.max(0, c.preview_scroll + delta)
    else return end
    if c.index ~= old and c.rows == previous_rows then preview(self) end
    self:redraw()
  end,
}
