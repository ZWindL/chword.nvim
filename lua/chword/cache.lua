local config = require("chword.config")

local M = {}

-- Doubly-linked list + hashmap LRU cache keyed by string.
local map = {}
local head = nil -- most recently used
local tail = nil -- least recently used
local size = 0

local function unlink(node)
  if node.prev then
    node.prev.next = node.next
  else
    head = node.next
  end
  if node.next then
    node.next.prev = node.prev
  else
    tail = node.prev
  end
  node.prev = nil
  node.next = nil
end

local function push_front(node)
  node.prev = nil
  node.next = head
  if head then
    head.prev = node
  else
    tail = node
  end
  head = node
end

---@param key string
---@return any?
function M.get(key)
  local node = map[key]
  if not node then
    return nil
  end
  if node ~= head then
    unlink(node)
    push_front(node)
  end
  return node.value
end

---@param key string
---@param value any
function M.put(key, value)
  local max_size = config.options.cache_size or 64
  if max_size <= 0 then
    return
  end

  local existing = map[key]
  if existing then
    existing.value = value
    if existing ~= head then
      unlink(existing)
      push_front(existing)
    end
    return
  end

  local node = { key = key, value = value, prev = nil, next = nil }
  map[key] = node
  push_front(node)
  size = size + 1

  while size > max_size and tail do
    local old = tail
    unlink(old)
    map[old.key] = nil
    size = size - 1
  end
end

function M.clear()
  map = {}
  head = nil
  tail = nil
  size = 0
end

---@return integer
function M.size()
  return size
end

---@param bufnr integer
---@param changedtick integer
---@param lnum integer
---@param opts_sig string
---@return string
function M.line_key(bufnr, changedtick, lnum, opts_sig)
  return string.format("%d:%d:%d:%s", bufnr, changedtick, lnum, opts_sig)
end

return M
