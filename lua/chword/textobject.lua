local config = require("chword.config")
local chword_ffi = require("chword.ffi")
local scope = require("chword.scope")
local vim_util = require("chword.vim_util")

local KIND_WHITESPACE = chword_ffi.KIND_WHITESPACE

local M = {}

local function is_ws(tokens, idx)
  return tokens[idx] ~= nil and tokens[idx].kind == KIND_WHITESPACE
end

local function is_non_ws(tokens, idx)
  return tokens[idx] ~= nil and tokens[idx].kind ~= KIND_WHITESPACE
end

---Binary search for the token index containing 0-based byte offset `col`.
---@param tokens ChwordLuaToken[]
---@param col integer
---@return integer?
local function find_token_index(tokens, col)
  local lo, hi = 1, #tokens
  while lo <= hi do
    local mid = math.floor((lo + hi) / 2)
    local tok = tokens[mid]
    if col < tok.start then
      hi = mid - 1
    elseif col >= tok.end_pos then
      lo = mid + 1
    else
      return mid
    end
  end
  return nil
end

local function range_iw(tokens, idx, count)
  local end_idx = math.min(#tokens, idx + count - 1)
  return idx, end_idx
end

local function range_aw_on_whitespace(tokens, idx, count)
  local e_idx = idx
  if is_non_ws(tokens, e_idx + 1) then
    e_idx = e_idx + 1
  end

  for _ = 1, count - 1 do
    if e_idx >= #tokens then
      break
    end
    if is_ws(tokens, e_idx + 1) then
      e_idx = e_idx + 1
    end
    if is_non_ws(tokens, e_idx + 1) then
      e_idx = e_idx + 1
    end
  end

  return idx, e_idx
end

local function range_aw_on_word(tokens, idx, count)
  local s_idx = idx
  local e_idx = idx

  if count == 1 then
    if is_ws(tokens, e_idx + 1) then
      e_idx = e_idx + 1
    elseif is_ws(tokens, s_idx - 1) then
      s_idx = s_idx - 1
    elseif config.options.cjk_aw_fallback_iw then
      return idx, idx
    end
    return s_idx, e_idx
  end

  -- Multi-count `Naw`: consume `count` word-units (each word + optional trailing whitespace).
  local consumed = 1
  if is_ws(tokens, e_idx + 1) then
    e_idx = e_idx + 1
  end

  while consumed < count and e_idx < #tokens do
    e_idx = e_idx + 1
    if tokens[e_idx].kind ~= KIND_WHITESPACE then
      consumed = consumed + 1
      if is_ws(tokens, e_idx + 1) then
        e_idx = e_idx + 1
      end
    end
  end

  if consumed == 1 and e_idx == idx and is_ws(tokens, s_idx - 1) then
    s_idx = s_idx - 1
  end
  return s_idx, e_idx
end

---Compute `[start_byte, end_last_char_start]` (both 0-based inclusive character starts)
---for `iw` or `aw`.
---@param kind "iw"|"aw"
---@param bufnr integer
---@param winid integer
---@param lnum integer
---@param line string
---@param col integer
---@param count integer
---@return integer? sel_start
---@return integer? sel_end
function M.compute_range(kind, bufnr, winid, lnum, line, col, count)
  if #line == 0 then
    return nil, nil
  end

  local view = scope.get_tokens(bufnr, winid, lnum, line, col)
  if not view or #view.tokens == 0 then
    return nil, nil
  end

  local tokens = view.tokens
  local clamped_col = math.max(0, math.min(col, #line - 1))
  local idx = find_token_index(tokens, clamped_col)
  if not idx then
    return nil, nil
  end

  local n = math.max(1, count or 1)
  local s_idx, e_idx
  if kind == "iw" then
    s_idx, e_idx = range_iw(tokens, idx, n)
  elseif is_ws(tokens, idx) then
    s_idx, e_idx = range_aw_on_whitespace(tokens, idx, n)
  else
    s_idx, e_idx = range_aw_on_word(tokens, idx, n)
  end

  return tokens[s_idx].start, tokens[e_idx].last_char_start
end

---Select text object (`iw` or `aw`) in Visual or Operator-pending mode.
---@param kind "iw"|"aw"
---@param mode "x"|"o"
---@param count? integer
function M.select(kind, mode, count)
  local bufnr = vim.api.nvim_get_current_buf()
  local winid = vim.api.nvim_get_current_win()
  local pos = vim.api.nvim_win_get_cursor(winid)
  local lnum, col = pos[1], pos[2]
  local line = vim.api.nvim_get_current_line()
  local n = count or vim.v.count1

  if #line == 0 then
    return
  end

  local sel_start, sel_end = M.compute_range(kind, bufnr, winid, lnum, line, col, n)
  if not sel_start or not sel_end then
    vim.cmd("normal! " .. (mode == "o" and "v" or "") .. n .. kind)
    return
  end

  if mode == "x" then
    local esc = vim.api.nvim_replace_termcodes("<Esc>", true, false, true)
    vim.cmd("normal! " .. esc)
  end

  vim_util.select_inclusive_charwise(winid, bufnr, lnum, sel_start, lnum, sel_end)
end

return M
