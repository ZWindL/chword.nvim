local config = require("chword.config")
local chword_ffi = require("chword.ffi")
local cache = require("chword.cache")
local utf8 = require("chword.utf8")

local M = {}

---@class ChwordSegmentedView
---@field tokens ChwordLuaToken[]
---@field slice_start integer 0-based physical line byte offset where slice starts
---@field slice_end integer 0-based physical line byte offset where slice ends
---@field is_full_line boolean

-- Last windowed slice cache for fast consecutive motions inside a long line.
local last_window_entry = nil

local function make_opts_sig(bufnr)
  local o = config.options
  local isk = o.respect_iskeyword and vim.bo[bufnr].iskeyword or ""
  return string.format("%d:%d:%s", o.merge_punctuation and 1 or 0, o.respect_iskeyword and 1 or 0, isk)
end

local function segment_slice_raw(bufnr, slice)
  local o = config.options
  return chword_ffi.segment(slice, {
    merge_punctuation = o.merge_punctuation,
    respect_iskeyword = o.respect_iskeyword,
    iskeyword = o.respect_iskeyword and vim.bo[bufnr].iskeyword or "",
  })
end

---Segment the full physical line with `(bufnr, changedtick, lnum, opts)` LRU caching.
---@return ChwordSegmentedView?
local function get_full_line_view(bufnr, changedtick, lnum, line, opts_sig)
  local key = cache.line_key(bufnr, changedtick, lnum, opts_sig)
  local cached = cache.get(key)
  if cached then
    return cached
  end

  local tokens = segment_slice_raw(bufnr, line)
  if not tokens then
    return nil
  end

  local view = {
    tokens = tokens,
    slice_start = 0,
    slice_end = #line,
    is_full_line = true,
  }
  cache.put(key, view)
  return view
end

---Compute UTF-8-aligned byte bounds `[slice_start, slice_end)` centered on `col`.
---@param line string
---@param col integer
---@param radius integer
---@return integer slice_start
---@return integer slice_end
local function compute_centered_slice(line, col, radius)
  local len = #line
  if len <= radius * 2 then
    return 0, len
  end
  local col_clamped = math.max(0, math.min(col, len))
  local slice_start = utf8.align_floor(line, math.max(0, col_clamped - radius))
  local slice_end = utf8.align_ceil(line, math.min(len, col_clamped + radius))
  return slice_start, slice_end
end

local function compute_scope_radius(scope_kind, winid, padding)
  if scope_kind ~= "virtual_line" then
    return math.max(padding * 4, 512)
  end
  local info = vim.fn.getwininfo(winid)
  local textoff = (info and info[1] and info[1].textoff) or 0
  local win_width = math.max(20, vim.api.nvim_win_get_width(winid) - textoff)
  -- ~2 bytes per display column comfortably covers one wrapped screen line for both ASCII and CJK.
  return math.max(win_width * 2, 160) + padding
end

local function try_reuse_window_cache(bufnr, changedtick, lnum, opts_sig, col, len, safe_margin)
  local entry = last_window_entry
  if
    not entry
    or entry.bufnr ~= bufnr
    or entry.changedtick ~= changedtick
    or entry.lnum ~= lnum
    or entry.opts_sig ~= opts_sig
  then
    return nil
  end

  local left_ok = (entry.slice_start == 0) or (col >= entry.slice_start + safe_margin)
  local right_ok = (entry.slice_end == len) or (col <= entry.slice_end - safe_margin)
  if left_ok and right_ok then
    return entry.view
  end
  return nil
end

local function shift_tokens(tokens, offset)
  if offset == 0 then
    return
  end
  for i = 1, #tokens do
    local t = tokens[i]
    t.start = t.start + offset
    t.end_pos = t.end_pos + offset
    t.last_char_start = t.last_char_start + offset
  end
end

local function resolve_effective_scope(line_len)
  local o = config.options
  if o.segment_scope ~= "auto" then
    return o.segment_scope
  end
  return (line_len <= o.max_line_bytes) and "line" or "window"
end

---Segment a buffer line according to the configured `segment_scope`.
---Returns `nil` if FFI segmentation failed (e.g. invalid UTF-8 or missing library).
---@param bufnr integer
---@param winid integer
---@param lnum integer 1-based line number
---@param line string
---@param col integer 0-based cursor byte offset
---@return ChwordSegmentedView?
function M.get_tokens(bufnr, winid, lnum, line, col)
  local len = #line
  if len == 0 then
    return { tokens = {}, slice_start = 0, slice_end = 0, is_full_line = true }
  end

  local changedtick = vim.api.nvim_buf_get_changedtick(bufnr)
  local opts_sig = make_opts_sig(bufnr)
  local effective_scope = resolve_effective_scope(len)

  if effective_scope == "line" then
    return get_full_line_view(bufnr, changedtick, lnum, line, opts_sig)
  end

  local padding = config.options.window_padding_bytes
  local safe_margin = math.max(32, math.floor(padding / 2))
  local reused = try_reuse_window_cache(bufnr, changedtick, lnum, opts_sig, col, len, safe_margin)
  if reused then
    return reused
  end

  local radius = compute_scope_radius(effective_scope, winid, padding)
  local slice_start, slice_end = compute_centered_slice(line, col, radius)
  if slice_start == 0 and slice_end == len then
    return get_full_line_view(bufnr, changedtick, lnum, line, opts_sig)
  end

  local tokens = segment_slice_raw(bufnr, line:sub(slice_start + 1, slice_end))
  if not tokens then
    return nil
  end
  shift_tokens(tokens, slice_start)

  local view = {
    tokens = tokens,
    slice_start = slice_start,
    slice_end = slice_end,
    is_full_line = false,
  }
  last_window_entry = {
    bufnr = bufnr,
    changedtick = changedtick,
    lnum = lnum,
    opts_sig = opts_sig,
    slice_start = slice_start,
    slice_end = slice_end,
    view = view,
  }
  return view
end

function M.clear_cache()
  cache.clear()
  last_window_entry = nil
end

return M
