local bit = require("bit")

local M = {}

---@param b integer
---@return boolean
local function is_continuation(b)
  return bit.band(b, 0xC0) == 0x80
end

---Fast C-level scan: returns true if `str` contains any non-ASCII byte (>= 0x80).
---@param str string
---@return boolean
function M.has_non_ascii(str)
  return str:find("[\128-\255]") ~= nil
end

---Align a 0-based byte index backward to a UTF-8 character start boundary.
---@param str string
---@param idx integer
---@return integer
function M.align_floor(str, idx)
  local len = #str
  if idx <= 0 then
    return 0
  end
  if idx >= len then
    return len
  end
  while idx > 0 and is_continuation(string.byte(str, idx + 1)) do
    idx = idx - 1
  end
  return idx
end

---Align a 0-based byte index forward to a UTF-8 character start boundary (or `#str`).
---@param str string
---@param idx integer
---@return integer
function M.align_ceil(str, idx)
  local len = #str
  if idx <= 0 then
    return 0
  end
  if idx >= len then
    return len
  end
  while idx < len and is_continuation(string.byte(str, idx + 1)) do
    idx = idx + 1
  end
  return idx
end

---Return the 0-based start byte of the UTF-8 character immediately before `col`.
---@param str string
---@param col integer
---@return integer?
function M.prev_char_start(str, col)
  if col <= 0 then
    return nil
  end
  local i = math.min(col, #str) - 1
  while i > 0 and is_continuation(string.byte(str, i + 1)) do
    i = i - 1
  end
  return i
end

---Return the 0-based start byte of the UTF-8 character immediately after the char at `col`.
---@param str string
---@param col integer
---@return integer
function M.next_char_start(str, col)
  local len = #str
  if col >= len then
    return len
  end
  local i = col + 1
  while i < len and is_continuation(string.byte(str, i + 1)) do
    i = i + 1
  end
  return i
end

---Return the 0-based start byte of the last UTF-8 character in `str`, or 0 if empty.
---@param str string
---@return integer
function M.last_char_start(str)
  if #str == 0 then
    return 0
  end
  return M.prev_char_start(str, #str) or 0
end

return M
