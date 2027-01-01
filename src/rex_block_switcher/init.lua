local M = {}
local FLAVOR = "com.rex-block-switcher.switcher"

local function invoking_window(view, block_id)
  local active
  for _, window in ipairs(view.windows or {}) do
    if window.window_id == view.active_window_id then active = window end
    if block_id then
      for _, layer in ipairs(window.layers or {}) do
        for _, block in ipairs(layer.blocks or {}) do
          if block.block_id == block_id then return window, block end
        end
      end
    end
  end
  if not block_id then return active end
end

local function open(ctx, opts)
  local view, err = rex.call("session.view", { session_id = ctx.session_id })
  if not view then error(err or "Could not read the Rex session", 0) end
  local window, origin = invoking_window(view, ctx.block_id)
  if not window then error("No window for this Rex action. Reopen from a Block.", 0) end

  local origin_id
  for _, layer in ipairs(window.layers or {}) do
    for _, block in ipairs(layer.blocks or {}) do
      if block.flavor ~= FLAVOR then
        if not origin_id or block == origin or (not origin and block.block_id == window.focused_block_id) then
          origin_id = block.block_id
        end
      elseif layer.kind == "floating" and ctx.client_id and block.owner == ctx.client_id then
        local focused, focus_err = rex.call("session.set_layer_state", {
          session_id = ctx.session_id, layer_id = layer.layer_id, state = "normal", focus = true,
        })
        if not focused then error(focus_err or "Could not focus Rex Block Switcher", 0) end
        return { layer_id = layer.layer_id, block_ids = { block.block_id }, revision = focused.revision }
      end
    end
  end

  local result, open_err = rex.session.new_layer{
    window_id = window.window_id,
    bounds = { 0.08, 0.12, 0.84, 0.76 },
    focus = true,
    layout = rex.layout.block{
      flavor = FLAVOR,
      options = {
        session_id = ctx.session_id, block_id = origin_id, client_id = ctx.client_id,
        view = opts.view, grid = opts.grid,
      },
    },
  }
  if not result then error(open_err or "Could not open Rex Block Switcher", 0) end
  return result
end

function M.setup(opts)
  opts = opts or {}
  rex.action{
    name = "rex_block_switcher_open",
    title = "Switch Session / Window / Block…",
    category = "Rex",
    description = "Preview and switch between Rex sessions, windows, and blocks",
    keywords = "session window block preview switch",
    run = function(ctx) return open(ctx, opts) end,
  }
end

return M
