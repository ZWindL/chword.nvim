# chword.nvim

English | [简体中文](README.zh-CN.md)

A fast, multilingual (CJK-first) word-segmentation motion & text-object plugin for Neovim powered by **Rust ICU4X (`icu_segmenter`)**.

https://github.com/user-attachments/assets/3bd6460e-a239-4c58-a730-03c746122a52

In Vim/Neovim, native `w` / `b` / `e` / `ge` and `iw` / `aw` rely on whitespace and `'iskeyword'`, which causes the cursor to jump across entire sentences in Chinese, Japanese, Thai, and other scripts without spaces. `chword.nvim` brings Unicode UAX #29 / dictionary-based word segmentation (similar to Chromium's double-click word selection) directly into Neovim while preserving 100% native Vim behavior for pure ASCII / code lines.

## Features

- **Rust ICU4X (`icu_segmenter`) Engine**: Zero system ICU dependency, native UTF-8 byte offsets, compiled dictionary + LSTM models bundled into a single ~2.6 MB library.
- **Complete Motion & Text-Object Coverage**:
  - Motions (`n` / `x` / `o`): `w`, `b`, `e`, `ge` (uppercase `W`/`B`/`E`/`gE`/`iW`/`aW` remain native Vim).
  - Text Objects (`x` / `o`): `iw`, `aw` (automatically works with `dw`, `cw`, `yw`, `de`, `db`, `diw`, `ciw`, `daw`, `viw`, `.` dot-repeat, counts like `3w`/`2diw`, and plugins like `nvim-surround`).
- **Zero-Intrusion Code Experience**:
  - Pure ASCII lines automatically fall back to 100% native Vim (`cw` preserves trailing spaces, etc.) with cross-line peek at line boundaries.
  - Mixed lines (e.g. code with Chinese comments/strings) honor buffer `'iskeyword'` for ASCII runs while segmenting CJK text accurately.
- **Microsecond Latency**:
  - ~8 µs cold / < 1 µs cached on normal lines.
  - Configurable `segment_scope` (`"auto"` | `"line"` | `"virtual_line"` | `"window"`) with context padding so even 10KB+ soft-wrapped paragraphs stay fast without splitting words across wrap boundaries.
- **Plugin-Friendly Coexistence**: Global-by-default mappings (never clobbering buffer-local ftplugin maps), `<Plug>(chword-*)` exports, `enabled(bufnr, winid)` predicate, and pluggable `fallback_handler`.

## Encoding & UTF-8 Requirement

`chword.nvim` operates on **UTF-8** buffer text:
- Neovim's internal buffer `'encoding'` is always UTF-8, so files stored in other encodings (such as `GBK`, `GB18030`, `Big5`, or `Shift-JIS`) work seamlessly as long as Neovim decodes them via `'fileencoding'` / `'fileencodings'`.
- If a buffer contains invalid UTF-8 byte sequences (e.g., binary files), the Rust engine safely returns an error code without panicking and `chword.nvim` automatically falls back to native Vim.

## Requirements

- Neovim >= 0.9 (with built-in LuaJIT FFI)
- `curl` (or PowerShell on Windows) for downloading prebuilt binaries from GitHub Releases — preinstalled on macOS, Linux, and Windows 10/11
- **Optional**: Rust toolchain (`cargo`) — only needed if building from source or on platforms without a prebuilt release binary

## Installation

`chword.nvim` publishes prebuilt binaries for **macOS (arm64 / x86_64)**, **Linux (x86_64 / arm64)**, and **Windows (x86_64, statically linked CRT — no VC++ Redistributable required)** on GitHub Releases, complete with `SHA256SUMS.txt` verification.
The root `build.lua` script automatically downloads the matching binary for your platform (with `--ssl-no-revoke` / PowerShell fallback on Windows) and falls back to `cargo build --release` if needed.

### [lazy.nvim](https://github.com/folke/lazy.nvim) (recommended, no Rust required)

```lua
{
  "ZWindL/chword.nvim",
  version = "*", -- pin to latest release tag to match prebuilt binaries
  -- lazy.nvim automatically runs root `build.lua` (download prebuilt -> cargo fallback)
  opts = {},
}
```

If you prefer building from source (e.g. tracking `main` without prebuilt binaries):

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

Then in your Lua config:

```lua
require("chword").setup()
```

You can also re-download or rebuild the native library manually at any time:

```vim
:lua require("chword.build").build()
```

## Configuration & Vim Default Parity

All default values below are chosen to stay as close to native Vim behavior as possible while delivering ergonomic CJK editing:

