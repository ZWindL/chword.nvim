local chword_ffi = require("chword.ffi")
local scope = require("chword.scope")
local utf8 = require("chword.utf8")
local vim_util = require("chword.vim_util")

local KIND_WHITESPACE = chword_ffi.KIND_WHITESPACE

local M = {}

--------------------------------------------------------------------------------
-- Window-aware token scanning primitives
--------------------------------------------------------------------------------

---Scan forward across possibly windowed slices of `line` for the first non-whitespace
---token matching `predicate(tok)`. When `require_complete_end` is true, re-windows
---rightward if the match touches a non-EOL slice boundary.
local function scan_forward(bufnr, winid, lnum, line, anchor_col, predicate, require_complete_end)
  local len = #line
  if len == 0 then
    return nil
  end

  local anchor = math.max(0, math.min(anchor_col, len))
  while true do
    local view = scope.get_tokens(bufnr, winid, lnum, line, anchor)
    if not view then
      return nil
    end
    local tokens = view.tokens
    for i = 1, #tokens do
      local tok = tokens[i]
      if tok.kind ~= KIND_WHITESPACE and predicate(tok) then
        if require_complete_end and not view.is_full_line and view.slice_end < len and i == #tokens then
          anchor = math.min(len, view.slice_end)
          break
        end
        return tok
      end
    end
    if view.is_full_line or view.slice_end >= len then
      return nil
    end
    anchor = math.min(len, view.slice_end)
  end
end

---Scan backward across possibly windowed slices of `line` for the last non-whitespace
---token matching `predicate(tok)`. When `require_complete_start` is true, re-windows
---leftward if the match touches a non-BOL slice boundary.
local function scan_backward(bufnr, winid, lnum, line, anchor_col, predicate, require_complete_start)
  local len = #line
  if len == 0 then
    return nil
  end

  local anchor = math.max(0, math.min(anchor_col, len))
  while true do
    local view = scope.get_tokens(bufnr, winid, lnum, line, anchor)
    if not view then
      return nil
    end
    local tokens = view.tokens
    for i = #tokens, 1, -1 do
      local tok = tokens[i]
      if tok.kind ~= KIND_WHITESPACE and predicate(tok) then
        if require_complete_start and not view.is_full_line and view.slice_start > 0 and i == 1 then
          anchor = math.max(0, view.slice_start - 1)
          break
        end
        return tok
      end
    end
    if view.is_full_line or view.slice_start <= 0 then
      return nil
    end
    anchor = math.max(0, view.slice_start - 1)
  end
end

local function find_next_word_start(bufnr, winid, lnum, line, col)
  if col >= #line then
    return nil
  end
  return scan_forward(bufnr, winid, lnum, line, math.max(0, col), function(t)
    return t.start > col
  end, false)
end

local function find_first_word(bufnr, winid, lnum, line)
  return scan_forward(bufnr, winid, lnum, line, 0, function()
    return true
  end, true)
end

local function find_prev_word_start(bufnr, winid, lnum, line, col)
  if col <= 0 then
    return nil
  end
  return scan_backward(bufnr, winid, lnum, line, col, function(t)
    return t.start < col
  end, true)
end

local function find_last_word(bufnr, winid, lnum, line)
  return scan_backward(bufnr, winid, lnum, line, #line, function()
    return true
  end, true)
end

local function find_next_word_end(bufnr, winid, lnum, line, col)
  return scan_forward(bufnr, winid, lnum, line, col, function(t)
    return t.last_char_start > col
  end, true)
end

local function find_prev_word_end(bufnr, winid, lnum, line, col)
  if col <= 0 then
    return nil
  end
  return scan_backward(bufnr, winid, lnum, line, col, function(t)
    return t.last_char_start < col
  end, false)
end

local function is_cursor_on_whitespace(bufnr, winid, lnum, col)
  local line = vim_util.get_line(bufnr, lnum)
  if #line == 0 or col >= #line then
    return true
  end
  local view = scope.get_tokens(bufnr, winid, lnum, line, col)
  if not view then
    return false
  end
  for i = 1, #view.tokens do
    local tok = view.tokens[i]
    if tok.start <= col and col < tok.end_pos then
      return tok.kind == KIND_WHITESPACE
    end
  end
  return false
end

--------------------------------------------------------------------------------
-- Single-step motion state transitions (w / b / e / ge)
--------------------------------------------------------------------------------

