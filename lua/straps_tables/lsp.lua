local M = {}

local uv = vim.uv or vim.loop

M.request_timeout_ms = 5000
M.client_wait_ms = 1000

function M.loaded_buf(path)
  local real = uv.fs_realpath(vim.fs.normalize(path, { expand_env = false }))
  if not real then return nil, "no such file: " .. path end
  local buf = require("straps_tables.refs").loaded_buffer(real)
  if not buf then return nil, path .. " is not open in a buffer; open it in Neovim first" end
  return buf
end

function M.wait_client(ctx, buf, capability)
  return ctx.await(function(resolve)
    local start = uv.now()
    local function poll()
      local clients = vim.lsp.get_clients({ bufnr = buf })
      local live = 0
      for _, client in ipairs(clients) do
        if not client:is_stopped() then
          live = live + 1
          if client.server_capabilities and client.server_capabilities[capability] then
            resolve(client, live)
            return
          end
        end
      end
      if uv.now() - start >= M.client_wait_ms then resolve(nil, live); return end
      vim.defer_fn(poll, 50)
    end
    poll()
  end)
end

function M.cancelled(ctx)
  return type(ctx.cancelled) == "function" and ctx.cancelled() == true
end

local function escape(s)
  return (s:gsub("[%z\1-\31\127]", function(c) return ("\\x%02X"):format(c:byte()) end)
    :gsub("\194([\128-\159])", function(c) return ("\\xC2\\x%02X"):format(c:byte()) end))
end

local watches = 0
local STOPPED = "stopped: the buffer was unloaded or its language server detached"

local function watch(client, buf, stop)
  watches = watches + 1
  local group = vim.api.nvim_create_augroup("straps_tables_request_" .. watches, { clear = true })
  vim.api.nvim_create_autocmd("LspDetach", { group = group, buffer = buf, callback = function(ev)
    if ev.data and ev.data.client_id == client.id then stop(STOPPED) end
  end })

  return function() pcall(vim.api.nvim_del_augroup_by_id, group) end
end

function M.request(ctx, client, buf, method, params)
  local result, err = ctx.await(function(resolve)
    local done, id, unwatch = false, nil, nil
    local function finish(a, b)
      if done then return end
      done = true
      if unwatch then unwatch() end
      resolve(a, b)
    end
    local function abandon()
      if id and not done then pcall(client.cancel_request, client, id) end
    end
    if type(ctx.on_cancel) == "function" then ctx.on_cancel(function() abandon(); finish(nil, "cancelled") end) end
    vim.defer_fn(function() abandon(); finish(nil, "timed out") end, M.request_timeout_ms)
    local ok, sent, request_id = pcall(client.request, client, method, params, function(e, r)
      if e then finish(nil, escape(tostring(e.message or e))) else finish(r == nil and {} or r) end
    end, buf)
    if not ok or not sent then finish(nil, "request failed") else id = request_id end
    if not done then unwatch = watch(client, buf, function(why) abandon(); finish(nil, why) end) end
  end)
  if M.cancelled(ctx) then return nil, "cancelled" end
  if result == nil and err == nil then return nil, "cancelled" end
  if result ~= nil and type(result) ~= "table" then return nil, "returned a malformed result" end
  return result, err
end

return M
