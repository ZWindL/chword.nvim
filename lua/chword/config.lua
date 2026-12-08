local M = {}

---@class ChwordKeymapsConfig
---@field enabled boolean
---@field motions string[]
---@field textobjects string[]

---@class ChwordConfig
---@field keymaps ChwordKeymapsConfig
---@field merge_punctuation boolean
---@field cjk_aw_fallback_iw boolean
---@field respect_iskeyword boolean
---@field fallback_pure_ascii boolean
---@field fallback_handler "native"|fun(ctx: table): string?
---@field enabled? fun(bufnr: integer, winid: integer): boolean
---@field disabled_filetypes string[]
---@field disabled_buftypes string[]
---@field segment_scope "auto"|"line"|"virtual_line"|"window"
---@field max_line_bytes integer
---@field window_padding_bytes integer
---@field cache_size integer
---@field lib_path? string

---@type ChwordConfig
M.defaults = {
  keymaps = {
    enabled = true,
    motions = { "w", "b", "e", "ge" },
    textobjects = { "iw", "aw" },
  },

  -- Segmentation behavior (defaults favor Vim Default Parity)
  merge_punctuation = true,
  cjk_aw_fallback_iw = true,
  respect_iskeyword = true,

  -- Smart fallback & plugin coexistence
  fallback_pure_ascii = true,
  fallback_handler = "native",
  enabled = nil,
  disabled_filetypes = {},
  disabled_buftypes = { "prompt", "nofile" },

  -- Performance & segmentation windowing
  segment_scope = "auto",
  max_line_bytes = 4096,
  window_padding_bytes = 128,
  cache_size = 64,

  -- Optional explicit shared library path override
  lib_path = nil,
}

---@type ChwordConfig
M.options = vim.deepcopy(M.defaults)

local disabled_ft_set = {}
local disabled_bt_set = {}

local function list_to_set(list)
  local set = {}
  for _, v in ipairs(list or {}) do
    set[v] = true
  end
  return set
end

local function rebuild_sets()
  disabled_ft_set = list_to_set(M.options.disabled_filetypes)
  disabled_bt_set = list_to_set(M.options.disabled_buftypes)
end

rebuild_sets()

local VALID_SCOPES = {
  auto = true,
  line = true,
  virtual_line = true,
  window = true,
}

---@param buftype string
---@return boolean
function M.is_buftype_disabled(buftype)
  return disabled_bt_set[buftype] == true
end

---@param filetype string
---@return boolean
function M.is_filetype_disabled(filetype)
  return disabled_ft_set[filetype] == true
end

---@param user_opts? table
---@return ChwordConfig
function M.setup(user_opts)
  local merged = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), user_opts or {})

  if not VALID_SCOPES[merged.segment_scope] then
    vim.notify(
      string.format("[chword.nvim] Invalid segment_scope %q, falling back to 'auto'", tostring(merged.segment_scope)),
      vim.log.levels.WARN
    )
    merged.segment_scope = "auto"
  end

  if type(merged.max_line_bytes) ~= "number" or merged.max_line_bytes < 128 then
    merged.max_line_bytes = M.defaults.max_line_bytes
  end

  if type(merged.window_padding_bytes) ~= "number" or merged.window_padding_bytes < 16 then
    merged.window_padding_bytes = M.defaults.window_padding_bytes
  end

  if type(merged.cache_size) ~= "number" or merged.cache_size < 0 then
    merged.cache_size = M.defaults.cache_size
  end

  if merged.fallback_handler ~= "native" and type(merged.fallback_handler) ~= "function" then
    vim.notify(
      "[chword.nvim] fallback_handler must be 'native' or a function; falling back to 'native'",
      vim.log.levels.WARN
    )
    merged.fallback_handler = "native"
  end

  if merged.enabled ~= nil and type(merged.enabled) ~= "function" then
    vim.notify("[chword.nvim] enabled must be a function or nil; ignoring", vim.log.levels.WARN)
    merged.enabled = nil
  end

  M.options = merged
  rebuild_sets()
  return M.options
end

return M
