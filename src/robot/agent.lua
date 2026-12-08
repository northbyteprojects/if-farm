-- agent.lua: the robot program. The EEPROM loader fetches it over wireless and calls it with
-- (modemAddress, port, journalString [, mainAddress]). It decides nothing: it runs the commands the main
-- computer sends (ARCHITECTURE.md, "Robots and the protocol"), answers ack then done, and keeps a journal
-- (last command id + whether it finished) in the EEPROM data so a reboot never repeats or loses a click.
-- No OpenOS and no require: only component, computer and the standard library. Self-contained on purpose.

local VERSION = "1"
local modemAddr, port, journalStr, mainAddr = ...
local floor, abs = math.floor, math.abs
local invoke = component.invoke

local function first(kind)
  for a in component.list(kind) do return a end
end
local robot = component.proxy(first("robot"))
local ic = first("inventory_controller") and component.proxy(first("inventory_controller"))
local navc = first("navigation") and component.proxy(first("navigation"))
local eeprom = first("eeprom")

-- ---------- tiny serializer: Lua table literals both ways ----------
local KEYWORDS = {}
for w in ("and break do else elseif end false for function goto if in local nil not or repeat return then true until while"):gmatch("%a+") do
  KEYWORDS[w] = true
end
local function ser(v, out)
  local t = type(v)
  if t == "table" then
    out[#out + 1] = "{"
    local n = #v
    for i = 1, n do ser(v[i], out) out[#out + 1] = "," end
    for k, x in pairs(v) do
      if not (math.type(k) == "integer" and k >= 1 and k <= n) then
        if type(k) == "string" and k:match("^[%a_][%w_]*$") and not KEYWORDS[k] then
          out[#out + 1] = k .. "="
        else
          out[#out + 1] = "[" ser(k, out) out[#out + 1] = "]="
        end
        ser(x, out) out[#out + 1] = ","
      end
    end
    out[#out + 1] = "}"
  elseif t == "string" then out[#out + 1] = string.format("%q", v)
  elseif t == "number" then
    if v ~= v or v == math.huge or v == -math.huge then out[#out + 1] = "0"
    elseif math.type(v) == "integer" then out[#out + 1] = tostring(v)
    else out[#out + 1] = string.format("%.14g", v) end
  elseif t == "boolean" then out[#out + 1] = tostring(v)
  else out[#out + 1] = "nil" end
end
local function serialize(v) local out = {} ser(v, out) return table.concat(out) end
local function unserialize(s)
  -- empty environment: a received literal cannot reach any function
  local f = load("return " .. s, "=msg", "t", {})
  if not f then return nil end
  local ok, v = pcall(f)
  if ok then return v end
end

-- ---------- inflate (RFC 1951), after zlib's puff.c ----------
local function reader(s, pos) return {s = s, pos = pos, buf = 0, cnt = 0} end
local function bits(r, n)
  while r.cnt < n do
    local b = r.s:byte(r.pos)
    if not b then error("compressed data ended early") end
    r.pos = r.pos + 1
    r.buf = r.buf + b * 2 ^ r.cnt
    r.cnt = r.cnt + 8
  end
  local p = 2 ^ n
  local v = r.buf % p
  r.buf = (r.buf - v) / p
  r.cnt = r.cnt - n
  return math.floor(v)
end
local function build(lengths, n)
  local count, offs, sym = {}, {}, {}
  for i = 0, 15 do count[i] = 0 end
  for i = 0, n - 1 do local l = lengths[i] or 0 count[l] = count[l] + 1 end
  offs[1] = 0
  for i = 1, 14 do offs[i + 1] = offs[i] + count[i] end
  for i = 0, n - 1 do
    local l = lengths[i] or 0
    if l ~= 0 then sym[offs[l]] = i offs[l] = offs[l] + 1 end
  end
  return {count = count, sym = sym}
end
local function decode(r, h)
  local code, first, index = 0, 0, 0
  for len = 1, 15 do
    code = code + bits(r, 1)
    local c = h.count[len]
    if code - c < first then return h.sym[index + (code - first)] end
    index = index + c
    first = (first + c) * 2
    code = code * 2
  end
  error("bad compressed data")
end
local LBASE = {[0]=3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258}
local LEXT  = {[0]=0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0}
local DBASE = {[0]=1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577}
local DEXT  = {[0]=0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13}
local ORDER = {16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15}
local fixedL, fixedD
local function codes(r, out, lcode, dcode)
  while true do
    local sym = decode(r, lcode)
    if sym < 256 then
      out[#out + 1] = sym
    elseif sym == 256 then
      return
    else
      sym = sym - 257
      if sym >= 29 then error("bad length code") end
      local len = LBASE[sym] + bits(r, LEXT[sym])
      local ds = decode(r, dcode)
      if ds >= 30 then error("bad distance code") end
      local dist = DBASE[ds] + bits(r, DEXT[ds])
      local n = #out
      if dist > n then error("distance too far back") end
      for i = 1, len do out[n + i] = out[n + i - dist] end
    end
  end
end
local function inflate(s, pos)
  local r, out = reader(s, pos), {}
  repeat
    local last = bits(r, 1)
    local typ = bits(r, 2)
    if typ == 0 then
      r.buf, r.cnt = 0, 0
      local a, b = s:byte(r.pos, r.pos + 1)
      local len = a + b * 256
      r.pos = r.pos + 4
      for i = 0, len - 1 do out[#out + 1] = s:byte(r.pos + i) end
      r.pos = r.pos + len
    elseif typ == 1 then
      if not fixedL then
        local l = {}
        for i = 0, 143 do l[i] = 8 end
        for i = 144, 255 do l[i] = 9 end
        for i = 256, 279 do l[i] = 7 end
        for i = 280, 287 do l[i] = 8 end
        fixedL = build(l, 288)
        local d = {}
        for i = 0, 29 do d[i] = 5 end
        fixedD = build(d, 30)
      end
      codes(r, out, fixedL, fixedD)
    elseif typ == 2 then
      local nlen, ndist, ncode = bits(r, 5) + 257, bits(r, 5) + 1, bits(r, 4) + 4
      local lengths = {}
      for i = 1, 19 do lengths[ORDER[i]] = 0 end
      for i = 1, ncode do lengths[ORDER[i]] = bits(r, 3) end
      local lencode = build(lengths, 19)
      local all, idx = {}, 0
      while idx < nlen + ndist do
        local sym = decode(r, lencode)
        if sym < 16 then
          all[idx] = sym idx = idx + 1
        else
          local len, rep = 0, 0
          if sym == 16 then
            if idx == 0 then error("repeat with no previous length") end
            len = all[idx - 1] rep = 3 + bits(r, 2)
          elseif sym == 17 then rep = 3 + bits(r, 3)
          else rep = 11 + bits(r, 7) end
          for _ = 1, rep do all[idx] = len idx = idx + 1 end
        end
      end
      local l, d = {}, {}
      for i = 0, nlen - 1 do l[i] = all[i] end
      for i = 0, ndist - 1 do d[i] = all[nlen + i] end
      codes(r, out, build(l, nlen), build(d, ndist))
    else
      error("bad block type")
    end
  until last == 1
  local parts = {}
  for i = 1, #out, 4096 do parts[#parts + 1] = string.char(table.unpack(out, i, math.min(i + 4095, #out))) end
  return table.concat(parts)
end

local function gunzip(s)
  local b1, b2, _, flg = s:byte(1, 4)
  if b1 ~= 0x1f or b2 ~= 0x8b then error("not gzip data") end
  local pos = 11
  if flg % 8 >= 4 then local a, b = s:byte(pos, pos + 1) pos = pos + 2 + a + b * 256 end
  if flg % 16 >= 8 then while s:byte(pos) ~= 0 do pos = pos + 1 end pos = pos + 1 end
  if flg % 32 >= 16 then while s:byte(pos) ~= 0 do pos = pos + 1 end pos = pos + 1 end
  if flg % 4 >= 2 then pos = pos + 2 end
  return inflate(s, pos)
end

-- ---------- NBT (big-endian) ----------
local function u(s, p, n) local v = 0 for i = 0, n - 1 do v = v * 256 + s:byte(p + i) end return v end
local function signed(v, n)
  local half = 2 ^ (8 * n - 1)
  if v >= half then v = v - 2 * half end
  return math.tointeger and math.tointeger(v) or v
end
local function f32(s, p)
  local b1, b2, b3, b4 = s:byte(p, p + 3)
  local sign = b1 >= 128 and -1 or 1
  local e = (b1 % 128) * 2 + math.floor(b2 / 128)
  local m = (b2 % 128) * 65536 + b3 * 256 + b4
  if e == 0 then return sign * m * 2 ^ -149 elseif e == 255 then return m == 0 and sign * math.huge or 0 / 0 end
  return sign * (1 + m / 2 ^ 23) * 2 ^ (e - 127)
end
local function f64(s, p)
  local b = {s:byte(p, p + 7)}
  local sign = b[1] >= 128 and -1 or 1
  local e = (b[1] % 128) * 16 + math.floor(b[2] / 16)
  local m = (b[2] % 16)
  for i = 3, 8 do m = m * 256 + b[i] end
  if e == 0 then return sign * m * 2 ^ -1074 elseif e == 2047 then return m == 0 and sign * math.huge or 0 / 0 end
  return sign * (1 + m / 2 ^ 52) * 2 ^ (e - 1023)
end
local readTag
local function readPayload(s, p, typ)
  if typ == 1 then return signed(u(s, p, 1), 1), p + 1
  elseif typ == 2 then return signed(u(s, p, 2), 2), p + 2
  elseif typ == 3 then return signed(u(s, p, 4), 4), p + 4
  elseif typ == 4 then return signed(u(s, p, 8), 8), p + 8
  elseif typ == 5 then return f32(s, p), p + 4
  elseif typ == 6 then return f64(s, p), p + 8
  elseif typ == 7 then local n = u(s, p, 4) return "<" .. n .. " bytes>", p + 4 + n
  elseif typ == 8 then local n = u(s, p, 2) return s:sub(p + 2, p + 1 + n), p + 2 + n
  elseif typ == 9 then
    local et, n = s:byte(p), signed(u(s, p + 1, 4), 4)
    local list, q = {}, p + 5
    for i = 1, n do list[i], q = readPayload(s, q, et) end
    return list, q
  elseif typ == 10 then
    local c, q = {}, p
    while true do
      local tt = s:byte(q)
      if tt == 0 then return c, q + 1 end
      local name, v
      name, v, q = readTag(s, q)
      c[name] = v
    end
  elseif typ == 11 then
    local n = u(s, p, 4)
    local a = {}
    for i = 1, n do a[i] = signed(u(s, p + 4 * i, 4), 4) end
    return a, p + 4 + 4 * n
  end
  error("unknown NBT tag type " .. tostring(typ))
end
readTag = function(s, p)
  local typ = s:byte(p)
  local n = u(s, p + 1, 2)
  local name = s:sub(p + 3, p + 2 + n)
  local v, q = readPayload(s, p + 3 + n, typ)
  return name, v, q
end
local function nbtParse(s)
  local _, v = readTag(s, 1)
  return v
end


-- ---------- toolbox summary (GT "Field Engineer's Toolbox", NBT gt5u.toolbox:Contents) ----------
local TOOLSLOT = { [0] = "wrench", [1] = "wireCutter", [2] = "screwdriver", [3] = "softMallet", [8] = "hardHammer",
                   [9] = "crowbar", [10] = "solderingIron" }
local GENERAL = { [4] = true, [5] = true, [6] = true, [11] = true, [12] = true, [13] = true }

local function toolboxSummary(stack)
  local sum = { tools = {}, solder = 0, battery = stack.charge, batteryMax = stack.maxCharge }
  if not stack.tag then sum.err = "no tag" return sum end
  local ok, root = pcall(function() return nbtParse(gunzip(stack.tag)) end)
  if not ok or type(root) ~= "table" then sum.err = "nbt: " .. tostring(root) return sum end
  local c = root["gt5u.toolbox:Contents"] or root
  if type(c.Items) ~= "table" then sum.err = "no contents" return sum end
  for _, it in ipairs(c.Items) do
    local slot, tag = it.Slot, it.tag or {}
    local ts = tag["GT.ToolStats"]
    if TOOLSLOT[slot] then
      sum.tools[TOOLSLOT[slot]] = { wear = ts and ts.Damage or 0, max = ts and ts.MaxDamage, charge = tag["GT.ItemCharge"],
        electric = (ts and ts.Electric and ts.Electric ~= 0) or nil, meta = it.Damage }
    elseif slot == 7 then
      sum.battery = sum.battery or tag["GT.ItemCharge"]
    elseif GENERAL[slot] and not ts then
      sum.solder = sum.solder + (it.Count or 1)
    end
  end
  return sum
end

local function isToolbox(s)
  return s and (tostring(s.name):find("Toolbox", 1, true) or tostring(s.label):lower():find("toolbox", 1, true)) and true
end

local function stackInfo(s, withBox)
  if not s then return nil end
  local e = { name = s.name, damage = s.damage, label = s.label, size = s.size, maxSize = s.maxSize,
              charge = s.charge, maxCharge = s.maxCharge }
  if s.maxDamage and s.maxDamage > 0 then e.durability = 1 - (s.damage or 0) / s.maxDamage end
  if withBox and isToolbox(s) then e.toolbox = toolboxSummary(s) end
  return e
end

-- ---------- journal and messages ----------
local function journal(id, done)
  if eeprom then pcall(invoke, eeprom, "setData", tostring(id) .. "," .. (done and 1 or 0)) end
end

local function send(m)
  local s = serialize(m)
  if #s > 7800 then
    s = serialize({ t = m.t, id = m.id, ok = false, err = "result too big (" .. #s .. " bytes)" })
  end
  if mainAddr then invoke(modemAddr, "send", mainAddr, port, s)
  else invoke(modemAddr, "broadcast", port, s) end
end

-- ---------- navigation helpers ----------
local NAMES = { [2] = "north", [3] = "south", [4] = "west", [5] = "east" }
local NUMS = { north = 2, south = 3, west = 4, east = 5 }
local CW = { [2] = 5, [5] = 3, [3] = 4, [4] = 2 }

local function pos()
  if not navc then return nil, "no navigation upgrade" end
  local x, y, z = navc.getPosition()
  if not x then return nil, tostring(y) end
  return { x = floor(x), y = floor(y), z = floor(z) }
end

local function turnTo(d)
  local f = navc and navc.getFacing()
  if not f then return nil, "no facing" end
  if f == d then return true end
  if CW[f] == d then robot.turn(true)
  elseif CW[CW[f]] == d then robot.turn(true) robot.turn(true)
  else robot.turn(false) end
  if navc.getFacing() ~= d then return nil, "turn failed" end
  return true
end

local SIDE = { down = 0, up = 1, back = 2, front = 3, right = 4, left = 5 }
-- {side to click, the block's face as seen from the robot}: the near face must be named (PLAN.md 15)
local CLICK = { front = { 3, 2 }, up = { 1, 0 }, down = { 0, 1 } }

-- ---------- state and message handling ----------
local busy, curId, abortFlag, pending, last = false, nil, false, nil, nil
local ops = {}

local minFree = math.huge
local function noteFree()
  local f = computer.freeMemory()
  if f < minFree then minFree = f end
  return f
end

local function statusMsg()
  local free = noteFree()
  local p = pos()
  local d, why = robot.durability()
  return { t = "status", energy = computer.energy(), maxEnergy = computer.maxEnergy(), pos = p,
           facing = navc and NAMES[navc.getFacing() or 0], busy = busy, id = curId,
           tool = { durability = d, why = why }, slots = robot.inventorySize(), version = VERSION,
           lastId = last and last.id, lastOk = last and last.msg.ok,
           free = free, total = computer.totalMemory(), minFree = minFree }
end

local function handle(name, _, from, p, _, payload)
  if name ~= "modem_message" or p ~= port or type(payload) ~= "string" then return end
  if mainAddr and from ~= mainAddr then return end
  local m = unserialize(payload)
  if type(m) ~= "table" then return end
  if not mainAddr and (m.t == "cmd" or m.t == "ping") then mainAddr = from end   -- first contact; later ones must match
  if m.t == "ping" then send(statusMsg())
  elseif m.t == "reboot" then computer.shutdown(true)
  elseif m.t == "abort" then if busy then abortFlag = true end
  elseif m.t == "cmd" and m.id ~= nil and type(m.op) == "string" then
    if busy then
      if m.id == curId then send({ t = "ack", id = m.id })
      else send({ t = "done", id = m.id, ok = false, err = "busy" }) end
    elseif last and last.id == m.id then
      send({ t = "ack", id = m.id })       -- the main computer re-asked: repeat the answer, do not repeat the work
      send(last.msg)
    else
      pending = m
    end
  end
end

local function poll()
  noteFree()
  local sig = table.pack(computer.pullSignal(0))
  if sig[1] then handle(table.unpack(sig, 1, sig.n)) end
end

-- ---------- commands: each returns ok, result, err, extra fields for the done message ----------
ops.status = function() local s = statusMsg() s.t = nil return true, s end

ops.path = function(a)
  local steps = a.steps or {}
  local p, perr = pos()
  if not p then return false, nil, "no position", { why = perr } end
  for _, c in ipairs(steps) do
    poll()
    if abortFlag then return false, { pos = p }, "aborted", { pos = p } end
    if not (c.x == p.x and c.y == p.y and c.z == p.z) then
      local dx, dy, dz = c.x - p.x, c.y - p.y, c.z - p.z
      if abs(dx) + abs(dy) + abs(dz) ~= 1 then return false, nil, "not adjacent", { pos = p, blocked = c } end
      local ok, why
      if dy ~= 0 then
        ok, why = robot.move(dy > 0 and 1 or 0)
      else
        local d = dx == 1 and 5 or dx == -1 and 4 or dz == 1 and 3 or 2
        local tok, terr = turnTo(d)
        if not tok then return false, nil, "turn", { pos = p, why = terr } end
        ok, why = robot.move(3)
      end
      if not ok then return false, { pos = p }, "blocked", { blocked = c, pos = p, why = tostring(why) } end
      local np = pos() or c
      if np.x ~= c.x or np.y ~= c.y or np.z ~= c.z then
        return false, { pos = np }, "position", { pos = np, why = "not where the move should end" }
      end
      p = np
    end
  end
  return true, { pos = p }
end

ops.face = function(a)
  local d = NUMS[a.dir]
  if not d then return false, nil, "bad dir" end
  local ok, why = turnTo(d)
  if not ok then return false, nil, why end
  return true, { facing = a.dir }
end

ops.use = function(a)
  local f = CLICK[a.face or "front"]
  if not f then return false, nil, "bad face" end
  local slot = a.slot
  if slot then
    robot.select(slot)
    local ok, why = ic.equip()
    if not ok then return false, nil, "equip: " .. tostring(why) end
  end
  -- times: several clicks in one command (a soft mallet's off-and-on kick), a quarter second apart; count says how
  -- many took. Messages that come in meanwhile are handled as usual.
  local times = math.max(1, math.min(tonumber(a.times) or 1, 8))
  local used, how, count = false, nil, 0
  for k = 1, times do
    used, how = robot.use(f[1], f[2], a.sneak and true or false)
    if not used then break end
    count = k
    if k < times then
      local untilT = computer.uptime() + 0.25
      repeat
        local sig = table.pack(computer.pullSignal(math.max(0, untilT - computer.uptime())))
        if sig[1] then handle(table.unpack(sig, 1, sig.n)) end
      until computer.uptime() >= untilT
    end
  end
  used = count > 0
  if slot then
    robot.select(slot)
    if not ic.equip() then return false, { used = used, how = how, count = count }, "equip back failed" end
  end
  return true, { used = used, how = how, count = count }
end

ops.inv = function(a)
  local n = robot.inventorySize()
  local list = { size = n }
  local freeSlot
  for i = 1, n do
    local e = stackInfo(ic.getStackInInternalSlot(i), true)
    if e then e.slot = i list[#list + 1] = e elseif not freeSlot then freeSlot = i end
  end
  if a.hand then
    list.hand = false
    if freeSlot then
      -- read the tool slot by swapping it into an empty slot and back
      robot.select(freeSlot)
      ic.equip()
      list.hand = stackInfo(ic.getStackInInternalSlot(freeSlot), true) or false
      ic.equip()
    end
  end
  return true, list
end

ops.scan = function(a)
  local side = SIDE[a.side or "front"]
  local size = ic.getInventorySize(side)
  if not size then return false, nil, "no inventory" end
  local stacks = {}
  for slot = 1, size do
    local e = stackInfo(ic.getStackInSlot(side, slot), true)
    if e then stacks[slot] = e end
  end
  return true, { size = size, stacks = stacks }
end

ops.take = function(a)
  local side = SIDE[a.side or "front"]
  local into = a.into
  local function held()
    if into then return robot.count(into) end
    local t = 0
    for i = 1, robot.inventorySize() do t = t + robot.count(i) end
    return t
  end
  if into then robot.select(into) end
  local before = held()
  ic.suckFromSlot(side, a.slot, a.n or 1)
  return true, { moved = held() - before }
end

ops.put = function(a)
  local side = SIDE[a.side or "front"]
  robot.select(a.from)
  local before = robot.count(a.from)
  if a.slot then ic.dropIntoSlot(side, a.slot, a.n or before) else robot.drop(side, a.n or before) end
  return true, { moved = before - robot.count(a.from) }
end

ops.equip = function(a)
  robot.select(a.slot)
  local ok, why = ic.equip()
  return ok and true or false, { ok = ok and true or false }, (not ok) and tostring(why) or nil
end

ops.select = function(a)
  local ok = robot.select(a.slot)
  return ok and true or false, { ok = ok and true or false }
end

local function run(c)
  busy, curId, abortFlag = true, c.id, false
  send({ t = "ack", id = c.id })
  local journaled = c.op ~= "status"
  if journaled then journal(c.id, false) end
  local msg = { t = "done", id = c.id }
  local fn = ops[c.op]
  if not fn then
    msg.ok, msg.err = false, "unknown op " .. tostring(c.op)
  else
    local r = table.pack(pcall(fn, type(c.args) == "table" and c.args or {}))
    if not r[1] then
      msg.ok, msg.err = false, "error: " .. tostring(r[2])
    else
      msg.ok, msg.result, msg.err = r[2] and true or false, r[3], r[4]
      if type(r[5]) == "table" then for k, v in pairs(r[5]) do msg[k] = v end end
    end
  end
  if journaled then journal(c.id, true) end
  last = { id = c.id, msg = msg }
  busy = false
  send(msg)
end

-- ---------- main loop ----------
invoke(modemAddr, "open", port)
local nextStatus = 0
send({ t = "ready", version = VERSION })
while true do
  if pending then local c = pending pending = nil run(c) end
  local now = computer.uptime()
  if now >= nextStatus then send(statusMsg()) nextStatus = now + 10 end
  local sig = table.pack(computer.pullSignal(math.max(0.05, math.min(1, nextStatus - now))))
  if sig[1] then handle(table.unpack(sig, 1, sig.n)) end
end
