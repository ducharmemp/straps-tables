local M = {}
local api = vim.api

M.MAX_BYTES = 4 * 1024 * 1024
local uv = vim.uv or vim.loop

function M.loaded_buffer(real)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and uv.fs_realpath(vim.api.nvim_buf_get_name(b)) == real then return b end
  end
end

M.READER_GROUPS = { "gzip", "zip", "tar" }

function M.reader_plugin(real)
  local autocmds = {}
  for _, group in ipairs(M.READER_GROUPS) do
    local ok, list = pcall(vim.api.nvim_get_autocmds, { group = group })
    if ok then vim.list_extend(autocmds, list) end
  end
  vim.list_extend(autocmds, vim.api.nvim_get_autocmds({ event = { "BufReadCmd", "FileReadCmd" } }))
  for _, a in ipairs(autocmds) do
    if a.pattern and a.pattern ~= "" and vim.fn.match(real, vim.fn.glob2regpat(a.pattern)) >= 0 then return a.pattern end
  end
end

function M.check_file(real, shown)
  local st = uv.fs_lstat(real)
  if not st or st.type ~= "file" then return nil, "not a regular file: " .. shown end
  if st.size > M.MAX_BYTES then return nil, ("%s exceeds %d bytes"):format(shown, M.MAX_BYTES) end
  if not uv.fs_access(real, "R") then return nil, "not readable: " .. shown end
  local pattern = M.reader_plugin(real)
  if pattern then return nil, ("%s is read through an autocommand for %s"):format(shown, pattern) end
  return st
end

function M.check_jump(path)
  local real = uv.fs_realpath(vim.fs.normalize(path, { expand_env = false }))
  if not real then return nil, "no such file: " .. M.escape(path) end
  local b = M.loaded_buffer(real)
  if b then return real, b end
  local ok, err = M.check_file(real, M.escape(path))
  if not ok then return nil, err end
  return real
end

local function is_session(b)
  local ok, findings = pcall(require, "straps.findings")
  if ok then return findings.is_session(b) end
  return vim.b[b].straps_session == true
end

local function hideable(win)
  local b = api.nvim_win_get_buf(win)
  if not vim.bo[b].modified then return true end
  return vim.o.hidden or vim.bo[b].bufhidden == "hide" or #vim.fn.win_findbuf(b) > 1
end

function M.eligible(win)
  if not api.nvim_win_is_valid(win) then return false end
  if api.nvim_win_get_tabpage(win) ~= api.nvim_get_current_tabpage() then return false end
  if api.nvim_win_get_config(win).relative ~= "" then return false end
  local b = api.nvim_win_get_buf(win)
  if is_session(b) or vim.bo[b].buftype ~= "" then return false end
  if vim.w[win].straps_view ~= nil or vim.wo[win].winfixbuf then return false end
  return hideable(win)
end

local function split_below(anchor, b)
  return api.nvim_open_win(b, false, { win = anchor, split = "below" })
end

local function candidates(target_buf, from_win)
  local tab = api.nvim_get_current_tabpage()
  local out = {}
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if api.nvim_win_get_buf(win) == target_buf and M.eligible(win) then out[#out + 1] = function() return win end end
  end
  local last = vim.t[tab].straps_tables_preview
  if last and M.eligible(last) then out[#out + 1] = function() return last end end
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if M.eligible(win) then
      out[#out + 1] = function() return split_below(win, target_buf), true end
      break
    end
  end
  out[#out + 1] = function() return split_below(from_win, target_buf), true end
  return out
end

function M.show_in_preview(b, from_win)
  local errors = {}
  for _, choose in ipairs(candidates(b, from_win)) do
    local ok, win, created = pcall(choose)
    if ok then
      local set_ok, err = pcall(api.nvim_win_set_buf, win, b)
      if set_ok then
        vim.t[api.nvim_get_current_tabpage()].straps_tables_preview = win
        return win
      end
      if created and api.nvim_win_is_valid(win) then pcall(api.nvim_win_close, win, true) end
      errors[#errors + 1] = tostring(err)
    else
      errors[#errors + 1] = tostring(win)
    end
  end
  return nil, "cannot show the reference: " .. table.concat(errors, "; ")
end

function M.absolute(path)
  local p = vim.fs.normalize(path, { expand_env = false })
  if p:sub(1, 1) ~= "/" then p = vim.fs.normalize(vim.fn.getcwd() .. "/" .. p, { expand_env = false }) end
  return (p:gsub("^//+", "/"))
end

function M.parse(cell)
  if type(cell) ~= "string" then return nil end
  local path, line = cell:match("^(.-):(%d+):%d+$")
  if not path then path, line = cell:match("^(.-):(%d+)$") end
  line = tonumber(line)
  if not path or path == "" or not line or line < 1 or line > 2147483647 then return nil end
  return { path = M.absolute(path), line = line }
end

function M.escape(s)
  return (s:gsub("[%z\1-\31\127]", function(c) return ("\\x%02X"):format(c:byte()) end)
    :gsub("\194([\128-\159])", function(c) return ("\\xC2\\x%02X"):format(c:byte()) end))
end

function M.shown(path)
  return M.escape(vim.fn.fnamemodify(path, ":~:."))
end

function M.open_ref(ref, from_win)
  local real, loaded = M.check_jump(ref.path)
  if not real then return nil, loaded end
  local b = loaded
  local added = false
  local function drop_added()
    if added and api.nvim_buf_is_valid(b) and #vim.fn.win_findbuf(b) == 0 then
      pcall(api.nvim_buf_delete, b, { force = true })
    end
  end
  if not b then
    added = vim.fn.bufexists(real) == 0
    b = vim.fn.bufadd(real)
    local ok, err = pcall(vim.fn.bufload, b)
    if not ok then
      drop_added()
      return nil, ("cannot load %s: %s"):format(ref.path, tostring(err))
    end
    vim.bo[b].buflisted = true
  end
  local win, err = M.show_in_preview(b, from_win)
  if not win then
    drop_added()
    return nil, err
  end
  local line = math.max(1, math.min(ref.line, api.nvim_buf_line_count(b)))
  api.nvim_win_set_cursor(win, { line, 0 })
  api.nvim_win_call(win, function() vim.cmd("normal! zz") end)
  return win
end

return M
