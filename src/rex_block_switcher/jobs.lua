local M = {}
local now = rex.time.monotonic

local function drain(self)
  local c = self.cache
  local jobs = c.jobs
  while #jobs > 0 and not c.closed do
    local deadline = now() + 0.025
    for i = #jobs, 1, -1 do
      local job = jobs[i]
      if job.due <= now() then
        local ok, delay, args = coroutine.resume(job.thread)
        while ok and type(delay) == "string" and coroutine.status(job.thread) ~= "dead" do
          ok, delay, args = coroutine.resume(job.thread, rex.call(delay, args))
        end
        if not ok or coroutine.status(job.thread) == "dead" then
          table.remove(jobs, i)
          if not ok then
            c.error = tostring(delay)
            self:redraw()
          end
        else
          job.due = now() + delay
        end
      end
      deadline = math.min(deadline, job.due)
    end
    if #jobs > 0 then rex.sleep(math.max(0.001, deadline - now())) end
  end
  c.jobs = nil
end

function M.after(self, delay, fn)
  local c = self.cache
  if not c.jobs then
    c.jobs = {}
    rex.after(0, function() drain(self) end)
  end
  c.jobs[#c.jobs + 1] = { due = now() + delay, thread = coroutine.create(fn) }
end

function M.call(method, args)
  return coroutine.yield(method, args)
end

function M.run(argv)
  local process, err = rex.exec.start(argv, { timeout = 8 })
  if not process then return nil, err end
  while process:running() do coroutine.yield(0.025) end
  return process:wait()
end

return M