local function step_w(bufnr, winid, lnum, col, line_count)
  local line = vim_util.get_line(bufnr, lnum)
  local tok = find_next_word_start(bufnr, winid, lnum, line, col)
  if tok then
    return lnum, tok.start
  end

  for next_l = lnum + 1, line_count do
    local next_line = vim_util.get_line(bufnr, next_l)
    if next_line == "" then
      return next_l, 0 -- Vim `w` stops on empty lines
    end
    local first = find_first_word(bufnr, winid, next_l, next_line)
    if first then
      return next_l, first.start
    end
  end

  return line_count, utf8.last_char_start(vim_util.get_line(bufnr, line_count))
end

local function step_b(bufnr, winid, lnum, col)
  local line = vim_util.get_line(bufnr, lnum)
  local tok = find_prev_word_start(bufnr, winid, lnum, line, col)
  if tok then
    return lnum, tok.start
  end

  for prev_l = lnum - 1, 1, -1 do
    local prev_line = vim_util.get_line(bufnr, prev_l)
    if prev_line == "" then
      return prev_l, 0 -- Vim `b` stops on empty lines
    end
    local last = find_last_word(bufnr, winid, prev_l, prev_line)
    if last then
      return prev_l, last.start
    end
  end

  return 1, 0
end

local function step_e(bufnr, winid, lnum, col, line_count)
  local line = vim_util.get_line(bufnr, lnum)
  local tok = find_next_word_end(bufnr, winid, lnum, line, col)
  if tok then
    return lnum, tok.last_char_start
  end

  -- Vim `e` skips empty and whitespace-only lines
  for next_l = lnum + 1, line_count do
    local next_line = vim_util.get_line(bufnr, next_l)
    if next_line ~= "" then
      local first = find_first_word(bufnr, winid, next_l, next_line)
      if first then
        return next_l, first.last_char_start
      end
    end
  end

  return line_count, utf8.last_char_start(vim_util.get_line(bufnr, line_count))
end

local function step_ge(bufnr, winid, lnum, col)
  local line = vim_util.get_line(bufnr, lnum)
  local tok = find_prev_word_end(bufnr, winid, lnum, line, col)
  if tok then
    return lnum, tok.last_char_start
  end

  for prev_l = lnum - 1, 1, -1 do
    local prev_line = vim_util.get_line(bufnr, prev_l)
    if prev_line == "" then
      return prev_l, 0
    end
    local last = find_last_word(bufnr, winid, prev_l, prev_line)
    if last then
      return prev_l, last.last_char_start
    end
  end

  return 1, 0
end

local STEP_FN = {
  w = step_w,
  b = step_b,
  e = step_e,
  ge = step_ge,
}

local function repeat_step(step_fn, count, bufnr, winid, lnum, col, line_count)
  for _ = 1, count do
    local nl, nc = step_fn(bufnr, winid, lnum, col, line_count)
    if nl == lnum and nc == col then
      break
    end
    lnum, col = nl, nc
  end
  return lnum, col
end

--------------------------------------------------------------------------------
-- Operator-pending implementations (one focused handler per motion)
--------------------------------------------------------------------------------

local function operator_e(ctx)
  if #ctx.orig_line == 0 and ctx.orig_lnum == ctx.line_count then
    return
  end
  local end_lnum, end_col = repeat_step(step_e, ctx.count, ctx.bufnr, ctx.winid, ctx.orig_lnum, ctx.orig_col, ctx.line_count)
  vim_util.select_inclusive_charwise(ctx.winid, ctx.bufnr, ctx.orig_lnum, ctx.orig_col, end_lnum, end_col)
end

