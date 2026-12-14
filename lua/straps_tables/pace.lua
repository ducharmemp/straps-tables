local M = {}

M.slice_ms = 20

function M.new(ctx)
  if type(ctx) ~= "table" or type(ctx.await) ~= "function" or not coroutine.running() then
    return function() return true end
  end
  local last = vim.uv.hrtime()
  return function()
    if (vim.uv.hrtime() - last) / 1e6 < M.slice_ms then return true end
    ctx.await(function(resume) vim.defer_fn(resume, 0) end)
    last = vim.uv.hrtime()
    return not (type(ctx.cancelled) == "function" and ctx.cancelled() == true)
  end
end

return M
