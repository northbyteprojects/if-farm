-- fs: file access over one filesystem component. Every method returns nil, reason instead of raising.
local fs = {}
local F = {}
F.__index = F

local invoke = component.invoke

function fs.new(address)
  return setmetatable({ address = address }, F)
end

-- component.invoke raises on some failures and returns nil, reason on others; fold both into nil, reason
local function call(self, method, ...)
  local r = table.pack(pcall(invoke, self.address, method, ...))
  if not r[1] then return nil, tostring(r[2]) end
  return table.unpack(r, 2, r.n)
end

function F:exists(path) return call(self, "exists", path) == true end
function F:isDirectory(path) return call(self, "isDirectory", path) == true end
function F:size(path) return (call(self, "size", path)) end
function F:remove(path) return call(self, "remove", path) end
function F:rename(from, to) return call(self, "rename", from, to) end

function F:list(path)
  local names = call(self, "list", path)
  local out = {}
  if type(names) == "table" then
    for i = 1, #names do out[i] = names[i] end
  end
  return out
end

function F:makeDirectory(path)
  local cur = ""
  for part in path:gmatch("[^/]+") do
    cur = cur .. "/" .. part
    if not self:isDirectory(cur) then
      local ok, err = call(self, "makeDirectory", cur)
      if not ok and not self:isDirectory(cur) then return nil, err or "makeDirectory failed" end
    end
  end
  return true
end

function F:read(path)
  local h, err = call(self, "open", path, "rb")
  if not h then return nil, err or "cannot open " .. path end
  local parts = {}
  while true do
    local data, e = call(self, "read", h, math.huge)
    if not data then
      if e then call(self, "close", h) return nil, e end
      break
    end
    parts[#parts + 1] = data
  end
  call(self, "close", h)
  return table.concat(parts)
end

local function put(self, path, data, mode)
  local dir = path:match("^(.*)/[^/]*$")
  if dir and dir ~= "" and not self:isDirectory(dir) then
    local ok, e = self:makeDirectory(dir)
    if not ok then return nil, e end
  end
  local h, err = call(self, "open", path, mode)
  if not h then return nil, err or "cannot open " .. path end
  for i = 1, math.max(#data, 1), 4096 do
    local ok, e = call(self, "write", h, data:sub(i, i + 4095))
    if not ok then call(self, "close", h) return nil, e or "write failed" end
  end
  call(self, "close", h)
  return true
end

function F:write(path, data) return put(self, path, data, "wb") end
function F:append(path, data) return put(self, path, data, "ab") end

-- Write path..".tmp" then rename over path. If rename will not replace an existing file, remove the old one first
-- (store.init picks up a leftover .tmp if that ever leaves no state file).
function F:writeAtomic(path, data)
  local tmp = path .. ".tmp"
  local ok, err = self:write(tmp, data)
  if not ok then return nil, err end
  if self:rename(tmp, path) then return true end
  self:remove(path)
  ok, err = self:rename(tmp, path)
  if not ok then return nil, err or "rename failed" end
  return true
end

return fs