local function operator_w(ctx)
  local on_ws = is_cursor_on_whitespace(ctx.bufnr, ctx.winid, ctx.orig_lnum, ctx.orig_col)

  -- Vim special rule (`:h cw`):
  -- On non-whitespace, `Ncw` behaves identically to `Nce` (preserving trailing whitespace).
  if ctx.op == "c" and #ctx.orig_line > 0 and not on_ws then
    operator_e(ctx)
    return
  end

  -- On whitespace with count > 1, `Ncw` consumes whitespace then acts like `(N-1)ce`.
  if ctx.op == "c" and ctx.count > 1 and #ctx.orig_line > 0 and on_ws then
    local end_lnum, end_col = repeat_step(step_e, ctx.count - 1, ctx.bufnr, ctx.winid, ctx.orig_lnum, ctx.orig_col, ctx.line_count)
    vim_util.select_inclusive_charwise(ctx.winid, ctx.bufnr, ctx.orig_lnum, ctx.orig_col, end_lnum, end_col)
    return
  end

  -- Advance `count - 1` steps freely, then resolve the final step within the line so that
  -- operating on the last word of a line never eats its newline (Vim `:h exclusive`).
  local cur_lnum, cur_col = repeat_step(step_w, ctx.count - 1, ctx.bufnr, ctx.winid, ctx.orig_lnum, ctx.orig_col, ctx.line_count)
  local cur_line = vim_util.get_line(ctx.bufnr, cur_lnum)

  if #cur_line == 0 then
    if cur_lnum > ctx.orig_lnum then
      local prev_line = vim_util.get_line(ctx.bufnr, cur_lnum - 1)
      vim_util.select_inclusive_charwise(ctx.winid, ctx.bufnr, ctx.orig_lnum, ctx.orig_col, cur_lnum - 1, utf8.last_char_start(prev_line))
    end
    return
  end

  local next_tok = find_next_word_start(ctx.bufnr, ctx.winid, cur_lnum, cur_line, cur_col)
  local end_col = next_tok and utf8.prev_char_start(cur_line, next_tok.start) or utf8.last_char_start(cur_line)
  if end_col and (cur_lnum > ctx.orig_lnum or end_col >= ctx.orig_col) then
    vim_util.select_inclusive_charwise(ctx.winid, ctx.bufnr, ctx.orig_lnum, ctx.orig_col, cur_lnum, end_col)
  end
end

local function operator_b(ctx)
  local lnum, col = repeat_step(step_b, ctx.count, ctx.bufnr, ctx.winid, ctx.orig_lnum, ctx.orig_col, ctx.line_count)
  if lnum == ctx.orig_lnum and col == ctx.orig_col then
    return
  end
  -- Moving cursor directly in operator-pending mode is natively charwise exclusive.
  vim.api.nvim_win_set_cursor(ctx.winid, { lnum, col })
end

local function operator_ge(ctx)
  local lnum, col = repeat_step(step_ge, ctx.count, ctx.bufnr, ctx.winid, ctx.orig_lnum, ctx.orig_col, ctx.line_count)
  if lnum == ctx.orig_lnum and col == ctx.orig_col then
    return
  end
  vim_util.select_inclusive_charwise(ctx.winid, ctx.bufnr, lnum, col, ctx.orig_lnum, ctx.orig_col)
end

local OPERATOR_FN = {
  w = operator_w,
  b = operator_b,
  e = operator_e,
  ge = operator_ge,
}

--------------------------------------------------------------------------------
-- Public entry points
--------------------------------------------------------------------------------

---Execute Normal or Visual mode motion (`w`, `b`, `e`, `ge`).
---@param motion_name "w"|"b"|"e"|"ge"
---@param count? integer
function M.move(motion_name, count)
  local step_fn = STEP_FN[motion_name]
  if not step_fn then
    return
  end

  local bufnr = vim.api.nvim_get_current_buf()
  local winid = vim.api.nvim_get_current_win()
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local pos = vim.api.nvim_win_get_cursor(winid)
  local lnum, col = pos[1], pos[2]
  local n = count or vim.v.count1

  local cur_line = vim_util.get_line(bufnr, lnum)
  if #cur_line > 0 and scope.get_tokens(bufnr, winid, lnum, cur_line, col) == nil then
    vim.cmd("normal! " .. n .. motion_name)
    return
  end

  local target_lnum, target_col = repeat_step(step_fn, n, bufnr, winid, lnum, col, line_count)
  vim.api.nvim_win_set_cursor(winid, { target_lnum, target_col })
end

---Execute Operator-pending mode motion (`w`, `b`, `e`, `ge`).
---@param motion_name "w"|"b"|"e"|"ge"
---@param count? integer
function M.operator(motion_name, count)
  local handler = OPERATOR_FN[motion_name]
  if not handler then
    return
  end

  local bufnr = vim.api.nvim_get_current_buf()
  local winid = vim.api.nvim_get_current_win()
  local pos = vim.api.nvim_win_get_cursor(winid)
  local orig_lnum, orig_col = pos[1], pos[2]
  local orig_line = vim_util.get_line(bufnr, orig_lnum)
  local n = count or vim.v.count1

  if #orig_line > 0 and scope.get_tokens(bufnr, winid, orig_lnum, orig_line, orig_col) == nil then
    vim.cmd("normal! " .. n .. motion_name)
    return
  end

  handler({
    bufnr = bufnr,
    winid = winid,
    line_count = vim.api.nvim_buf_line_count(bufnr),
    orig_lnum = orig_lnum,
    orig_col = orig_col,
    orig_line = orig_line,
    count = n,
    op = vim.v.operator,
  })
end

return M
