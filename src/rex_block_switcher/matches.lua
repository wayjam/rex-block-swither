local M = {}

function M.score(query, text)
  if query == "" then return 0, nil end
  local q, t = query:lower(), text:lower()
  local qi, score, prev, first, hits = 1, 0, 0, nil, {}
  for i, ch in t:gmatch("()(" .. utf8.charpattern .. ")") do
    if ch == q:sub(qi, qi + #ch - 1) then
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
      hits[i] = true
      prev = i + #ch - 1
      qi = qi + #ch
      if qi > #q then break end
    end
  end
  if qi <= #q then return nil end
  return score + (first == 1 and 4 or 0) - #t * 0.01, hits
end

function M.print(frame, x, y, width, text, hits, style, highlight)
  if width < 1 then return end
  local offset = 0
  if hits and rex.text.width(text) > width then
    local last = 0
    for pos in pairs(hits) do last = math.max(last, pos) end
    local finish = (utf8.offset(text, 2, last) or (#text + 1)) - 1
    if rex.text.width(text:sub(1, finish)) > width then
      local tail = rex.text.truncate_left(text, width)
      if #text - #tail >= last then
        text = text:sub(1, finish)
        tail = rex.text.truncate_left(text, width)
      end
      offset, text = #text - #tail, tail
    end
  end
  local shown = rex.text.pad(rex.text.truncate(text, width), width)
  if not hits then frame:print(x, y, style(shown)); return end
  local start, active = 1, false
  for i in shown:gmatch("()" .. utf8.charpattern) do
    local hit = hits[i + offset] == true
    if hit ~= active then
      if i > start then
        local span = shown:sub(start, i - 1)
        frame:print(x, y, (active and highlight or style)(span))
        x = x + rex.text.width(span)
      end
      start, active = i, hit
    end
  end
  frame:print(x, y, (active and highlight or style)(shown:sub(start)))
end

return M
