-- Headless Neovim integration test suite for chword.nvim
-- Run with:
--   XDG_STATE_HOME=/tmp nvim --headless --clean -i NONE -u tests/nvim/run.lua

vim.opt.runtimepath:prepend(vim.fn.getcwd())

local chword = require("chword")
local build = require("chword.build")
local vim_util = require("chword.vim_util")

local passed = 0
local failed = 0
local failures = {}

local function eq(actual, expected, msg)
  if not vim.deep_equal(actual, expected) then
    error(
      string.format(
        "%s\n  expected: %s\n  actual:   %s",
        msg or "assertion failed",
        vim.inspect(expected),
        vim.inspect(actual)
      ),
      2
    )
  end
end

local function ok(cond, msg)
  if not cond then
    error(msg or "expected truthy value", 2)
  end
end

local function test(name, fn)
  -- Reset options and buffer state before each test
  vim.cmd("enew!")
  vim.bo.filetype = ""
  vim.bo.buftype = ""
  vim.bo.iskeyword = "@,48-57,_,192-255"
  vim.o.selection = "inclusive"
  chword.setup()

  local status, err = pcall(fn)
  if status then
    passed = passed + 1
    io.write(string.format("  [PASS] %s\n", name))
  else
    failed = failed + 1
    table.insert(failures, { name = name, err = err })
    io.write(string.format("  [FAIL] %s\n    %s\n", name, tostring(err)))
  end
end

local function set_buf(lines, lnum, col)
  vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  vim.api.nvim_win_set_cursor(0, { lnum or 1, col or 0 })
end

local function feed(keys)
  local tc = vim.api.nvim_replace_termcodes(keys, true, false, true)
  vim.api.nvim_feedkeys(tc, "mx", false)
end

local function cursor()
  return vim.api.nvim_win_get_cursor(0)
end

local function lines()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

---Find 0-based byte offset of `substr` in `str`.
local function byte_of(str, substr, init)
  local s = str:find(substr, init or 1, true)
  assert(s, "substring not found: " .. substr)
  return s - 1
end

io.write("\n=== chword.nvim Neovim Integration Tests ===\n\n")

