local utf8 = require("chword.utf8")

local M = {}

---Read a single 1-based line from `bufnr`.
---@param bufnr integer
---@param lnum integer
---@return string
function M.get_line(bufnr, lnum)
  local lines = vim.api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, false)
  return lines[1] or ""
end

---Select `[start_lnum, start_col] .. [end_lnum, end_col]` inclusively in charwise Visual mode.
---Handles both `selection=inclusive` and `selection=exclusive` transparently.
---@param winid integer
---@param bufnr integer
---@param start_lnum integer
---@param start_col integer
---@param end_lnum integer
---@param end_col integer
function M.select_inclusive_charwise(winid, bufnr, start_lnum, start_col, end_lnum, end_col)
  vim.api.nvim_win_set_cursor(winid, { start_lnum, start_col })
  vim.cmd("normal! v")

  if vim.o.selection ~= "exclusive" then
    vim.api.nvim_win_set_cursor(winid, { end_lnum, end_col })
    return
  end

  local end_line = M.get_line(bufnr, end_lnum)
  local next_c = utf8.next_char_start(end_line, end_col)
  if next_c < #end_line then
    vim.api.nvim_win_set_cursor(winid, { end_lnum, next_c })
  else
    vim.api.nvim_win_set_cursor(winid, { end_lnum, end_col })
    vim.cmd("normal! $")
  end
end

---Resolve the root directory of the `chword.nvim` plugin.
---@return string
function M.plugin_root()
  local src = debug.getinfo(1, "S").source
  if src:sub(1, 1) == "@" then
    src = src:sub(2)
  end
  -- .../lua/chword/vim_util.lua -> plugin root
  return vim.fn.fnamemodify(src, ":p:h:h:h")
end

---Return the platform-specific native shared library filename.
---@return string
function M.lib_filename()
  if vim.fn.has("mac") == 1 or vim.fn.has("macunix") == 1 then
    return "libchword.dylib"
  elseif vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1 then
    return "chword.dll"
  end
  return "libchword.so"
end

---Return the Rust target triple and corresponding GitHub Release asset name for the current host,
---or `nil` if the host OS/architecture does not have a prebuilt binary.
---@return string? triple
---@return string? asset_name
function M.prebuilt_target()
  local uname = vim.uv.os_uname()
  local sys = (uname.sysname or ""):lower()
  local arch = (uname.machine or ""):lower()

  local norm_arch
  if arch == "arm64" or arch == "aarch64" then
    norm_arch = "aarch64"
  elseif arch == "x86_64" or arch == "amd64" then
    norm_arch = "x86_64"
  else
    return nil, nil
  end

  if sys == "darwin" then
    local triple = norm_arch .. "-apple-darwin"
    return triple, "libchword-" .. triple .. ".dylib"
  elseif sys == "linux" then
    local triple = norm_arch .. "-unknown-linux-gnu"
    return triple, "libchword-" .. triple .. ".so"
  elseif sys:find("windows", 1, true) or sys:find("mingw", 1, true) or sys:find("msys", 1, true) then
    if norm_arch ~= "x86_64" then
      return nil, nil
    end
    local triple = "x86_64-pc-windows-msvc"
    return triple, "chword-" .. triple .. ".dll"
  end

  return nil, nil
end

return M
