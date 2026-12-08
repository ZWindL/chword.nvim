-- Benchmark script for chword.nvim segmentation scopes and caching
-- Run with:
--   XDG_STATE_HOME=/tmp nvim --headless --clean -i NONE -u tests/nvim/benchmark.lua

vim.opt.runtimepath:prepend(vim.fn.getcwd())

local chword = require("chword")
local scope = require("chword.scope")

local function bench(label, iterations, fn)
  -- Warmup
  fn()
  local t0 = vim.uv.hrtime()
  for _ = 1, iterations do
    fn()
  end
  local elapsed_ms = (vim.uv.hrtime() - t0) / 1e6
  local per_call_us = (elapsed_ms * 1000) / iterations
  io.write(string.format("  %-48s %7.2f ms total | %7.2f us/op\n", label, elapsed_ms, per_call_us))
end

io.write("\n=== chword.nvim Benchmarks ===\n\n")

local normal_line = 'local msg = "我今天学习了人工智能和自然语言处理，非常有趣！" -- 获取用户名称'
local long_unit = "人工智能和自然语言处理让中文编辑体验更加流畅，"
local long_line_14kb = string.rep(long_unit, 200)

vim.api.nvim_buf_set_lines(0, 0, -1, false, { normal_line, long_line_14kb })
local bufnr = vim.api.nvim_get_current_buf()
local winid = vim.api.nvim_get_current_win()

-- 1. Normal line (~100B)
chword.setup({ segment_scope = "line" })
bench("Normal line (~100B) - cold (cache cleared)", 500, function()
  scope.clear_cache()
  scope.get_tokens(bufnr, winid, 1, normal_line, 0)
end)

scope.clear_cache()
scope.get_tokens(bufnr, winid, 1, normal_line, 0)
bench("Normal line (~100B) - cache hit", 5000, function()
  scope.get_tokens(bufnr, winid, 1, normal_line, 0)
end)

-- 2. Long paragraph (~14KB)
local mid_col = math.floor(#long_line_14kb / 2)

chword.setup({ segment_scope = "line" })
bench("14KB paragraph - scope='line' cold", 100, function()
  scope.clear_cache()
  scope.get_tokens(bufnr, winid, 2, long_line_14kb, mid_col)
end)

chword.setup({ segment_scope = "window", window_padding_bytes = 128 })
bench("14KB paragraph - scope='window' cold", 200, function()
  scope.clear_cache()
  scope.get_tokens(bufnr, winid, 2, long_line_14kb, mid_col)
end)

scope.clear_cache()
scope.get_tokens(bufnr, winid, 2, long_line_14kb, mid_col)
bench("14KB paragraph - scope='window' warm", 5000, function()
  scope.get_tokens(bufnr, winid, 2, long_line_14kb, mid_col)
end)

chword.setup({ segment_scope = "virtual_line", window_padding_bytes = 128 })
bench("14KB paragraph - scope='virtual_line' cold", 200, function()
  scope.clear_cache()
  scope.get_tokens(bufnr, winid, 2, long_line_14kb, mid_col)
end)

io.write("\n")
vim.cmd("qa!")
