local config = require("chword.config")
local chword_ffi = require("chword.ffi")
local utf8 = require("chword.utf8")
local vim_util = require("chword.vim_util")

local M = {}

local FORWARD_ACTIONS = { w = true, e = true }
local BACKWARD_ACTIONS = { b = true, ge = true }

---Check whether chword is enabled for the current buffer/window (ignoring text content).
---@param bufnr integer
---@param winid integer
---@return boolean
function M.is_enabled_for_buffer(bufnr, winid)
  if not chword_ffi.is_available() then
    return false
  end

  local bo = vim.bo[bufnr]
  if config.is_buftype_disabled(bo.buftype) or config.is_filetype_disabled(bo.filetype) then
    return false
  end

  local pred = config.options.enabled
  if pred then
    local ok, res = pcall(pred, bufnr, winid)
    if not ok or not res then
      return false
    end
  end

  return true
end

---Peek in `direction` (`1` = down, `-1` = up) to check whether crossing a line boundary
---from an ASCII line enters a non-ASCII line.
---@param bufnr integer
---@param lnum integer
---@param direction 1|-1
---@return boolean
local function adjacent_target_has_non_ascii(bufnr, lnum, direction)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local target = lnum + direction
  while target >= 1 and target <= line_count do
    local line = vim_util.get_line(bufnr, target)
    if line == "" then
      -- In Vim, empty lines are valid stops and purely ASCII.
      return false
    end
    if line:find("%S") then
      return utf8.has_non_ascii(line)
    end
    target = target + direction
  end
  return false
end

---Check whether a motion on a pure-ASCII line might cross into a non-ASCII neighbor line.
local function might_cross_into_non_ascii(bufnr, lnum, col, line, action, mode)
  local count = vim.v.count1
  local direction = FORWARD_ACTIONS[action] and 1 or (BACKWARD_ACTIONS[action] and -1 or nil)
  if not direction then
    return false
  end

  if count > 1 then
    return adjacent_target_has_non_ascii(bufnr, lnum, direction)
  end

  if direction == 1 then
    -- Near EOL on a pure-ASCII line: `w`/`e` in Normal/Visual may cross into next line.
    if mode == "o" then
      return false
    end
    local rest = line:sub(col + 1)
    if rest == "" or not rest:find("%s+%S") then
      return adjacent_target_has_non_ascii(bufnr, lnum, 1)
    end
    return false
  end

  -- Near BOL on a pure-ASCII line: `b`/`ge` crosses into previous line.
  local prefix = line:sub(1, col)
  if prefix == "" or not prefix:find("%S") then
    return adjacent_target_has_non_ascii(bufnr, lnum, -1)
  end
  return false
end

---Determine whether `action` should fall back (to native Vim or custom `fallback_handler`).
---@param action string "w"|"b"|"e"|"ge"|"iw"|"aw"
---@param mode string "n"|"x"|"o"
---@return boolean
function M.should_fallback(action, mode)
  local bufnr = vim.api.nvim_get_current_buf()
  local winid = vim.api.nvim_get_current_win()

  if not M.is_enabled_for_buffer(bufnr, winid) then
    return true
  end

  if not config.options.fallback_pure_ascii then
    return false
  end

  local pos = vim.api.nvim_win_get_cursor(winid)
  local lnum, col = pos[1], pos[2]
  local line = vim.api.nvim_get_current_line()

  if utf8.has_non_ascii(line) then
    return false
  end

  -- Text objects operate strictly within the current line.
  if action == "iw" or action == "aw" then
    return true
  end

  return not might_cross_into_non_ascii(bufnr, lnum, col, line, action, mode)
end

---Compute the expr-mapping return string when falling back.
---@param action string
---@param mode string
---@return string
function M.expr_for_fallback(action, mode)
  if config.options.fallback_handler == "native" then
    return action
  end
  return string.format("<Cmd>lua require('chword')._dispatch_fallback(%q, %q)<CR>", action, mode)
end

---Execute custom `fallback_handler` (invoked from `<Cmd>` outside textlock).
---@param action string
---@param mode string
function M.dispatch_custom(action, mode)
  local handler = config.options.fallback_handler
  if type(handler) ~= "function" then
    return
  end

  local ctx = {
    action = action,
    mode = mode,
    count = vim.v.count1,
    operator = mode == "o" and vim.v.operator or nil,
    bufnr = vim.api.nvim_get_current_buf(),
    winid = vim.api.nvim_get_current_win(),
  }
  local res = handler(ctx)
  if type(res) == "string" and res ~= "" then
    local keys = vim.api.nvim_replace_termcodes(res, true, false, true)
    vim.api.nvim_feedkeys(keys, "nt", false)
  end
end

return M
