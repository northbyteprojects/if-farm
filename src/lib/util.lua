-- util: small helpers shared by every module (serialisation, strings, number formatting, constants).
local util = {}

util.sides = { bottom = 0, top = 1, back = 2, front = 3, right = 4, left = 5, down = 0, up = 1,
               north = 2, south = 3, west = 4, east = 5 }   -- compass names: absolute sides of non-rotating blocks

-- A full component address from a full address or a unique start of one (the player may type only the first
-- characters). Returns nil, err when nothing or several components match.
function util.resolveAddress(a, ctype)
  if type(a) ~= "string" or a == "" or type(component) ~= "table" or not component.list then return nil, "no address" end
  local hit
  for addr in component.list(ctype) do
    if addr == a then return addr end
    if addr:sub(1, #a) == a then
      if hit then return nil, "address " .. a .. " matches several components" end
      hit = addr
    end
  end
  if hit then return hit end
  return nil, "no " .. (ctype or "component") .. " with address " .. a
end
util.dirs = { down = 0, up = 1, north = 2, south = 3, west = 4, east = 5 }
util.dirVec = {
  north = { 0, 0, -1 }, south = { 0, 0, 1 }, west = { -1, 0, 0 }, east = { 1, 0, 0 },
  up = { 0, 1, 0 }, down = { 0, -1, 0 },
}
util.colours = {
  white = 0, orange = 1, magenta = 2, lightBlue = 3, yellow = 4, lime = 5, pink = 6, gray = 7,
  silver = 8, cyan = 9, purple = 10, blue = 11, brown = 12, green = 13, red = 14, black = 15,
}

local keywords = {}
for w in ("and break do else elseif end false for function goto if in local nil not or repeat return then true until while"):gmatch("%a+") do
  keywords[w] = true
end

-- Keys sort numbers first, then strings, then booleans, so the output is the same on every run.
local rank = { number = 1, string = 2, boolean = 3 }
local function keyLess(a, b)
  local ta, tb = type(a), type(b)
  if ta ~= tb then return (rank[ta] or 9) < (rank[tb] or 9) end
  if ta == "boolean" then return (not a) and b end
  return a < b
end

function util.sortedKeys(t)
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys, keyLess)
  return keys
end

local function number(v)
  if v ~= v then return "(0/0)" end
  if v == math.huge then return "(1/0)" end
  if v == -math.huge then return "(-1/0)" end
  if math.type(v) == "integer" then return tostring(v) end
  local s
  for p = 15, 17 do
    s = string.format("%." .. p .. "g", v)
    if tonumber(s) == v then break end
  end
  -- keep floats floats: "3" would come back as an integer, and LP wants floats
  if not s:find("[%.eEn]") then s = s .. ".0" end
  return s
end

local function ser(v, buf, seen)
  local t = type(v)
  if t == "number" then buf[#buf + 1] = number(v)
  elseif t == "string" then buf[#buf + 1] = string.format("%q", v)
  elseif t == "boolean" then buf[#buf + 1] = v and "true" or "false"
  elseif t == "table" then
    if seen[v] then error("util.serialize: cycle in table", 0) end
    seen[v] = true
    buf[#buf + 1] = "{"
    local n = 0
    while v[n + 1] ~= nil do
      n = n + 1
      ser(v[n], buf, seen)
      buf[#buf + 1] = ","
    end
    local rest = {}
    for k in pairs(v) do
      if not (math.type(k) == "integer" and k >= 1 and k <= n) then rest[#rest + 1] = k end
    end
    table.sort(rest, keyLess)
    for _, k in ipairs(rest) do
      local tk = type(k)
      if tk == "string" and k:match("^[%a_][%w_]*$") and not keywords[k] then
        buf[#buf + 1] = k .. "="
      elseif tk == "string" or tk == "number" or tk == "boolean" then
        buf[#buf + 1] = "["
        ser(k, buf, seen)
        buf[#buf + 1] = "]="
      else
        error("util.serialize: bad key type " .. tk, 0)
      end
      ser(v[k], buf, seen)
      buf[#buf + 1] = ","
    end
    buf[#buf + 1] = "}"
    seen[v] = nil
  else
    error("util.serialize: cannot serialize a " .. t, 0)
  end
end

function util.serialize(value)
  local buf = {}
  ser(value, buf, {})
  return require("fs").join(buf)   -- not table.concat: see fs.join
end

-- The environment is empty, so data cannot call anything.
function util.unserialize(str)
  if type(str) ~= "string" then return nil, "not a string" end
  local fn, err = load("return " .. str, "=data", "t", {})
  if not fn then return nil, err end
  local ok, res = pcall(fn)
  if not ok then return nil, res end
  return res
end

function util.deepcopy(t, seen)
  if type(t) ~= "table" then return t end
  seen = seen or {}
  if seen[t] then return seen[t] end
  local c = {}
  seen[t] = c
  for k, v in pairs(t) do c[util.deepcopy(k, seen)] = util.deepcopy(v, seen) end
  return c
end

-- sep is a plain string; without it, split on runs of whitespace. Empty fields are kept when sep is given.
function util.split(s, sep)
  local out = {}
  if not sep or sep == "" then
    for w in s:gmatch("%S+") do out[#out + 1] = w end
    return out
  end
  local pos = 1
  while true do
    local a, b = s:find(sep, pos, true)
    if not a then out[#out + 1] = s:sub(pos) break end
    out[#out + 1] = s:sub(pos, a - 1)
    pos = b + 1
  end
  return out
end

function util.trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

function util.round(x, n)
  if not n or n == 0 then return math.floor(x + 0.5) end
  local m = 10 ^ n
  return math.floor(x * m + 0.5) / m
end

function util.fmtCount(n)
  local units = { "", "k", "M", "G" }
  local v, i = n, 1
  while math.abs(v) >= 999.95 and i < #units do v = v / 1000 i = i + 1 end
  if i == 1 then return string.format("%d", math.floor(v + 0.5)) end
  local s = string.format("%.1f", v):gsub("%.0$", "")
  return s .. units[i]
end

function util.fmtTime(s)
  s = math.max(0, math.floor(s + 0.5))
  if s < 60 then return string.format("%ds", s) end
  if s < 3600 then return string.format("%dm%02ds", s // 60, s % 60) end
  if s < 86400 then return string.format("%dh%02dm", s // 3600, s // 60 % 60) end
  return string.format("%dd%02dh", s // 86400, s // 3600 % 24)
end

return util
