local M = {}

local FORMAT_RANGES = {
  { 0xAD, 0xAD }, { 0x600, 0x605 }, { 0x61C, 0x61C }, { 0x6DD, 0x6DD }, { 0x70F, 0x70F }, { 0x890, 0x891 },
  { 0x8E2, 0x8E2 }, { 0x180E, 0x180E }, { 0x200B, 0x200F }, { 0x2028, 0x202E }, { 0x2060, 0x2064 },
  { 0x2066, 0x206F }, { 0xFEFF, 0xFEFF }, { 0xFFF9, 0xFFFB }, { 0x110BD, 0x110BD }, { 0x110CD, 0x110CD },
  { 0x13430, 0x1343F }, { 0x1BCA0, 0x1BCA3 }, { 0x1D173, 0x1D17A }, { 0xE0001, 0xE0001 }, { 0xE0020, 0xE007F },
}

local REPLACEMENT = "�"

local function unsafe(code)
  if code < 32 or (code >= 127 and code <= 159) or (code >= 0xD800 and code <= 0xDFFF) or code > 0x10FFFF then
    return true
  end
  for _, r in ipairs(FORMAT_RANGES) do
    if code >= r[1] and code <= r[2] then return true end
  end
  return false
end

function M.width(s)
  return vim.api.nvim_strwidth(s)
end

local function decode(s, i)
  local b = s:byte(i)
  if b == 0 then return nil, nil, i + 1 end
  if b < 0x80 then return s:sub(i, i), b, i + 1 end
  local len, lo, hi, code
  if b >= 0xC2 and b <= 0xDF then len, lo, hi, code = 2, 0x80, 0xBF, b - 0xC0
  elseif b == 0xE0 then len, lo, hi, code = 3, 0xA0, 0xBF, 0
  elseif (b >= 0xE1 and b <= 0xEC) or b == 0xEE or b == 0xEF then len, lo, hi, code = 3, 0x80, 0xBF, b - 0xE0
  elseif b == 0xED then len, lo, hi, code = 3, 0x80, 0x9F, 0x0D
  elseif b == 0xF0 then len, lo, hi, code = 4, 0x90, 0xBF, 0
  elseif b >= 0xF1 and b <= 0xF3 then len, lo, hi, code = 4, 0x80, 0xBF, b - 0xF0
  elseif b == 0xF4 then len, lo, hi, code = 4, 0x80, 0x8F, 4
  else return nil, nil, i + 1 end
  for k = 1, len - 1 do
    local c = s:byte(i + k)
    if not c or c < (k == 1 and lo or 0x80) or c > (k == 1 and hi or 0xBF) then return nil, nil, i + 1 end
    code = code * 64 + (c - 0x80)
  end
  return s:sub(i, i + len - 1), code, i + len
end

local char_widths, char_count = {}, 0

local function char_width(ch)
  if #ch == 1 then return 1 end
  local w = char_widths[ch]
  if w == nil then
    char_count = char_count + 1
    if char_count > 65536 then char_widths, char_count = {}, 1 end
    w = vim.api.nvim_strwidth(ch)
    char_widths[ch] = w
  end
  return w
end

local function bad(ch, code)
  if code < 128 then return code < 32 or code == 127 end
  return unsafe(code) or char_width(ch) > 2
end

function M.has_control(s)
  local i = 1
  while i <= #s do
    local ch, code
    ch, code, i = decode(s, i)
    if not ch or unsafe(code) then return true end
  end
  return false
end

function M.sanitize(value)
  if value == nil or value == vim.NIL then return "", false end
  if type(value) == "number" then
    if value ~= value or math.abs(value) == math.huge then return tostring(value), false end
    return require("straps.tabular").number_text(value), false
  end
  if type(value) == "boolean" then return tostring(value), false end
  if type(value) ~= "string" then return nil end
  if not value:find("[^\32-\126]") then return value, false end
  local out, replaced, i = {}, false, 1
  while i <= #value do
    local ch, code
    ch, code, i = decode(value, i)
    if not ch or bad(ch, code) then
      out[#out + 1] = REPLACEMENT
      replaced = true
    else
      out[#out + 1] = ch
    end
  end
  return table.concat(out), replaced
end

function M.trim_end(s)
  local last = #s
  while last > 0 and s:find("^%s", last) do last = last - 1 end
  return s:sub(1, last)
end

function M.truncate(s, cells)
  if M.width(s) <= cells then return s end
  local out, used, i = {}, 0, 1
  while i <= #s do
    local start, ch = i, nil
    ch, _, i = decode(s, i)
    ch = ch or s:sub(start, start)
    local w = char_width(ch)
    if used + w > cells - 1 then break end
    out[#out + 1] = ch
    used = used + w
  end
  return table.concat(out) .. "…"
end

function M.pad(s, cells, right)
  local gap = cells - M.width(s)
  if gap <= 0 then return s end
  if right then return string.rep(" ", gap) .. s end
  return s .. string.rep(" ", gap)
end

function M.title(t)
  if t == nil then return nil end
  if type(t) ~= "string" or t == "" or not t:find("%S") or M.has_control(t) then
    return nil, "title must be a non-empty single-line string without control characters"
  end
  if M.width(t) > 200 then return nil, "title exceeds 200 cells" end
  return t
end

return M
