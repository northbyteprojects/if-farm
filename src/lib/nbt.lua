-- nbt: reader for uncompressed NBT (big-endian). Ported from tests/tlib.lua; same results.
-- Compounds become tables {name = value}, lists arrays, numbers Lua numbers; byte arrays come back as "<n bytes>".
local nbt = {}

local unpack = string.unpack
local readTag

local function readPayload(s, p, typ)
  if typ == 1 then return unpack(">i1", s, p)
  elseif typ == 2 then return unpack(">i2", s, p)
  elseif typ == 3 then return unpack(">i4", s, p)
  elseif typ == 4 then return unpack(">i8", s, p)
  elseif typ == 5 then return unpack(">f", s, p)
  elseif typ == 6 then return unpack(">d", s, p)
  elseif typ == 7 then local n = unpack(">I4", s, p) return "<" .. n .. " bytes>", p + 4 + n
  elseif typ == 8 then local n = unpack(">I2", s, p) return s:sub(p + 2, p + 1 + n), p + 2 + n
  elseif typ == 9 then
    local et, n = unpack(">I1", s, p), unpack(">i4", s, p + 1)
    local list, q = {}, p + 5
    for i = 1, n do list[i], q = readPayload(s, q, et) end
    return list, q
  elseif typ == 10 then
    local c, q = {}, p
    while true do
      local tt = s:byte(q)
      if tt == nil then error("NBT ended early", 0) end
      if tt == 0 then return c, q + 1 end
      local name, v
      name, v, q = readTag(s, q)
      c[name] = v
    end
  elseif typ == 11 then
    local n = unpack(">i4", s, p)
    local a = {}
    for i = 1, n do a[i] = unpack(">i4", s, p + 4 * i) end
    return a, p + 4 + 4 * n
  end
  error("unknown NBT tag type " .. tostring(typ), 0)
end

readTag = function(s, p)
  local typ = s:byte(p)
  local n = unpack(">I2", s, p + 1)
  local name = s:sub(p + 3, p + 2 + n)
  local v, q = readPayload(s, p + 3 + n, typ)
  return name, v, q
end

function nbt.parse(s)
  local _, v = readTag(s, 1)
  return v
end

-- item NBT from OpenComputers is gzipped
function nbt.parseGz(s)
  return nbt.parse(require("inflate").gunzip(s))
end

return nbt
