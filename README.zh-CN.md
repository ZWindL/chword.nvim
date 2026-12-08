# chword.nvim

[English](README.md) | 简体中文

一款基于 **Rust ICU4X (`icu_segmenter`)** 的 Neovim 多语言（CJK 优先）分词移动与文本对象插件。

https://github.com/user-attachments/assets/3bd6460e-a239-4c58-a730-03c746122a52

在 Vim / Neovim 中，原生词级移动（`w` / `b` / `e` / `ge`）和文本对象（`iw` / `aw`）依赖空格与 `'iskeyword'`。由于中文、日文、泰文等语言词与词之间没有空格，原生 `w`/`b` 会直接跳过整句甚至整段。`chword.nvim` 将符合 Unicode UAX #29 与词典分词的工业级分词能力（与 Chromium 双击选词手感一致）引入 Neovim，同时对纯英文 / 代码行保持 100% Vim 原生行为。

## 特性

- **Rust ICU4X (`icu_segmenter`) 引擎**：零系统 ICU 依赖、原生 UTF-8 字节偏移，内置编译期词典与 LSTM 模型，打包为单一 ~2.6 MB 动态库。
- **完整覆盖 Motion 与 Text Objects**：
  - Motions（`n` / `x` / `o`）：`w`、`b`、`e`、`ge`（大写 `W`/`B`/`E`/`gE`/`iW`/`aW` 保持 Vim 原生）。
  - Text Objects（`x` / `o`）：`iw`、`aw`（自动兼容 `dw`、`cw`、`yw`、`de`、`db`、`diw`、`ciw`、`daw`、`viw`、`.` 重复、数字前缀如 `3w`/`2diw`，以及 `nvim-surround` 等第三方插件）。
- **零侵入代码编辑体验**：
  - 纯 ASCII 行自动回退到 100% Vim 原生逻辑（如 `cw` 保留词后空格），并支持行首/行尾跨行窥探。
  - 代码含中文注释/字符串的混排行中，ASCII 片段遵循 buffer 的 `'iskeyword'`，中文部分精准分词。
- **微秒级延迟**：
  - 普通行冷启动约 8 µs，缓存命中 < 1 µs。
  - 可配置 `segment_scope`（`"auto"` | `"line"` | `"virtual_line"` | `"window"`）配合上下文 padding，即使 10KB+ 超长软换行段落也能流畅移动且不会在折行处劈开中文词。
- **友好的插件生态共存**：默认仅注册全局映射（绝不覆盖 ftplugin 的 buffer-local 映射），提供 `<Plug>(chword-*)`、动态谓词 `enabled(bufnr, winid)` 以及可插拔 `fallback_handler`。

## 编码与 UTF-8 说明

`chword.nvim` 基于 **UTF-8** 处理 buffer 文本：
- Neovim 内部 buffer 的 `'encoding'` 固定为 UTF-8，因此磁盘上以 `GBK`、`GB18030`、`Big5`、`Shift-JIS` 等编码保存的文件，只要 Neovim 能通过 `'fileencoding'` / `'fileencodings'` 正常解码，均可无缝使用。
- 若遇到包含非法 UTF-8 字节序列的 buffer（如二进制文件），Rust 引擎会安全返回错误码而绝不 panic，插件自动回退到 Vim 原生行为。

## 环境要求

- Neovim >= 0.9（内置 LuaJIT FFI）
- `curl`（Windows 下支持自动降级为系统内置 PowerShell）用于从 GitHub Releases 下载预编译二进制 —— macOS、Linux、Windows 10/11 均已自带
- **可选**：Rust 工具链（`cargo`）—— 仅在从源码编译或目标平台无预编译产物时需要

## 安装

`chword.nvim` 在 GitHub Releases 中提供 **macOS (arm64 / x86_64)**、**Linux (x86_64 / arm64)** 与 **Windows (x86_64，静态链接 CRT，无需额外安装 VC++ 运行库)** 的预编译动态库，并附带 `SHA256SUMS.txt` 校验。
根目录的 `build.lua` 会自动下载匹配当前平台的预编译二进制（Windows 下自动兼容 Schannel 代理证书检查及 PowerShell 兜底），若离线或不支持当前架构则自动降级为 `cargo build --release`。

### [lazy.nvim](https://github.com/folke/lazy.nvim)（推荐，无需安装 Rust）

```lua
{
  "ZWindL/chword.nvim",
  version = "*", -- 锁定最新 Release tag 以匹配预编译二进制
  -- lazy.nvim 会自动执行根目录的 build.lua（优先下载预编译 -> 失败时回退 cargo 编译）
  opts = {},
}
```

如果你希望始终从源码编译（例如追踪 `main` 分支）：

```lua
{
  "ZWindL/chword.nvim",
  build = "cargo build --release",
  opts = {},
}
```

### [vim-plug](https://github.com/junegunn/vim-plug)

```vim
Plug 'ZWindL/chword.nvim', { 'tag': '*', 'do': 'nvim -l build.lua' }
```

然后在 Lua 配置中启用：

```lua
require("chword").setup()
```

随时可以手动重新下载或编译动态库：

```vim
:lua require("chword.build").build()
```

## 配置与 Vim 原生行为对照

以下默认配置在提供顺滑中文编辑体验的同时，尽可能保持与 Vim 原生习惯一致：

