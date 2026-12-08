local ffi = require("ffi")
local bit = require("bit")
local config = require("chword.config")
local iskeyword = require("chword.iskeyword")
local vim_util = require("chword.vim_util")

local M = {}

M.KIND_WHITESPACE = 0
M.KIND_WORD = 1
M.KIND_ASCII_WORD = 2
M.KIND_PUNCTUATION = 3

M.FLAG_HAS_NON_ASCII = 0x01

local OPT_MERGE_PUNCTUATION = 0x01
local OPT_RESPECT_ISKEYWORD = 0x02

local EXPECTED_ABI_VERSION = 1
local ZERO_U64 = ffi.cast("uint64_t", 0)

local cdef_done = false
local function ensure_cdef()
  if cdef_done then
    return
  end
  ffi.cdef([[
    typedef struct {
      uint32_t start;
      uint32_t end_pos;
      uint32_t last_char_start;
      uint8_t  kind;
      uint8_t  flags;
      uint16_t _pad;
    } ChwordToken;

    uint32_t chword_abi_version(void);

    int32_t chword_segment_utf8(
      const uint8_t* ptr,
      size_t len,
      uint32_t options_flags,
      uint64_t iskeyword_lo,
      uint64_t iskeyword_hi,
      ChwordToken* out_buf,
      size_t out_cap
    );
  ]])
  cdef_done = true
end

---@return string[]
function M.candidate_paths()
  local fname = vim_util.lib_filename()
  local root = vim_util.plugin_root()
  local paths = {}

  if config.options.lib_path and config.options.lib_path ~= "" then
    paths[#paths + 1] = config.options.lib_path
  end

  -- Prebuilt / installed library locations first, then local Cargo artifacts.
  paths[#paths + 1] = vim_util.join_path(root, "lua", "chword", fname)
  paths[#paths + 1] = vim_util.join_path(root, "build", fname)
  paths[#paths + 1] = vim_util.join_path(root, "target", "release", fname)
  paths[#paths + 1] = vim_util.join_path(root, "target", "debug", fname)

  return paths
end

local cached_lib = nil
local load_attempted = false
local load_error = nil

local function try_load_path(path)
  local ok, lib_or_err = pcall(ffi.load, path)
  if not ok then
    return nil, string.format("%s (%s)", path, tostring(lib_or_err))
  end

  local abi_ok, ver = pcall(function()
    return tonumber(lib_or_err.chword_abi_version())
  end)
  if not abi_ok or ver ~= EXPECTED_ABI_VERSION then
    return nil, string.format("%s (ABI mismatch: got %s, expected %d)", path, tostring(ver), EXPECTED_ABI_VERSION)
  end

  return lib_or_err, nil
end

---@return userdata? lib
---@return string? err
function M.load()
  if cached_lib then
    return cached_lib, nil
  end
  if load_attempted then
    return nil, load_error
  end

  load_attempted = true
  ensure_cdef()

  local tried = {}
  for _, path in ipairs(M.candidate_paths()) do
    if vim.uv.fs_stat(path) then
      local lib, err = try_load_path(path)
      if lib then
        cached_lib = lib
        return cached_lib, nil
      end
      tried[#tried + 1] = err
    end
  end

  local fname = vim_util.lib_filename()
  if #tried > 0 then
    load_error = string.format("Unable to load %s: %s", fname, table.concat(tried, "; "))
  else
    load_error = string.format(
      "Unable to find %s (run `:lua require('chword.build').build()` or `cargo build --release`)",
      fname
    )
  end
  return nil, load_error
end

---Reset cached library handle (useful after building or in tests).
function M.reset()
  cached_lib = nil
  load_attempted = false
  load_error = nil
end

---@return boolean
function M.is_available()
  return M.load() ~= nil
end

-- Reusable FFI scratch buffer to avoid per-call allocations.
local out_cap = 256
local out_buf = nil

local function ensure_buf(needed)
  if out_buf ~= nil and out_cap >= needed then
    return
  end
  local new_cap = math.max(out_cap, 256)
  while new_cap < needed do
    new_cap = new_cap * 2
  end
  out_buf = ffi.new("ChwordToken[?]", new_cap)
  out_cap = new_cap
end

---@class ChwordLuaToken
---@field start integer 0-based UTF-8 byte offset (inclusive)
---@field end_pos integer 0-based UTF-8 byte offset (exclusive)
---@field last_char_start integer 0-based UTF-8 byte offset of last base char
---@field kind integer 0=WS, 1=Word, 2=AsciiWord, 3=Punct
---@field flags integer

local function resolve_flags_and_bitmap(opts)
  local merge_punct = opts.merge_punctuation
  if merge_punct == nil then
    merge_punct = config.options.merge_punctuation
  end
  local respect_isk = opts.respect_iskeyword
  if respect_isk == nil then
    respect_isk = config.options.respect_iskeyword
  end

  local flags = merge_punct and OPT_MERGE_PUNCTUATION or 0
  if not respect_isk then
    return flags, ZERO_U64, ZERO_U64
  end

  flags = bit.bor(flags, OPT_RESPECT_ISKEYWORD)
  local isk_lo, isk_hi = iskeyword.to_bitmap(opts.iskeyword or vim.bo.iskeyword)
  return flags, isk_lo, isk_hi
end

---Segment a UTF-8 string using the Rust ICU4X engine.
---Returns `nil` if the native library is unavailable or input is invalid UTF-8.
---@param text string
---@param opts? { merge_punctuation?: boolean, respect_iskeyword?: boolean, iskeyword?: string }
---@return ChwordLuaToken[]?
function M.segment(text, opts)
  if text == "" then
    return {}
  end

  local lib = M.load()
  if not lib then
    return nil
  end

  local flags, isk_lo, isk_hi = resolve_flags_and_bitmap(opts or {})
  local len = #text
  ensure_buf(math.max(64, math.floor(len / 2)))

  local count = tonumber(lib.chword_segment_utf8(text, len, flags, isk_lo, isk_hi, out_buf, out_cap))
  if count < 0 then
    return nil
  end

  if count > out_cap then
    ensure_buf(count)
    count = tonumber(lib.chword_segment_utf8(text, len, flags, isk_lo, isk_hi, out_buf, out_cap))
    if count < 0 or count > out_cap then
      return nil
    end
  end

  local tokens = {}
  for i = 0, count - 1 do
    local t = out_buf[i]
    tokens[i + 1] = {
      start = tonumber(t.start),
      end_pos = tonumber(t.end_pos),
      last_char_start = tonumber(t.last_char_start),
      kind = tonumber(t.kind),
      flags = tonumber(t.flags),
    }
  end
  return tokens
end

return M