-- 1. Core FFI & API
test("FFI loads native library and segments Chinese sentence", function()
  ok(chword.is_available(), "native library should be loaded")
  local text = "我今天学习了人工智能，非常有趣！"
  local tokens = chword.segment_line(text)
  ok(tokens and #tokens > 5, "should return multiple tokens")
  local words = {}
  for _, t in ipairs(tokens) do
    table.insert(words, text:sub(t.start + 1, t.end_pos))
  end
  eq(words, { "我", "今天", "学习", "了", "人工", "智能", "，", "非常", "有趣", "！" })
end)

test("FFI safely returns nil on invalid UTF-8 without crashing", function()
  local bad = "\255\254\128\129"
  eq(chword.segment_line(bad), nil)
end)

-- 2. Normal mode motions: w / b / e / ge
test("Normal mode w/b/e/ge on Chinese sentence", function()
  local line = "我今天学习了人工智能"
  set_buf({ line }, 1, 0)

  local stops = { cursor()[2] }
  for _ = 1, 6 do
    feed("w")
    table.insert(stops, cursor()[2])
  end
  -- 我 | 今天 | 学习 | 了 | 人工 | 智能 -> last w moves to last char of 智能 ('能')
  eq(stops, {
    byte_of(line, "我"),
    byte_of(line, "今天"),
    byte_of(line, "学习"),
    byte_of(line, "了"),
    byte_of(line, "人工"),
    byte_of(line, "智能"),
    byte_of(line, "能"),
  })

  -- Now walk backward with `b`
  feed("b")
  eq(cursor()[2], byte_of(line, "智能"))
  feed("b")
  eq(cursor()[2], byte_of(line, "人工"))
  feed("2b")
  eq(cursor()[2], byte_of(line, "学习"))

  -- Walk forward with `e`
  set_buf({ line }, 1, 0)
  feed("e")
  eq(cursor()[2], byte_of(line, "天")) -- end of 今天
  feed("2e")
  eq(cursor()[2], byte_of(line, "了")) -- 学习 -> 了

  -- Walk backward with `ge`
  feed("ge")
  eq(cursor()[2], byte_of(line, "习")) -- end of 学习
  feed("ge")
  eq(cursor()[2], byte_of(line, "天")) -- end of 今天
end)

test("Normal mode count prefix 3w / 2b / 2e / 2ge", function()
  local line = "我今天学习了人工智能"
  set_buf({ line }, 1, 0)
  feed("3w")
  eq(cursor()[2], byte_of(line, "了"))
  feed("2w")
  eq(cursor()[2], byte_of(line, "智能"))
  feed("3b")
  eq(cursor()[2], byte_of(line, "学习"))
end)

test("Cross-line motions with empty lines", function()
  set_buf({ "你好世界", "", "测试编程" }, 1, 0)
  feed("w")
  eq(cursor(), { 1, byte_of("你好世界", "世界") })
  feed("w")
  eq(cursor(), { 2, 0 }) -- stops on empty line
  feed("w")
  eq(cursor(), { 3, 0 }) -- first word of line 3
  feed("b")
  eq(cursor(), { 2, 0 }) -- stops on empty line going back
  feed("b")
  eq(cursor(), { 1, byte_of("你好世界", "世界") })

  -- `e` skips empty lines
  set_buf({ "你好", "", "测试" }, 1, byte_of("你好", "好"))
  feed("e")
  eq(cursor(), { 3, byte_of("测试", "试") })
end)

test("merge_punctuation option true vs false", function()
  local line = "（“你好”，世界！）"
  chword.setup({ merge_punctuation = true })
  set_buf({ line }, 1, 0)
  feed("w")
  eq(cursor()[2], byte_of(line, "你好"))
  feed("w")
  eq(cursor()[2], byte_of(line, "”"))
  feed("w")
  eq(cursor()[2], byte_of(line, "世界"))

  chword.setup({ merge_punctuation = false })
  set_buf({ line }, 1, 0)
  feed("w")
  eq(cursor()[2], byte_of(line, "“"))
  feed("w")
  eq(cursor()[2], byte_of(line, "你好"))
  feed("w")
  eq(cursor()[2], byte_of(line, "”"))
  feed("w")
  eq(cursor()[2], byte_of(line, "，"))
end)

test("Mixed code and Chinese comment respects iskeyword", function()
  local line = 'local user_name = "你好世界" -- 获取用户'
  set_buf({ line }, 1, 0)
  feed("w")
  eq(cursor()[2], byte_of(line, "user_name"))
  feed("w")
  eq(cursor()[2], byte_of(line, "="))
  feed("w")
  eq(cursor()[2], byte_of(line, '"'))
  feed("w")
  eq(cursor()[2], byte_of(line, "你好"))
  feed("w")
  eq(cursor()[2], byte_of(line, "世界"))

  -- Custom iskeyword with `-`
  vim.bo.iskeyword = "@,48-57,_,192-255,-"
  local css_line = "background-color: 中文测试;"
  set_buf({ css_line }, 1, 0)
  feed("w")
  eq(cursor()[2], byte_of(css_line, ":"))
end)

-- 3. Visual mode motions
test("Visual mode v/V/<C-v> with w/b/e", function()
  local line = "你好世界编程"
  set_buf({ line }, 1, 0)
  feed("vey")
  eq(vim.fn.getreg('"'), "你好")

  set_buf({ line }, 1, byte_of(line, "世界"))
  feed("vby")
  eq(vim.fn.getreg('"'), "你好世")

  -- Linewise V and blockwise <C-v> should not error
  set_buf({ "你好世界", "测试编程" }, 1, 0)
  feed("Vwjy")
  eq(vim.fn.getreg('"'), "你好世界\n测试编程\n")
  set_buf({ "你好世界", "测试编程" }, 1, 0)
  feed("<C-v>jwy")
  ok(#vim.fn.getreg('"') > 0)
end)

-- 4. Operator-pending motions & dot-repeat
test("Operator dw: intra-line, trailing whitespace, and EOL no-newline-eat", function()
  -- Pure CJK adjacent words
  set_buf({ "你好世界编程" }, 1, 0)
  feed("dw")
  eq(lines(), { "世界编程" })
  feed(".")
  eq(lines(), { "编程" })

  -- Word with trailing spaces
  set_buf({ "你好   世界" }, 1, 0)
  feed("dw")
  eq(lines(), { "世界" })

  -- Last word on line must NOT eat newline!
  set_buf({ "你好 世界", "第二行" }, 1, byte_of("你好 世界", "世界"))
  feed("dw")
  eq(lines(), { "你好 ", "第二行" })

  -- 2dw / d2w
  set_buf({ "你好世界编程测试" }, 1, 0)
  feed("2dw")
  eq(lines(), { "编程测试" })

  set_buf({ "你好世界编程测试" }, 1, 0)
  feed("d2w")
  eq(lines(), { "编程测试" })
end)

test("Operator cw preserves trailing whitespace and supports dot-repeat", function()
  set_buf({ "你好 世界 编程" }, 1, 0)
  feed("cwA<Esc>")
  eq(lines(), { "A 世界 编程" })
  -- Move to 世界 and repeat with `.`
  feed("w.")
  eq(lines(), { "A A 编程" })

  -- cw on whitespace deletes only whitespace
  set_buf({ "   你好" }, 1, 0)
  feed("cwX<Esc>")
  eq(lines(), { "X你好" })
end)

test("Operator de / ce / ye are inclusive on multi-byte endings", function()
  set_buf({ "你好 世界" }, 1, 0)
  feed("de")
  eq(lines(), { " 世界" })

  set_buf({ "你好世界编程" }, 1, 0)
  feed("ceX<Esc>")
  eq(lines(), { "X世界编程" })
  feed("l.")
  eq(lines(), { "XX编程" })

  set_buf({ "你好世界" }, 1, 0)
  feed("ye")
  eq(vim.fn.getreg('"'), "你好")
end)

test("Operator db / dge backward exclusive vs inclusive", function()
  -- db is exclusive (keeps cursor char '编')
  local line = "你好世界编程"
  set_buf({ line }, 1, byte_of(line, "编程"))
  feed("db")
  eq(lines(), { "你好编程" })
  feed(".")
  eq(lines(), { "编程" })

  -- db at col 0 deletes previous line's last word without eating newline (matches native Vim `:h exclusive`)
  set_buf({ "你好世界", "测试" }, 2, 0)
  feed("db")
  eq(lines(), { "你好", "测试" })

  -- dge is backward inclusive (deletes cursor char '编' and back to end of '世界' -> '界')
  set_buf({ "你好世界编程" }, 1, byte_of("你好世界编程", "编"))
  feed("dge")
  eq(lines(), { "你好世程" })
end)

test("selection=exclusive compatibility for de / diw / daw", function()
  vim.o.selection = "exclusive"
  set_buf({ "你好世界编程" }, 1, 0)
  feed("de")
  eq(lines(), { "世界编程" })

  set_buf({ "你好世界编程" }, 1, byte_of("你好世界编程", "界"))
  feed("diw")
  eq(lines(), { "你好编程" })

  -- EOL word with selection=exclusive
  set_buf({ "你好世界" }, 1, byte_of("你好世界", "界"))
  feed("diw")
  eq(lines(), { "你好" })
end)

test("respect_iskeyword = false treats contractions and decimals as single ICU words", function()
  chword.setup({ respect_iskeyword = false })
  local line = "测试 don't 3.14 结束"
  set_buf({ line }, 1, byte_of(line, "don't"))
  feed("diw")
  eq(lines(), { "测试  3.14 结束" })

  set_buf({ line }, 1, byte_of(line, "3.14"))
  feed("diw")
  eq(lines(), { "测试 don't  结束" })
end)

test("Operatorfunc (e.g. surround-like custom operator) works with iw", function()
  _G._test_surround_op = function(motion_type)
    eq(motion_type, "char")
    local s = vim.api.nvim_buf_get_mark(0, "[")
    local e = vim.api.nvim_buf_get_mark(0, "]")
    local line = vim.api.nvim_buf_get_lines(0, s[1] - 1, s[1], false)[1]
    -- Compute byte end of the inclusive `]` character
    local e_end = e[2] + 1
    while e_end < #line and bit.band(string.byte(line, e_end + 1), 0xC0) == 0x80 do
      e_end = e_end + 1
    end
    local new_line = line:sub(1, s[2]) .. "[" .. line:sub(s[2] + 1, e_end) .. "]" .. line:sub(e_end + 1)
    vim.api.nvim_buf_set_lines(0, s[1] - 1, s[1], false, { new_line })
  end
  vim.keymap.set("n", "gs", function()
    vim.o.operatorfunc = "v:lua._G._test_surround_op"
    return "g@"
  end, { expr = true, buffer = 0 })

  set_buf({ "你好世界编程" }, 1, byte_of("你好世界编程", "界"))
  feed("gsiw")
  eq(lines(), { "你好[世界]编程" })
end)

-- 5. Text objects: iw / aw
test("Text object iw: CJK word, punctuation, whitespace, count, dot-repeat", function()
  local line = "你好世界编程"
  set_buf({ line }, 1, byte_of(line, "界"))
  feed("diw")
  eq(lines(), { "你好编程" })

  -- ciw + dot repeat
  set_buf({ "你好 世界 编程" }, 1, byte_of("你好 世界 编程", "好"))
  feed("ciwX<Esc>")
  eq(lines(), { "X 世界 编程" })
  feed("w.")
  eq(lines(), { "X X 编程" })

  -- 2diw on CJK
  set_buf({ "你好世界编程" }, 1, 0)
  feed("2diw")
  eq(lines(), { "编程" })

  -- iw on whitespace selects whitespace
  set_buf({ "你好   世界" }, 1, byte_of("你好   世界", " "))
  feed("diw")
  eq(lines(), { "你好世界" })

  -- Visual viw
  set_buf({ "你好世界" }, 1, byte_of("你好世界", "好"))
  feed("viwy")
  eq(vim.fn.getreg('"'), "你好")
end)

test("Text object aw: CJK aw == iw without spaces, native Vim aw with spaces", function()
  -- Pure CJK without adjacent spaces -> aw == iw
  set_buf({ "你好世界编程" }, 1, byte_of("你好世界编程", "界"))
  feed("daw")
  eq(lines(), { "你好编程" })

  -- Trailing space present -> removes word + trailing space
  set_buf({ "你好 世界 编程" }, 1, byte_of("你好 世界 编程", "界"))
  feed("daw")
  eq(lines(), { "你好 编程" })

  -- Line-end word with leading space -> removes leading space + word
  set_buf({ "你好 世界" }, 1, byte_of("你好 世界", "界"))
  feed("daw")
  eq(lines(), { "你好" })

  -- Cursor on whitespace -> removes whitespace + following word
  set_buf({ "你好   世界 编程" }, 1, byte_of("你好   世界 编程", " "))
  feed("daw")
  eq(lines(), { "你好 编程" })

  -- 2daw with spaces
  set_buf({ "你好 世界 编程 测试" }, 1, 0)
  feed("2daw")
  eq(lines(), { "编程 测试" })

  -- daw + dot repeat
  set_buf({ "你好 世界 编程" }, 1, 0)
  feed("daw.")
  eq(lines(), { "编程" })
end)

-- 6. Smart fallback & plugin coexistence
test("Pure ASCII lines fall back to 100% native Vim", function()
  set_buf({ "hello world foo bar" }, 1, 0)
  feed("cwHI<Esc>")
  eq(lines(), { "HI world foo bar" })
  feed("w.")
  eq(lines(), { "HI HI foo bar" })

  set_buf({ "hello world foo bar" }, 1, 2)
  feed("diw")
  eq(lines(), { " world foo bar" })

  set_buf({ "hello world foo bar" }, 1, 2)
  feed("daw")
  eq(lines(), { "world foo bar" })
end)

test("Cross-line peek from ASCII line into Chinese line", function()
  -- EOL of ASCII line -> w enters Chinese line cleanly
  set_buf({ "hello", "你好世界" }, 1, 0)
  feed("w")
  eq(cursor(), { 2, 0 })
  feed("w")
  eq(cursor(), { 2, byte_of("你好世界", "世界") })

  -- BOL of ASCII line -> b enters last Chinese word of previous line!
  set_buf({ "你好世界", "hello" }, 2, 0)
  feed("b")
  eq(cursor(), { 1, byte_of("你好世界", "世界") })
end)

test("disabled_filetypes and dynamic enabled() predicate", function()
  chword.setup({ disabled_filetypes = { "markdown" } })
  vim.bo.filetype = "markdown"
  set_buf({ "你好世界编程" }, 1, 0)
  -- Native Vim `w` skips entire Chinese sentence to last char
  feed("w")
  eq(cursor()[2], byte_of("你好世界编程", "程"))

  chword.setup({
    enabled = function(bufnr, _winid)
      return vim.b[bufnr].allow_chword == true
    end,
  })
  vim.bo.filetype = ""
  vim.b.allow_chword = false
  set_buf({ "你好世界编程" }, 1, 0)
  feed("w")
  eq(cursor()[2], byte_of("你好世界编程", "程"))

  vim.b.allow_chword = true
  set_buf({ "你好世界编程" }, 1, 0)
  feed("w")
  eq(cursor()[2], byte_of("你好世界编程", "世界"))
end)

test("Custom fallback_handler receives pure ASCII fallback without affecting CJK", function()
  local fallback_calls = {}
  chword.setup({
    fallback_handler = function(ctx)
      table.insert(fallback_calls, ctx.action .. ":" .. ctx.mode)
      return ctx.action
    end,
  })

  -- Pure ASCII triggers custom fallback
  set_buf({ "hello world" }, 1, 0)
  feed("w")
  eq(fallback_calls, { "w:n" })

  -- Chinese line is handled by chword, not custom fallback
  set_buf({ "你好世界" }, 1, 0)
  feed("w")
  eq(fallback_calls, { "w:n" })
  eq(cursor()[2], byte_of("你好世界", "世界"))
end)

test("Global mappings do not clobber buffer-local mappings", function()
  local local_hit = false
  vim.keymap.set("n", "w", function()
    local_hit = true
  end, { buffer = 0 })

  set_buf({ "你好世界" }, 1, 0)
  feed("w")
  ok(local_hit, "buffer-local mapping should take precedence over chword global mapping")
end)

-- 7. Segmentation scope strategies (line / window / virtual_line / auto)
test("segment_scope modes produce consistent boundaries on 12KB long paragraph", function()
  local unit = "人工智能和自然语言处理让中文编辑体验更加流畅，"
  local long_line = string.rep(unit, 200) -- ~13.8 KB
  ok(#long_line > 10000, "long line should exceed 10KB")

  local start_col = byte_of(long_line, unit, 6000) -- middle of the 13KB line
  local results = {}

  for _, mode_scope in ipairs({ "line", "window", "virtual_line", "auto" }) do
    chword.setup({
      segment_scope = mode_scope,
      max_line_bytes = 4096,
      window_padding_bytes = 128,
    })
    set_buf({ long_line }, 1, start_col)
    local seq = {}
    for _ = 1, 8 do
      feed("w")
      table.insert(seq, cursor()[2])
    end
    for _ = 1, 4 do
      feed("b")
      table.insert(seq, cursor()[2])
    end
    results[mode_scope] = seq
  end

  eq(results.window, results.line, "window scope should match full-line segmentation")
  eq(results.virtual_line, results.line, "virtual_line scope should match full-line segmentation")
  eq(results.auto, results.line, "auto scope should match full-line segmentation")
end)

-- 8. Prebuilt binary installer helpers
test("Prebuilt target detection and GitHub Release URL generation", function()
  local triple, asset = vim_util.prebuilt_target()
  ok(triple ~= nil and asset ~= nil, "current host should map to a prebuilt target")

  local tag_url, tag_sums = build.release_urls("ZWindL/chword.nvim", asset, "v0.1.0")
  eq(tag_url, "https://github.com/ZWindL/chword.nvim/releases/download/v0.1.0/" .. asset)
  eq(tag_sums, "https://github.com/ZWindL/chword.nvim/releases/download/v0.1.0/SHA256SUMS.txt")

  local latest_url, latest_sums = build.release_urls("ZWindL/chword.nvim", asset, nil)
  eq(latest_url, "https://github.com/ZWindL/chword.nvim/releases/latest/download/" .. asset)
  eq(latest_sums, "https://github.com/ZWindL/chword.nvim/releases/latest/download/SHA256SUMS.txt")

  local joined = vim_util.join_path("/a/b/", "/c", "d.dll")
  ok(joined:find("a", 1, true) and joined:find("d.dll", 1, true), "join_path should combine segments cleanly")
end)

io.write(string.format("\n=== Summary: %d passed, %d failed ===\n\n", passed, failed))

if failed > 0 then
  vim.cmd("cq 1")
else
  vim.cmd("qa!")
end