```lua
require("chword").setup({
  -- 键位映射开关（设为 false 时可自行绑定 <Plug>(chword-*)）
  keymaps = {
    enabled = true,
    motions = { "w", "b", "e", "ge" },
    textobjects = { "iw", "aw" },
  },

  -- 分词行为
  merge_punctuation = true,   -- true: 合并连续标点（贴近 Vim 默认）；false: 逐个标点停靠
  cjk_aw_fallback_iw = true,  -- true: 纯 CJK 无相邻空白时 aw == iw；存在空格时遵循原生 aw
  respect_iskeyword = true,   -- true: 混排行中的 ASCII 段遵循 'iskeyword'（贴近 Vim 默认）

  -- 智能回退与插件共存
  fallback_pure_ascii = true, -- true: 纯 ASCII 行自动回退（100% Vim 原生体验）
  fallback_handler = "native",-- "native" | function(ctx) 自定义回退链
  enabled = nil,              -- 可选动态谓词：function(bufnr, winid) -> boolean
  disabled_filetypes = {},
  disabled_buftypes = { "prompt", "nofile" },

  -- 性能与分词窗口
  segment_scope = "auto",     -- "auto" | "line" | "virtual_line" | "window"
  max_line_bytes = 4096,      -- auto 模式下超过此字节数自动切换为 window 模式
  window_padding_bytes = 128, -- virtual_line / window 模式的上下文扩展字节数
  cache_size = 64,            -- 整行分词 LRU 缓存条目数

  -- 可选：手动指定 libchword.{dylib,so,dll} 路径
  lib_path = nil,
})
```

### Vim 原生行为对照表（Vim Default Parity）

| 配置项 | 与 Vim 原生一致的取值 | 默认值 | 另一取值的效果 |
| :--- | :--- | :--- | :--- |
| `merge_punctuation` | `true` | `true` | 设为 `false` 时每个标点独立停靠（适合精细编辑成对中文引号、括号 `“”`、`（）`）。 |
| `respect_iskeyword` | `true` | `true` | 设为 `false` 时混排行中的英文也交给 ICU UAX #29 切分（例如 `don't`、`3.14` 视为单个词，而不在 `'` 和 `.` 处切分）。 |
| `fallback_pure_ascii` | `true` | `true` | 设为 `false` 时纯 ASCII 行也走 `chword.nvim` 引擎。 |
| `cjk_aw_fallback_iw` | `true` | `true` | 纯中文无相邻空白时 `aw` 退化为 `iw`；有相邻空白（如中英混排空格）时遵循原生 Vim `aw`。 |
| `fallback_handler` | `"native"` | `"native"` | 传入自定义函数可在纯 ASCII 行或禁用 buffer 中衔接到其他插件（如 `nvim-spider`）。 |

## 插件共存配置示例

### 搭配 `nvim-treesitter-textobjects` / `mini.ai`

`nvim-treesitter-textobjects` 通常使用 `af`/`if`/`ac`/`ic`，与 `iw`/`aw` 无冲突。如果你同时使用 `mini.ai` 并希望文本对象交给 `mini.ai` 处理，只用 `chword.nvim` 的移动：

```lua
require("chword").setup({
  keymaps = {
    enabled = true,
    motions = { "w", "b", "e", "ge" },
    textobjects = {}, -- 将 iw/aw 留给 mini.ai
  },
})
```

### 搭配 `nvim-spider`（英文 Subword + 中文 ICU 分词）

```lua
require("chword").setup({
  fallback_pure_ascii = true,
  fallback_handler = function(ctx)
    if ctx.action == "w" or ctx.action == "b" or ctx.action == "e" or ctx.action == "ge" then
      require("spider").motion(ctx.action)
      return
    end
    return ctx.action
  end,
})
```

### 代码文件中仅在 Treesitter 注释 / 字符串内启用

```lua
require("chword").setup({
  enabled = function(bufnr, _winid)
    local ft = vim.bo[bufnr].filetype
    if ft == "markdown" or ft == "text" or ft == "" then
      return true
    end
    local ok, node = pcall(vim.treesitter.get_node)
    if not ok or not node then
      return true
    end
    local t = node:type()
    return t:find("comment") ~= nil or t:find("string") ~= nil
  end,
})
```

### 手动绑定 `<Plug>` 映射

```lua
require("chword").setup({ keymaps = { enabled = false } })

vim.keymap.set({ "n", "x", "o" }, "w", "<Plug>(chword-w)")
vim.keymap.set({ "n", "x", "o" }, "b", "<Plug>(chword-b)")
vim.keymap.set({ "n", "x", "o" }, "e", "<Plug>(chword-e)")
vim.keymap.set({ "n", "x", "o" }, "ge", "<Plug>(chword-ge)")
vim.keymap.set({ "x", "o" }, "iw", "<Plug>(chword-iw)")
vim.keymap.set({ "x", "o" }, "aw", "<Plug>(chword-aw)")
```

## 公开 Lua API

- `require("chword").is_available()` → `boolean`：检查 Rust 动态库是否成功加载。
- `require("chword").segment_line(text, opts?)` → `ChwordLuaToken[]?`：对 UTF-8 字符串分词，返回 `{ start, end_pos, last_char_start, kind, flags }` 列表。
- `require("chword").clear_cache()`：清空内部分词缓存。

## 开发与测试

```sh
# 编译 Rust 原生动态库
make build

# 运行 Rust 单元测试 + Neovim headless 集成测试
make test

# 运行性能基准测试
make bench
```

完整帮助文档请在 Neovim 中运行 `:help chword`（位于 `doc/chword.txt`）。

## License

MIT
