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
  local host = parent and (parent.kind == "Host" and parent or parent.host) or nil
  local key = host and (host.key .. "/" .. id) or id
  local result = {
    kind = kind, id = id, key = key, label = name, parent = parent, host = host, children = {},
  }
  if parent then parent.children[#parent.children + 1] = result end
  return result
end

local function search_text(item)
  local text
  if item.kind == "Session" then text = item.label
  elseif item.kind == "Window" then text = item.parent.label .. " / " .. item.label
  else text = item.parent.parent.label .. " / " .. item.parent.label .. " / " .. item.label end
  if item.host then return item.host.label .. " / " .. text end
  return text
end

local function breadcrumb(item)
  local text
  if item.kind == "Session" then text = "Session"
  elseif item.kind == "Window" then text = "Window · " .. item.parent.label
  else text = "Block · " .. item.parent.label .. " (" .. item.parent.parent.label .. ")" end
  if item.host then return text .. " · " .. item.host.label end
  return text
end

local function fuzzy_score(query, text)
  if query == "" then return 0 end
  local q, t = query:lower(), text:lower()
  local qi, score, prev, first = 1, 0, 0, nil
  for i = 1, #t do
    if qi <= #q and t:sub(i, i) == q:sub(qi, qi) then
      local bonus = 1
      if i == 1 then
        bonus = bonus + 8
      else
        local before = t:sub(i - 1, i - 1)
        if before == " " or before == "/" or before == "-" or before == "_" or before == "." then
          bonus = bonus + 6
        end
      end
      if prev == i - 1 then bonus = bonus + 4 end
      score = score + bonus
      if not first then first = i end
      prev = i
      qi = qi + 1
    end
  end
  if qi <= #q then return nil end
  return score + (first == 1 and 4 or 0) - #t * 0.01
end

local function layout_rects(layout, rects)
  if type(layout) ~= "table" then return end
  if layout.block_id then
    rects[layout.block_id] = layout.rect
  elseif layout.split then
    layout_rects(layout.split.before, rects)
    layout_rects(layout.split.after, rects)
  end
end

local function grid_rect(bounds, index, count)
  local cols = math.ceil(math.sqrt(count))
  local rows = math.ceil(count / cols)
  local col = (index - 1) % cols
  local row = math.floor((index - 1) / cols)
  local bx, by, bw, bh = bounds[1] or 0, bounds[2] or 0, bounds[3] or 1, bounds[4] or 1
  return { bx + col * bw / cols, by + row * bh / rows, bw / cols, bh / rows }
end

local rex_bin

local function resolve_rex_bin()
  if rex_bin then return rex_bin end
  rex_bin = "rex"
  if type(rex.exec.login_path) ~= "function" then return rex_bin end
  local ok, path = pcall(rex.exec.login_path)
  if not ok or type(path) ~= "string" then return rex_bin end
  for dir in (path .. ":"):gmatch("([^:]*):") do
    if dir ~= "" then
      local candidate = dir .. "/rex"
      local probe = rex.exec{ "test", "-x", candidate }
      if probe and probe.code == 0 then
        rex_bin = candidate
        return rex_bin
      end
    end
  end
  return rex_bin
end

local function remote_command(server, method, args)
  return { resolve_rex_bin(), "-S", server, "--timeout", "6s", "api", "call", method,
    rex.json.encode(args or {}) }
end

local function remote_result(server, result)
  if type(result) ~= "table" then return nil, "Could not run rex" end
  if result.code ~= 0 then
    local err = clean(result.stderr)
    if err == "" then err = "rex exited " .. tostring(result.code) end
    return nil, err
  end
  local decoded, value = pcall(rex.json.decode, result.stdout or "")
  if not decoded or type(value) ~= "table" then return nil, "Could not read the reply from " .. server end
  return value
end

local function remote_call(server, method, args)
  local ran, result = pcall(rex.exec, remote_command(server, method, args))
  if not ran then return nil, clean(tostring(result)) end
  return remote_result(server, result)
end

local function call_on(host, method, args)
  if host and host.server then return remote_call(host.server, method, args) end
  return rex.call(method, args)
end

local function window_key(session, window_id)
  if not window_id then return nil end
  if session.host then return session.host.key .. "/" .. window_id end
  return window_id
end

local function fill_sessions(self, host, roots, by_id, remember)
  local list, err = call_on(host, "session.list", {})
  if not list then return nil, err end
  local parent = host
  for _, info in ipairs(list.sessions or {}) do
    local sid = info.session_id
    local view, view_error = call_on(host, "session.view", { session_id = sid })
    local session = node("Session", sid, label(view and view.label or info.label, "Session " .. (#(parent and parent.children or roots) + 1)), parent)
    session.active_window_id = view and view.active_window_id
    session.error = view_error
    if not parent then roots[#roots + 1] = session end
    by_id[session.key] = session
    remember(session)
    for wi, raw_window in ipairs(view and view.windows or {}) do
      local wid = raw_window.window_id
      local window = node("Window", wid, label(raw_window.label, "Window " .. wi), session)
      window.focused_block_id = raw_window.focused_block_id
      window.zoomed_block_id = raw_window.zoomed_block_id or raw_window.tiled_zoomed_block_id
      window.panes = {}
      by_id[window.key] = window
      remember(window)
      for _, layer in ipairs(raw_window.layers or {}) do
        local rects = {}
        layout_rects(layer.layout, rects)
        local visible = {}
        for _, raw_block in ipairs(layer.blocks or {}) do
          if raw_block.flavor ~= FLAVOR and raw_block.block_id ~= self.id then
            visible[#visible + 1] = raw_block
          end
        end
        for index, raw_block in ipairs(visible) do
          local bid = raw_block.block_id
          local block = node("Block", bid, label(raw_block.label, "Block " .. (#window.children + 1)), window)
          block.flavor = raw_block.flavor
          by_id[block.key] = block
          remember(block)
          if layer.state ~= "minimized" then
            local rect = rects[bid]
            if type(rect) ~= "table" then
              rect = grid_rect(layer.bounds or { 0, 0, 1, 1 }, index, #visible)
            end
            window.panes[#window.panes + 1] = {
              block = block,
              rect = { x = rect[1] or 0, y = rect[2] or 0, w = rect[3] or 1, h = rect[4] or 1 },
              layer_kind = layer.kind or "tiled",
              focused = bid == window.focused_block_id,
              zoomed = bid == window.zoomed_block_id,
            }
          end
        end
      end
    end
  end
  return true
end

local function snapshot(self)
  local roots, by_id, all_items = {}, {}, {}
  local function remember(item)
    item.search_text = search_text(item)
    all_items[#all_items + 1] = item
  end
  local listed = rex.call("hosts.list", {})
  local hosts = listed and listed.hosts or {}
  if #hosts == 0 then
    local ok, err = fill_sessions(self, nil, roots, by_id, remember)
    if not ok then return nil, err end
    return { roots = roots, by_id = by_id, all_items = all_items }
  end

  local local_host = node("Host", "localhost", "localhost")
  local_host.key = "host:localhost"
  roots[1], by_id[local_host.key] = local_host, local_host
  local ok, err = fill_sessions(self, local_host, roots, by_id, remember)
  if not ok then return nil, err end

  local status = rex.call("server.status", {})
  local seen = {}
  if status and status.host_id then seen[status.host_id] = true end
  local pending = {}
  for _, info in ipairs(hosts) do
    local name = label(info.label, nil)
    if name and not by_id["host:" .. name] then
      local host = node("Host", name, name)
      host.key, host.server, host.error = "host:" .. name, name, "Loading…"
      roots[#roots + 1], by_id[host.key] = host, host
      pending[#pending + 1] = host
    end
  end
  return {
    roots = roots, by_id = by_id, all_items = all_items,
    pending = pending, remember = remember, seen = seen,
  }
end

local function preview_window(model, item)
  if not item or item.kind == "Host" then return nil end
  if item.kind == "Session" then
    return model.by_id[window_key(item, item.active_window_id)] or item.children[1]
  end
  if item.kind == "Window" then return item end
  return item.parent
end

local function preview_blocks(model, item)
  if not item then return {} end
  if item.kind == "Block" then return { item } end
  local window = preview_window(model, item)
  local blocks = {}
  for _, pane in ipairs(window and window.panes or {}) do
    blocks[#blocks + 1] = pane.block
  end
  return blocks
end

local function capture_args(block)
  return {
    session_id = block.parent.parent.id,
    block_id = block.id,
    method = "format",
    args = {
      format = "text", trim = true, max_bytes = 16384,
      area = { from = { tag = "active", x = 0, y = 0 } },
    },
  }
end

local function screen_data(result)
  local content = result and result.content
  local note = result and "Screen is empty" or "Screen preview unavailable"
  local lines = {}
  if type(content) == "string" and content:match("%S") then
    for line in (content .. "\n"):gmatch("([^\n]*)\n") do
      lines[#lines + 1] = clean(line)
    end
  end
  return { lines = lines, note = note }
end

local function preview(self)
  local c = self.cache
  c.preview_request = c.preview_request + 1
  local request = c.preview_request
  local selected = c.rows[c.index]
  local item = selected and selected.item
  if c.grid then
    c.preview_scroll = 0
    return
  end
  local blocks = preview_blocks(c.model, item)
  c.preview_item, c.preview_scroll = item, 0
  c.preview_panes_data = {}
  c.preview_note = #blocks > 0 and "Loading preview…" or (item and item.kind ~= "Block" and "No blocks in window" or "No block to preview")
  if #blocks == 0 then return end

  rex.after(0.035, function()
    if c.closed or c.preview_request ~= request then return end
    local data = {}
    for _, block in ipairs(blocks) do
      local result = call_on(block.host, "block.method", capture_args(block))
      if c.closed or c.preview_request ~= request then return end
      data[block.key] = screen_data(result)
    end
    c.preview_panes_data = data
    self:redraw()
  end)
end

local function grid_rows(c, selected_key)
  local selected = c.model.by_id[selected_key]
  local window = preview_window(c.model, selected)
  local rows, index = {}, nil
  for _, item in ipairs(c.model.all_items) do
    if item.kind == "Window" and #item.children > 0 then
      local score = fuzzy_score(c.query, item.search_text)
      local target = item
      if not score then
        for _, block in ipairs(item.children) do
          local match = fuzzy_score(c.query, block.search_text)
          if match and (not score or match > score) then score, target = match, block end
        end
      end
      if score then
        if window == item and selected.kind == "Block" then target = selected end
        rows[#rows + 1] = { item = item, target = target, score = score }
      end
    end
  end
  if c.query ~= "" then
    table.sort(rows, function(a, b)
      if a.score ~= b.score then return a.score > b.score end
      return a.item.search_text < b.item.search_text
    end)
  end
  for i, row in ipairs(rows) do
    if row.item == window then index = i end
  end
  if #rows == 0 then c.zoom = false end
  if not index then
    local current = c.rows[c.index]
    if current and current.item then
      for i, row in ipairs(rows) do
        if row.item.key == current.item.key then index = i; break end
      end
    end
  end
  return rows, index
end

local function selection(c)
  local row = c.rows[c.index]
  return row and (row.target or row.item)
end

local function rebuild(self, selected_key)
  local c = self.cache
  local rows, index = {}, nil
  if c.grid then
    rows, index = grid_rows(c, selected_key)
  elseif c.query ~= "" then
    local matches = {}
    for _, item in ipairs(c.model.all_items) do
      local score = fuzzy_score(c.query, item.search_text)
      if score then
        matches[#matches + 1] = { item = item, depth = 0, score = score, subtitle = breadcrumb(item) }
      end
    end
    table.sort(matches, function(a, b)
      if a.score ~= b.score then return a.score > b.score end
      return a.item.search_text < b.item.search_text
    end)
    rows = matches
    for i, row in ipairs(rows) do
      if row.item.key == selected_key then index = i end
    end
  else
    local function walk(item, depth)
      rows[#rows + 1] = { item = item, depth = depth }
      if item.key == selected_key then index = #rows end
      if c.expanded[item.key] then
        for _, child in ipairs(item.children) do walk(child, depth + 1) end
      end
    end
    for _, root in ipairs(c.model.roots) do walk(root, 0) end
  end
  c.rows = rows
  c.index = index or math.max(1, math.min(c.index, math.max(#rows, 1)))
  if #rows == 0 then c.index = 1 end
  preview(self)
end

local function origin_key(c, id)
  if not id then return nil end
  if c.model.by_id["host:localhost"] then return "host:localhost/" .. id end
  return id
end

local function drop_host(model, host)
  model.by_id[host.key] = nil
  for i, root in ipairs(model.roots) do
    if root == host then table.remove(model.roots, i); break end
  end
end

local function load_remote(self, host, generation)
  local c = self.cache
  rex.after(0, function()
    if c.closed or c.generation ~= generation or c.model.by_id[host.key] ~= host then return end
    local remote, remote_err = remote_call(host.server, "server.status", {})
    if c.closed or c.generation ~= generation or c.model.by_id[host.key] ~= host then return end
    local host_id = remote and remote.host_id
    if host_id and c.model.seen[host_id] then
      drop_host(c.model, host)
    else
      if host_id then c.model.seen[host_id] = true end
      if not remote then
        host.error = remote_err or ("Could not reach " .. host.label)
      else
        host.error = nil
        local ok, err = fill_sessions(self, host, c.model.roots, c.model.by_id, c.model.remember)
        if c.closed or c.generation ~= generation then return end
        if not ok then host.error = err or ("Could not list sessions on " .. host.label) end
      end
    end
    local selected = selection(c)
    rebuild(self, selected and selected.key)
    self:redraw()
  end)
end

local function load(self)
  local c = self.cache
  if c.loading then return end
  c.loading, c.error = true, nil
  c.generation = (c.generation or 0) + 1
  local generation = c.generation
  self:redraw()
  rex.after(0, function()
    if c.closed or c.generation ~= generation then return end
    local model, err = snapshot(self)
    if c.closed or c.generation ~= generation then return end
    c.loading = false
    if not model then
      c.error = err or "Could not list sessions"
    else
      local selected = selection(c)
      local key = selected and selected.key
      c.model, c.screens = model, {}
      if not selected then
        local session = model.by_id[origin_key(c, c.origin_session)]
        local current = model.by_id[origin_key(c, c.origin_block)]
        if model.by_id["host:localhost"] then c.expanded["host:localhost"] = true end
        if current and session then
          c.expanded[session.key], c.expanded[current.parent.key] = true, true
        elseif session then
          c.expanded[session.key] = true
        end
        key = current and current.key or session and session.key
      end
      rebuild(self, key)
      for _, host in ipairs(model.pending or {}) do load_remote(self, host, generation) end
    end
    self:redraw()
  end)
end

local function expand_host(self, item)
  local c = self.cache
  if item.kind ~= "Host" or #item.children == 0 then return end
  c.expanded[item.key] = true
  rebuild(self, item.key)
  self:redraw()
end

local function remote_client(host, client_label)
  local listed, err = remote_call(host.server, "client.list", { kinds = { "app" } })
  if not listed then return nil, err end
  for _, client in ipairs(listed.clients or {}) do
    if client.info and client.info.label == client_label then return client.client_id end
  end
end

local function jump(self, item)
  local c = self.cache
  if item.kind == "Host" then expand_host(self, item); return end
  c.jumping, c.error = true, nil
  self:redraw()
  rex.after(0, function()
    if c.closed then return end
    local function leave()
      local block = item.kind == "Block" and item or nil
      local window = block and block.parent or (item.kind == "Window" and item or nil)
      local session = window and window.parent or item
      local host = item.host
      local remote = host and host.server
      local sid = session.id
      local view, err = call_on(host, "session.view", { session_id = sid })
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

      if remote then
        local opener = c.client_id and rex.call("client.inspect", { client_id = c.client_id })
        local client_label = opener and opener.client and opener.client.info and opener.client.info.label
        if type(client_label) ~= "string" or client_label == "" then
          return nil, "Opening client has no label. Reopen from the Rex app to switch hosts."
        end
        local remote_id, list_err = remote_client(host, client_label)
        if not remote_id then
          local connected, why = rex.call("client.perform", {
            client_id = c.client_id, action = "client.host.connect",
            args = { host = remote }, timeout_ms = 3000,
          })
          if not connected then return nil, why or list_err end
          rex.exec{ "sleep", "1" }
          remote_id, list_err = remote_client(host, client_label)
        end
        if not remote_id then
          return nil, list_err or ("No Rex app labeled " .. client_label .. " is connected to " .. remote)
        end
        local ok, why = remote_call(remote, "client.perform", {
          client_id = remote_id, action = "session.select",
          args = { session_id = sid, window_id = wid }, timeout_ms = 3000,
        })
        if not ok then return nil, why end
      elseif sid ~= c.origin_session then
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
          local ok, why = call_on(host, "session.set_layer_state", {
            session_id = sid, layer_id = target_layer.layer_id, state = "normal",
          })
          if not ok then return nil, why end
        end
        return call_on(host, "session.focus_block", { session_id = sid, block_id = block.id })
      end
      if wid and (remote or sid == c.origin_session) then
        local ok, why = call_on(host, "session.focus_window", { session_id = sid, window_id = wid })
        if not ok then return nil, why end
        -- A cancelled or confirmed current-window selection should land on the opener.
        if not remote and c.origin_block and target_window.focused_block_id == self.id then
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

local function inside(rect, x, y)
  return rect and x >= rect.x and y >= rect.y and x < rect.x + rect.w and y < rect.y + rect.h
end

local function char_width(text)
  local n = 0
  for _ in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do n = n + 1 end
  return n
end

local function drop_last(text)
  if text == "" then return text end
  local i = #text
  while i > 1 do
    local byte = text:byte(i)
    if byte < 0x80 or byte >= 0xC0 then break end
    i = i - 1
  end
  return text:sub(1, i - 1)
end

local function draw_lines(frame, x, y, w, h, lines, scroll)
  if w < 1 or h < 1 or not lines then return end
  for i = 1, h do
    local line = lines[i + scroll]
    if line then frame:print(x, y + i - 1, rex.text.truncate(line, w)) end
  end
end

local function draw_box(frame, x, y, w, h, style, title)
  if w < 2 or h < 2 then return end
  local inner = w - 2
  local caption = title and rex.text.truncate(" " .. title .. " ", inner) or ""
  local fill = math.max(0, inner - char_width(caption))
  frame:print(x, y, style("┌" .. caption .. string.rep("─", fill) .. "┐"))
  for row = 1, h - 2 do
    frame:print(x, y + row, style("│"))
    frame:print(x + w - 1, y + row, style("│"))
  end
  frame:print(x, y + h - 1, style("└" .. string.rep("─", inner) .. "┘"))
end

local function pane_cells(px, py, pw, ph, rect)
  local rx = px + math.floor(rect.x * pw)
  local ry = py + math.floor(rect.y * ph)
  local rw = math.max(4, math.floor((rect.x + rect.w) * pw) - math.floor(rect.x * pw))
  local rh = math.max(3, math.floor((rect.y + rect.h) * ph) - math.floor(rect.y * ph))
  if rx < px then rw, rx = rw - (px - rx), px end
  if ry < py then rh, ry = rh - (py - ry), py end
  if rx + rw > px + pw then rw = px + pw - rx end
  if ry + rh > py + ph then rh = py + ph - ry end
  return rx, ry, rw, rh
end

local function draw_single(frame, x, y, w, h, block, data, scroll, note)
  if w < 1 or h < 1 then return end
  local title = block and ("Preview · " .. block.label) or "Preview"
  frame:print(x, y, styles.title(rex.text.truncate(title, w)))
  if h < 2 then return end
  local lines = data and data.lines
  if not lines or #lines == 0 then
    frame:print(x, y + 1, styles.dim(rex.text.truncate((data and data.note) or note or "Select a target", w)))
    if block and block.flavor and h > 2 then
      frame:print(x, y + 2, styles.dim(rex.text.truncate(clean(block.flavor), w)))
    end
    return
  end
  local height = h - 1
  local offset = math.min(scroll, math.max(0, #lines - height))
  draw_lines(frame, x, y + 1, w, height, lines, offset)
  return offset, height
end

local function draw_panes(frame, panes, hits, screens, x, y, w, h, scroll, note, target)
  for _, pane in ipairs(panes) do
    local rx, ry, rw, rh = pane_cells(x, y, w, h, pane.rect)
    if rw >= 2 and rh >= 2 then
      local marks = pane.block.label
      if pane.zoomed then marks = marks .. " [Z]" end
      if pane.focused then marks = marks .. " *" end
      local style = pane.block == target and styles.selected or pane.focused and styles.title or styles.dim
      draw_box(frame, rx, ry, rw, rh, style, marks)
      local data = screens[pane.block.key]
      local lines = data and data.lines
      if lines and #lines > 0 then
        draw_lines(frame, rx + 1, ry + 1, rw - 2, rh - 2, lines, scroll)
      elseif rw > 2 and rh > 2 then
        frame:print(rx + 1, ry + 1, styles.dim(rex.text.truncate((data and data.note) or note or "", rw - 2)))
      end
      hits[#hits + 1] = { block = pane.block, x = rx, y = ry, w = rw, h = rh }
    end
  end
end

local function draw_preview(self, frame, x, y, w, h)
  local c = self.cache
  c.layout.preview = { x = x, y = y, w = w, h = h }
  c.layout.preview_panes = {}
  if w < 1 or h < 1 then return end
  local row = c.rows[c.index]
  local item = row and row.item
  if item and item.error then
    frame:print(x, y, styles.title(rex.text.truncate("Preview", w)))
    if h > 1 then frame:print(x, y + 1, styles.warning(rex.text.truncate(clean(item.error), w))) end
    return
  end
  if not item or item.kind == "Block" then
    local data = item and c.preview_panes_data[item.key]
    local offset, height = draw_single(frame, x, y, w, h, item, data, c.preview_scroll, c.preview_note)
    if offset then c.preview_scroll, c.preview_height = offset, height end
    return
  end

  local window = preview_window(c.model, item)
  local panes = window and window.panes or {}
  local title = "Preview · " .. (window and window.label or item.label)
  frame:print(x, y, styles.title(rex.text.truncate(title, w)))
  if h < 2 then return end
  if #panes == 0 then
    frame:print(x, y + 1, styles.dim(rex.text.truncate(item.kind == "Host" and "No sessions" or "No blocks in window", w)))
    return
  end
  if #panes == 1 then
    local pane = panes[1]
    local data = c.preview_panes_data[pane.block.key]
    local offset, height = draw_single(frame, x, y, w, h, pane.block, data, c.preview_scroll, c.preview_note)
    if offset then c.preview_scroll, c.preview_height = offset, height end
    c.layout.preview_panes[1] = { block = pane.block, x = x, y = y, w = w, h = h }
    return
  end

  local px, py, pw, ph = x, y + 1, w, h - 1
  local longest = 0
  for _, pane in ipairs(panes) do
    local data = c.preview_panes_data[pane.block.key]
    if data and data.lines and #data.lines > longest then longest = #data.lines end
  end
  c.preview_scroll = math.min(c.preview_scroll, math.max(0, longest - 1))
  draw_panes(frame, panes, c.layout.preview_panes, c.preview_panes_data, px, py, pw, ph, c.preview_scroll, c.preview_note)
end

local function next_capture(c)
  if not c.grid or c.small or c.loading or c.closed then return end
  local function missing(index)
    for _, pane in ipairs(c.rows[index].item.panes) do
      if not c.screens[pane.block.key] then return pane.block end
    end
  end
  if not c.rows[c.index] then return end
  local block = missing(c.index)
  if block then return block end
  for _, card in ipairs(c.layout.cards or {}) do
    if c.rows[card.index] then
      block = missing(card.index)
      if block then return block end
    end
  end
end

local function schedule_capture(self)
  local c = self.cache
  if c.capturing or not next_capture(c) then return end
  c.capturing = true
  rex.after(0.02, function()
    local block = next_capture(c)
    if not block then c.capturing = false; return end
    local cache = c.screens
    local function finish(result)
      c.capturing = false
      if c.closed then return end
      cache[block.key] = screen_data(result)
      self:redraw()
    end
    finish(call_on(block.host, "block.method", capture_args(block)))
  end)
end

local function draw_grid(self, frame, w, h)
  local c = self.cache
  local cards, bands = {}, {}
  c.layout.cards, c.layout.bands = cards, bands
  if #c.rows == 0 then
    local empty = c.loading and "Loading…" or c.query ~= "" and "No matches" or "No windows"
    frame:print(2, 3, styles.dim(empty))
    return
  end
  local cols = math.max(1, math.min(4, math.floor(w / (c.min_width + 2))))
  for index, row in ipairs(c.rows) do
    local band = bands[#bands]
    local session = row.item.parent
    if not band or band.count == cols or band.session ~= session then
      band = { first = index, count = 0, session = session }
      bands[#bands + 1] = band
    end
    row.band, row.col = #bands, band.count
    band.count = band.count + 1
  end
  local active = c.rows[c.index].band
  local height = math.min(h, c.card_height + 1)
  local visible = math.floor(h / height)
  c.first_band = math.max(1, active - visible + 1, math.min(c.first_band, active, #bands - visible + 1))
  local first = c.zoom and active or c.first_band
  local last = c.zoom and active or math.min(#bands, first + visible - 1)
  if c.zoom or #bands == 1 then height = h end
  for b = first, last do
    local band = bands[b]
    local y = 3 + (b - first) * height
    local heading = band.session.search_text
    frame:print(2, y, styles.title(rex.text.truncate(heading, w - 2)))
    local count = c.zoom and 1 or band.count
    local columns = c.zoom and 1 or math.min(cols, #band.session.children)
    for col = 0, count - 1 do
      local index = c.zoom and c.index or band.first + col
      local row = c.rows[index]
      local x = 2 + math.floor(col * w / columns)
      local width = math.floor((col + 1) * w / columns) - x
      local card = { index = index, x = x, y = y + 1, w = width, h = height - 1, panes = {} }
      cards[#cards + 1] = card
      local selected = index == c.index
      local caption = (selected and "> " or "  ") .. row.item.label
      local style = selected and styles.selected or styles.dim
      frame:print(x, y + 1, style(rex.text.pad(rex.text.truncate(caption, width), width)))
      draw_panes(frame, row.item.panes, card.panes, c.screens, x, y + 2, width, height - 2,
        selected and c.preview_scroll or 0, "Loading…", selected and row.target)
      if #row.item.panes == 0 then frame:print(x, y + 2, styles.dim("No visible blocks")) end
    end
  end
  schedule_capture(self)
end

local function draw_search(self, frame, x, y, w)
  local c = self.cache
  c.layout.search = { x = x, y = y, w = w, h = 1 }
  if w < 1 then return end
  local text
  if c.mode == "search" then
    text = styles.title(rex.text.truncate("/ " .. c.query .. "█", w))
  elseif c.query == "" then
    text = styles.dim(rex.text.truncate("/ Search…", w))
  else
    text = rex.text.truncate("/ " .. c.query, w)
  end
  frame:print(x, y, text)
end

local function draw_tree(self, frame, x, y, w, h)
  local c = self.cache
  c.layout.tree = { x = x, y = y, w = w, h = h }
  if w < 1 or h < 1 then return end
  if #c.rows == 0 then
    local empty = c.loading and "Loading sessions…" or (c.query ~= "" and "No matches" or "No sessions")
    frame:print(x, y, styles.dim(rex.text.truncate(empty, w)))
    return
  end
  c.top = math.min(c.top, c.index)
  c.top = math.max(1, c.top, c.index - h + 1)
  local origin_block = origin_key(c, c.origin_block)
  local origin_session = origin_key(c, c.origin_session)
  local origin = origin_block and c.model.by_id[origin_block]
  for i = 1, h do
    local row = c.rows[c.top + i - 1]
    if not row then break end
    local item = row.item
    local is_current = item.key == origin_block or item.key == origin_session or (origin and origin.parent == item)
    local active = c.top + i - 1 == c.index
    local text
    local name = item.label
    if item.kind == "Host" and item.error then name = name .. "  " .. clean(item.error) end
    if c.query ~= "" then
      text = string.format("%s %s%s", active and ">" or " ", name, is_current and "  *" or "")
      if row.subtitle then text = text .. "  " .. row.subtitle end
    else
      local glyph = #item.children == 0 and "·" or (c.expanded[item.key] and "▾" or "▸")
      text = string.format("%s %s%s %s%s", active and ">" or " ", string.rep("  ", row.depth), glyph,
        name, is_current and "  *" or "")
    end
    text = rex.text.truncate(text, w)
    frame:print(x, y + i - 1, active and styles.selected(rex.text.pad(text, w)) or text)
  end
end

local function move_grid(c, key)
  local row = c.rows[c.index]
  if not row or #c.rows == 0 then return end
  local bands = c.layout and c.layout.bands or {}
  local band = bands[row.band]
  if key == "left" or key == "h" then
    if row.col > 0 then c.index = c.index - 1 end
  elseif key == "right" or key == "l" then
    if band and row.col + 1 < band.count then c.index = c.index + 1 end
  elseif key == "up" or key == "k" then
    local above = bands[row.band - 1]
    if above then c.index = above.first + math.min(row.col, above.count - 1) end
  elseif key == "down" or key == "j" then
    local below = bands[row.band + 1]
    if below then c.index = below.first + math.min(row.col, below.count - 1) end
  end
end

local function select_item(self, key)
  local c = self.cache
  local item = c.model and c.model.by_id[key]
  if not item then return end
  if c.query == "" then
    local parent = item.parent
    while parent do
      c.expanded[parent.key] = true
      parent = parent.parent
    end
  end
  rebuild(self, key)
end

local function clicked_twice(c, key)
  local now = os.clock()
  local again = c.last_click and c.last_click.id == key and (now - c.last_click.at) <= 0.4
  c.last_click = { id = key, at = now }
  return again
end

rex.block_type{
  name = FLAVOR,
  title = "Block Switcher",
  create = function(self)
    local c = self.cache
    local opts = self.options or {}
    c.origin_session, c.origin_block, c.client_id = opts.session_id, opts.block_id, opts.client_id
    c.rows, c.expanded, c.index, c.top, c.preview_request = {}, {}, 1, 1, 0
    c.mode, c.query, c.preview_scroll = "tree", "", 0
    c.preview_panes_data, c.layout = {}, {}
    c.model = { roots = {}, by_id = {}, all_items = {} }
    c.screens, c.first_band = {}, 1
    local grid = type(opts.grid) == "table" and opts.grid or {}
    c.grid = opts.view == "grid"
    c.min_width = math.max(16, tonumber(grid.min_width) or 38)
    c.card_height = math.max(4, tonumber(grid.height) or 12)
    load(self)
  end,
  close = function(self)
    self.cache.closed = true
  end,
  draw = function(self, frame)
    local c, w, h = self.cache, frame.width, frame.height
    c.layout = { preview_panes = {} }
    if w < 2 or h < 1 then return end
    frame:print(2, 1, styles.title(rex.text.truncate(c.grid and "Grid" or "Session / Window / Block", w - 1)))
    c.small = h < 8 or w < 26
    if c.small then
      if h > 1 then frame:print(2, h, styles.dim(rex.text.truncate("Esc Close · Resize", w - 1))) end
      return
    end
    if c.grid then
      draw_search(self, frame, 2, 2, w - 2)
      draw_grid(self, frame, w - 2, h - 5)
    elseif w >= 76 then
      local body = h - 5
      local split = math.min(46, math.floor(w * 0.38))
      draw_search(self, frame, 2, 2, split - 2)
      draw_tree(self, frame, 2, 3, split - 2, body)
      for y = 2, h - 2 do frame:print(split, y, styles.dim("│")) end
      draw_preview(self, frame, split + 2, 2, w - split - 2, body + 2)
    else
      local body = h - 5
      draw_search(self, frame, 2, 2, w - 2)
      local tree_height = math.max(1, math.floor(body / 2))
      draw_tree(self, frame, 2, 3, w - 2, tree_height)
      draw_preview(self, frame, 2, tree_height + 4, w - 2, body - tree_height + 1)
    end
    if c.jumping or c.error then
      frame:print(2, h - 1, styles.warning(rex.text.truncate(clean(c.error or "Switching…"), w - 2)))
    elseif selection(c) then
      local item = selection(c)
      frame:print(2, h - 1, styles.dim(rex.text.truncate(item.kind .. " · " .. item.label, w - 2)))
    end
    local hint
    if c.grid then
      hint = w >= 76 and "hjkl Move   / Search   Space Zoom   Tab Tree   Enter Switch   [ ] Preview   r Refresh   Esc Close"
        or "hjkl Move  / Search  Tab Tree  Enter Go  Esc Close"
    else
      hint = w >= 76 and "↑↓ Move   ←→ Fold   / Search   Tab Grid   Enter Switch   [ ] Preview   r Refresh   Esc Close"
        or "↑↓ Move  / Search  Tab Grid  Enter Go  Esc Close"
    end
    frame:print(2, h, styles.title(rex.text.truncate(hint, w - 2)))
  end,
  key = function(self, event)
    local c, key = self.cache, event.key
    if c.jumping then return end
    if c.mode == "search" then
      if key == "escape" or key == "esc" then
        c.mode = "tree"
        self:redraw()
        return
      end
      if c.loading or c.small then return end
      if key == "enter" or key == "return" then
        local item = selection(c)
        if item then jump(self, item) end
        return
      end
      if key == "backspace" then
        c.query = drop_last(c.query)
        local selected = selection(c)
        rebuild(self, selected and selected.key)
        self:redraw()
        return
      end
      if key == "up" or key == "down" or (c.grid and (key == "left" or key == "right")) then
        if c.grid then move_grid(c, key)
        elseif key == "up" then c.index = math.max(1, c.index - 1)
        else c.index = math.min(math.max(#c.rows, 1), c.index + 1) end
        preview(self)
        self:redraw()
        return
      end
      local text = event.text
      if (type(text) ~= "string" or text == "") and type(key) == "string" and #key == 1 then
        text = key
      end
      if type(text) == "string" and text ~= "" and not text:find("[%z\1-\31\127]") then
        c.query = c.query .. text
        rebuild(self, nil)
        if #c.rows > 0 and c.index ~= 1 then
          c.index = 1
          preview(self)
        end
        self:redraw()
      end
      return
    end

    if key == "escape" or key == "esc" then
      if c.zoom then
        c.zoom = false
        self:redraw()
      elseif c.query ~= "" then
        c.query = ""
        local selected = selection(c)
        rebuild(self, selected and selected.key)
        self:redraw()
      else
        self:close()
      end
      return
    end
    if key == "q" then self:close(); return end
    if c.loading or c.small then return end
    if key == "/" or event.text == "/" then
      c.mode = "search"
      self:redraw()
      return
    end
    if key == "r" then load(self); return end
    if key == "tab" then
      local selected = selection(c)
      c.grid = not c.grid
      c.zoom = false
      c.mode = "tree"
      rebuild(self, selected and selected.key)
      self:redraw()
      return
    end
    local row = c.rows[c.index]
    if not row then return end
    local item = selection(c)
    local old, previous_rows = c.index, c.rows
    if c.grid and (key == "space" or event.text == " ") then
      c.zoom = not c.zoom
    elseif c.grid and (key == "left" or key == "h" or key == "right" or key == "l" or key == "up" or key == "k" or key == "down" or key == "j") then
      move_grid(c, key)
    elseif key == "up" or key == "k" then c.index = math.max(1, old - 1)
    elseif key == "down" or key == "j" then c.index = math.min(#c.rows, old + 1)
    elseif key == "home" or key == "g" then c.index = 1
    elseif key == "end" or key == "G" or key == "shift+g" then c.index = #c.rows
    elseif key == "right" or key == "l" then
      if c.query == "" and #item.children > 0 then
        if c.expanded[item.key] then c.index = old + 1
        else c.expanded[item.key] = true; rebuild(self, item.key) end
      end
    elseif key == "left" or key == "h" then
      if c.query == "" then
        if c.expanded[item.key] then c.expanded[item.key] = nil; rebuild(self, item.key)
        elseif item.parent then rebuild(self, item.parent.key) end
      end
    elseif key == "enter" or key == "return" then jump(self, item); return
    elseif key == "[" or key == "]" or event.text == "[" or event.text == "]" then
      local delta = (key == "[" or event.text == "[") and -1 or 1
      c.preview_scroll = math.max(0, c.preview_scroll + delta)
    else return end
    if c.index ~= old and c.rows == previous_rows then preview(self) end
    self:redraw()
  end,
  on = {
    mouse = function(self, ev)
      local c = self.cache
      if c.jumping or c.loading or c.small or not c.layout then return end
      local x, y = ev.x, ev.y
      if ev.kind == "wheel" then
        local dy = ev.dy or 0
        if dy == 0 then return end
        if c.grid then
          local old = c.index
          move_grid(c, dy > 0 and "down" or "up")
          if c.index ~= old then preview(self) end
          self:redraw()
        elseif inside(c.layout.tree, x, y) and #c.rows > 0 then
          local old = c.index
          c.index = math.max(1, math.min(#c.rows, c.index + (dy > 0 and 1 or -1)))
          if c.index ~= old then preview(self) end
          self:redraw()
        elseif inside(c.layout.preview, x, y) or c.grid then
          c.preview_scroll = math.max(0, c.preview_scroll + (dy > 0 and 3 or -3))
          self:redraw()
        end
        return
      end
      if ev.kind ~= "press" or ev.button ~= "left" then return end
      if inside(c.layout.search, x, y) then
        c.mode = "search"
        self:redraw()
        return
      end
      if c.grid then
        for _, card in ipairs(c.layout.cards or {}) do
          if inside(card, x, y) then
            local target = c.rows[card.index].target
            for i = #card.panes, 1, -1 do
              local pane = card.panes[i]
              if inside(pane, x, y) then target = pane.block; break end
            end
            if clicked_twice(c, target.key) then jump(self, target); return end
            c.index = card.index
            c.rows[card.index].target = target
            preview(self)
            self:redraw()
            return
          end
        end
        return
      end
      if inside(c.layout.tree, x, y) then
        local row_idx = c.top + (y - c.layout.tree.y)
        local row = c.rows[row_idx]
        if not row then return end
        local item = row.item
        if c.query == "" and #item.children > 0 then
          local glyph_x = c.layout.tree.x + 2 + row.depth * 2
          if x == glyph_x then
            if c.expanded[item.key] then c.expanded[item.key] = nil else c.expanded[item.key] = true end
            rebuild(self, item.key)
            self:redraw()
            return
          end
        end
        if clicked_twice(c, item.key) then jump(self, item); return end
        c.index = row_idx
        preview(self)
        self:redraw()
        return
      end
      if inside(c.layout.preview, x, y) then
        local panes = c.layout.preview_panes or {}
        for i = #panes, 1, -1 do
          local pane = panes[i]
          if inside(pane, x, y) then
            if clicked_twice(c, pane.block.key) then jump(self, pane.block); return end
            select_item(self, pane.block.key)
            self:redraw()
            return
          end
        end
      end
    end,
  },
}
