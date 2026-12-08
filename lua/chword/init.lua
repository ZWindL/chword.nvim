local config = require("chword.config")
local chword_ffi = require("chword.ffi")
local fallback = require("chword.fallback")
local motion = require("chword.motion")
local textobject = require("chword.textobject")
local scope = require("chword.scope")

local M = {}

local ALL_MOTIONS = { "w", "b", "e", "ge" }
local ALL_TEXTOBJECTS = { "iw", "aw" }

---Internal: expr-mapping dispatcher for motions (`n`, `x`, `o`).
---@param action "w"|"b"|"e"|"ge"
---@param mode "n"|"x"|"o"
---@return string
function M._motion_expr(action, mode)
  if fallback.should_fallback(action, mode) then
    return fallback.expr_for_fallback(action, mode)
  end
  if mode == "o" then
    return string.format("<Cmd>lua require('chword')._run_op_motion(%q)<CR>", action)
  end
  return string.format("<Cmd>lua require('chword')._run_motion(%q)<CR>", action)
end

---Internal: expr-mapping dispatcher for text objects (`x`, `o`).
---@param action "iw"|"aw"
---@param mode "x"|"o"
---@return string
function M._textobject_expr(action, mode)
  if fallback.should_fallback(action, mode) then
    return fallback.expr_for_fallback(action, mode)
  end
  return string.format("<Cmd>lua require('chword')._run_textobject(%q, %q)<CR>", action, mode)
end

function M._run_motion(action)
  motion.move(action)
end

function M._run_op_motion(action)
  motion.operator(action)
end

function M._run_textobject(action, mode)
  textobject.select(action, mode)
end

function M._dispatch_fallback(action, mode)
  fallback.dispatch_custom(action, mode)
end

local plug_registered = false

---Register `<Plug>(chword-*)` mappings. Idempotent.
function M.register_plug_mappings()
  if plug_registered then
    return
  end
  plug_registered = true

  for _, m in ipairs(ALL_MOTIONS) do
    local plug = "<Plug>(chword-" .. m .. ")"
    vim.keymap.set("n", plug, function()
      return M._motion_expr(m, "n")
    end, { expr = true, silent = true, desc = "chword: motion " .. m })

    vim.keymap.set("x", plug, function()
      return M._motion_expr(m, "x")
    end, { expr = true, silent = true, desc = "chword: visual motion " .. m })

    vim.keymap.set("o", plug, function()
      return M._motion_expr(m, "o")
    end, { expr = true, silent = true, desc = "chword: operator motion " .. m })
  end

  for _, to in ipairs(ALL_TEXTOBJECTS) do
    local plug = "<Plug>(chword-" .. to .. ")"
    vim.keymap.set("x", plug, function()
      return M._textobject_expr(to, "x")
    end, { expr = true, silent = true, desc = "chword: visual textobject " .. to })

    vim.keymap.set("o", plug, function()
      return M._textobject_expr(to, "o")
    end, { expr = true, silent = true, desc = "chword: operator textobject " .. to })
  end
end

local function apply_keymaps()
  local km = config.options.keymaps
  if not km or not km.enabled then
    return
  end

  M.register_plug_mappings()

  -- Global mappings only (never clobber buffer-local ftplugin keymaps).
  for _, m in ipairs(km.motions or {}) do
    local plug = "<Plug>(chword-" .. m .. ")"
    vim.keymap.set({ "n", "x", "o" }, m, plug, {
      remap = true,
      silent = true,
      desc = "chword: " .. m,
    })
  end

  for _, to in ipairs(km.textobjects or {}) do
    local plug = "<Plug>(chword-" .. to .. ")"
    vim.keymap.set({ "x", "o" }, to, plug, {
      remap = true,
      silent = true,
      desc = "chword: " .. to,
    })
  end
end

---Configure and enable chword.nvim.
---@param opts? table
function M.setup(opts)
  config.setup(opts)
  scope.clear_cache()
  M.register_plug_mappings()
  apply_keymaps()
end

---Public API: check if the native Rust ICU4X library is loaded and ready.
---@return boolean
function M.is_available()
  return chword_ffi.is_available()
end

---Public API: segment a UTF-8 string into tokens.
---@param text string
---@param opts? { merge_punctuation?: boolean, respect_iskeyword?: boolean, iskeyword?: string }
---@return ChwordLuaToken[]?
function M.segment_line(text, opts)
  return chword_ffi.segment(text, opts)
end

---Public API: clear internal segmentation cache.
function M.clear_cache()
  scope.clear_cache()
end

return M