```lua
require("chword").setup({
  -- Keymap configuration (set `enabled = false` to bind `<Plug>(chword-*)` manually)
  keymaps = {
    enabled = true,
    motions = { "w", "b", "e", "ge" },
    textobjects = { "iw", "aw" },
  },

  -- Segmentation behavior
  merge_punctuation = true,   -- true: merge consecutive punctuation (Vim default parity); false: stop on each mark
  cjk_aw_fallback_iw = true,  -- true: CJK `aw` == `iw` when no adjacent whitespace; native `aw` when spaces exist
  respect_iskeyword = true,   -- true: ASCII runs on mixed lines honor `'iskeyword'` (Vim default parity)

  -- Smart fallback & coexistence
  fallback_pure_ascii = true, -- true: pure ASCII lines use fallback (100% native Vim parity)
  fallback_handler = "native",-- "native" | function(ctx) custom fallback chain
  enabled = nil,              -- optional dynamic predicate: function(bufnr, winid) -> boolean
  disabled_filetypes = {},
  disabled_buftypes = { "prompt", "nofile" },

  -- Performance & segmentation windowing
  segment_scope = "auto",     -- "auto" | "line" | "virtual_line" | "window"
  max_line_bytes = 4096,      -- byte threshold in "auto" mode to switch from "line" to "window"
  window_padding_bytes = 128, -- context padding bytes for "virtual_line" / "window"
  cache_size = 64,            -- LRU cache entries for full-line segmentation

  -- Optional explicit path to libchword.{dylib,so,dll}
  lib_path = nil,
})
```

### Vim Default Parity Reference

| Option | Vim-Parity Value | Default | Effect of Alternative Value |
| :--- | :--- | :--- | :--- |
| `merge_punctuation` | `true` | `true` | `false` stops on every individual punctuation character (useful for editing paired quotes/brackets like `“”`, `（）`). |
| `respect_iskeyword` | `true` | `true` | `false` hands ASCII text on mixed lines to ICU UAX #29 (e.g., `don't` and `3.14` become single words instead of splitting at `'` and `.`). |
| `fallback_pure_ascii` | `true` | `true` | `false` runs `chword.nvim` even on pure ASCII lines. |
| `cjk_aw_fallback_iw` | `true` | `true` | Keeps `aw` equal to `iw` when no adjacent spaces exist; when spaces exist (e.g. mixed CJK/English), follows native Vim `aw`. |
| `fallback_handler` | `"native"` | `"native"` | Custom function allows chaining with another motion plugin (such as `nvim-spider`) on pure ASCII / disabled buffers. |

## Plugin Coexistence Recipes

### With `nvim-treesitter-textobjects` / `mini.ai`

`nvim-treesitter-textobjects` typically binds `af`/`if`/`ac`/`ic`, so it does not conflict with `iw`/`aw`. If you use `mini.ai` and want `mini.ai` to own text objects while `chword.nvim` handles motions:

```lua
require("chword").setup({
  keymaps = {
    enabled = true,
    motions = { "w", "b", "e", "ge" },
    textobjects = {}, -- let mini.ai handle iw/aw
  },
})
```

### Chaining with `nvim-spider` (Subword for English + ICU for CJK)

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

### Enabling Only Inside Treesitter Comments / Strings in Code Buffers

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

### Manual `<Plug>` Mappings

```lua
require("chword").setup({ keymaps = { enabled = false } })

vim.keymap.set({ "n", "x", "o" }, "w", "<Plug>(chword-w)")
vim.keymap.set({ "n", "x", "o" }, "b", "<Plug>(chword-b)")
vim.keymap.set({ "n", "x", "o" }, "e", "<Plug>(chword-e)")
vim.keymap.set({ "n", "x", "o" }, "ge", "<Plug>(chword-ge)")
vim.keymap.set({ "x", "o" }, "iw", "<Plug>(chword-iw)")
vim.keymap.set({ "x", "o" }, "aw", "<Plug>(chword-aw)")
```

## Public Lua API

- `require("chword").is_available()` → `boolean`: whether the native Rust library is loaded.
- `require("chword").segment_line(text, opts?)` → `ChwordLuaToken[]?`: segment a UTF-8 string into tokens (`{ start, end_pos, last_char_start, kind, flags }`).
- `require("chword").clear_cache()`: clear internal segmentation LRU cache.

## Development & Testing

```sh
# Build native Rust cdylib
make build

# Run Rust unit tests + Neovim headless integration tests
make test

# Run performance benchmarks
make bench
```

See `:help chword` (`doc/chword.txt`) for full reference documentation.

## License

MIT
