local ffi = require("ffi")
local bit = require("bit")

local M = {}

local u32 = ffi.typeof("uint32_t")
local u64 = ffi.typeof("uint64_t")

-- Memoized `'iskeyword'` strings -> { lo = uint64_t, hi = uint64_t }
local bitmap_cache = {}

local function set_bit(words, code, enable)
  if code < 0 or code > 127 then
    return
  end
  local idx = math.floor(code / 32) + 1
  local mask = bit.lshift(1, code % 32)
  if enable then
    words[idx] = bit.bor(words[idx], mask)
  else
    words[idx] = bit.band(words[idx], bit.bnot(mask))
  end
end

local function set_range(words, from_code, to_code, enable)
  local lo = math.max(0, math.min(from_code, to_code))
  local hi = math.min(127, math.max(from_code, to_code))
  for code = lo, hi do
    set_bit(words, code, enable)
  end
end

local function parse_atom(s)
  if s == "" then
    return nil
  end
  if s:match("^%d+$") then
    return tonumber(s)
  end
  if #s == 1 then
    return string.byte(s, 1)
  end
  return nil
end

---Split Vim's `'iskeyword'` string into `{ item, enable }` entries,
---handling negated entries (`^...`) and literal commas (e.g. `,,`, `+-,'`).
---@param isk string
---@return { item: string, enable: boolean }[]
local function split_items(isk)
  local items = {}
  local i = 1
  local len = #isk

  while i <= len do
    local neg = false
    if isk:sub(i, i) == "^" and i < len then
      neg = true
      i = i + 1
    end

    local start_i = i
    if isk:sub(i, i) == "," then
      i = i + 1
      if isk:sub(i, i) == "-" and i < len then
        i = i + 2
      end
    else
      while i <= len do
        local ch = isk:sub(i, i)
        if ch == "," then
          if i >= start_i + 2 and isk:sub(i - 1, i - 1) == "-" then
            i = i + 1
          else
            break
          end
        else
          i = i + 1
        end
      end
    end

    local item = isk:sub(start_i, i - 1)
    if item ~= "" then
      items[#items + 1] = { item = item, enable = not neg }
    end
    if i <= len and isk:sub(i, i) == "," then
      i = i + 1
    end
  end

  return items
end

local function apply_item(words, item, enable)
  if item == "@" then
    set_range(words, 65, 90, enable)
    set_range(words, 97, 122, enable)
    return
  end
  if item == "@-@" then
    set_bit(words, 64, enable)
    return
  end

  local dash = item:find("-", 2, true)
  if dash and dash < #item then
    local a = parse_atom(item:sub(1, dash - 1))
    local b = parse_atom(item:sub(dash + 1))
    if a and b then
      set_range(words, a, b, enable)
    end
    return
  end

  local code = parse_atom(item)
  if code then
    set_bit(words, code, enable)
  end
end

local function pack_u64(low_word, high_word)
  return bit.bor(
    ffi.cast(u64, ffi.cast(u32, low_word)),
    bit.lshift(ffi.cast(u64, ffi.cast(u32, high_word)), 32)
  )
end

---Parse Vim's `'iskeyword'` option string into two 64-bit ASCII bitmaps (`0..63`, `64..127`).
---@param isk string
---@return userdata lo uint64_t
---@return userdata hi uint64_t
function M.to_bitmap(isk)
  local cached = bitmap_cache[isk]
  if cached then
    return cached.lo, cached.hi
  end

  local words = { 0, 0, 0, 0 }
  for _, entry in ipairs(split_items(isk)) do
    apply_item(words, entry.item, entry.enable)
  end

  local lo = pack_u64(words[1], words[2])
  local hi = pack_u64(words[3], words[4])
  bitmap_cache[isk] = { lo = lo, hi = hi }
  return lo, hi
end

return M
