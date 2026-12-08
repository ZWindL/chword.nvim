-- Plugin manager build entrypoint (automatically recognized by lazy.nvim,
-- or invoke manually via `nvim -l build.lua`).
-- Strategy: download prebuilt binary from GitHub Releases first, then fall back
-- to `cargo build --release` when offline or on an unsupported platform.

local src = debug.getinfo(1, "S").source
if src:sub(1, 1) == "@" then
  src = src:sub(2)
end
local root = vim.fn.fnamemodify(src, ":p:h")
vim.opt.runtimepath:prepend(root)

require("chword.build").build()
