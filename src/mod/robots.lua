-- robots: the wireless link to the robots (ARCHITECTURE.md, "Robots and the protocol").
-- Delivers the agent program when a robot says hello, keeps a record of every robot heard, and sends commands with an
-- ack timeout, resends (same id, so the agent never repeats work) and a journal check when a robot restarted.
-- Only addresses in cfg.robots are commanded; other robots that said hello are listed by robots.unregistered().

local util = require("util")
local store = require("store")

local robots = {}

local PROGRAM = "/ifarm/src/robot/agent.lua"
local PACKET = 7600          -- serialized prog message must stay under the 8192-byte modem packet
local ACK_WAIT = 2           -- seconds before the same command is sent again
local MAX_SENDS = 4
local RESEND_DONE = 6        -- after the ack: ask again now and then, the agent repeats a lost done
local OFFLINE_AFTER = 35     -- status comes every 10 s
local ALERT_AFTER = 90
local DELIVER_GAP = 5
-- commands whose effect on the world matters if they are cut off: robots.resolve tells how the last of them ended
local TRACKED = { use = true, take = true, put = true, equip = true }        -- do not send the program again to the same robot within this many seconds

local cfg, modem, port
local seen = {}              -- [address] = record (every robot heard)
local pending = {}           -- [cmdId] = { addr, acked, done, rebooted }
local calling = {}           -- [address] = true while a call is in flight (the agent runs one command at a time)
local idBase, idN = "0", 0

local function now() return rt.now() end

local function short(addr) return tostring(addr):sub(1, 8) end

local function registered(addr)
  for _, a in ipairs((cfg and cfg.robots) or {}) do if a == addr then return true end end
  return false
end

local function rec(addr)
  local r = seen[addr]
  if not r then
    r = { address = addr, online = false, lastSeen = 0 }
    seen[addr] = r
  end
  return r
end

local function stored(addr)
  local t = store.get("robots")
  if type(t) ~= "table" then t = {} store.set("robots", t) end
  t[addr] = t[addr] or {}
  return t[addr], t
end

local function send(addr, msg)
  if not modem then return false end
  return modem.send(addr, port, util.serialize(msg))
end

local function findModem()
  local fallback
  for a in component.list("modem") do
    local p = component.proxy(a)
    if p.isWireless and p.isWireless() then return p end
    fallback = fallback or p
  end
  return fallback
end

-- ---------- program delivery ----------
local function deliver(addr)
  local r = rec(addr)
  if r.deliveredAt and now() - r.deliveredAt < DELIVER_GAP then return end
  r.deliveredAt = now()
  local src, err = rt.fs:read(PROGRAM)
  if not src then log.error("robots: cannot read %s: %s", PROGRAM, tostring(err)) return end
  -- cut by serialized size: quotes and newlines grow when escaped
  local pieces, pos = {}, 1
  while pos <= #src do
    local n = 7000
    local piece
    repeat
      piece = src:sub(pos, pos + n - 1)
      local size = #util.serialize({ t = "prog", seq = 999, total = 999, data = piece })
      if size > PACKET then n = math.floor(n * 0.9) end
    until size <= PACKET or n < 100
    pieces[#pieces + 1] = piece
    pos = pos + #piece
  end
  for i, piece in ipairs(pieces) do
    send(addr, { t = "prog", seq = i, total = #pieces, data = piece })
  end
  log.info("robots: sent the program to %s (%d bytes, %d messages)", short(addr), #src, #pieces)
end

-- ---------- incoming ----------
local function parseJournal(j)
  if type(j) == "string" then
    local id, done = j:match("^(.*),([01])$")
    if id then return { id = id, done = done == "1" } end
    return nil
  end
  if type(j) ~= "table" then return nil end
  local id, done = j.id or j[1], j.done
  if done == nil then done = j[2] end
  if id == nil or id == "" then return nil end
  return { id = tostring(id), done = done == true or done == 1 or done == "1" }
end

local function onStatus(r, m)
  r.online = true
  r.pos, r.facing = m.pos, m.facing
  r.energy, r.maxEnergy, r.busy = m.energy, m.maxEnergy, m.busy
  r.busyId = m.busy and m.id or nil
  r.lastId, r.lastOk = m.lastId, m.lastOk
  r.tool, r.slots = m.tool, m.slots
  r.version = m.version or r.version
  r.free, r.total, r.minFree = m.free, m.total, m.minFree    -- the robot's own memory, bytes (perf log, Setup page)
end

local function onMessage(_, _, from, p, _, payload)
  if p ~= port or type(payload) ~= "string" then return end
  local m = util.unserialize(payload)
  if type(m) ~= "table" or type(m.t) ~= "string" then return end
  local r = rec(from)
  local wasOnline = r.online
  r.lastSeen = now()
  if m.t == "hello" then
    r.online = false
    r.helloAt = now()
    r.journal = parseJournal(m.journal)
    r.busy = false
    for id, pc in pairs(pending) do
      if pc.addr == from and not pc.done then
        local j = r.journal
        pc.rebooted = { started = j ~= nil and j.id == id, finished = j ~= nil and j.id == id and j.done }
      end
    end
    deliver(from)
  elseif m.t == "ready" or m.t == "status" then
    if m.t == "ready" then r.version = m.version end
    onStatus(r, m)
  elseif m.t == "ack" then
    local pc = pending[m.id]
    if pc then pc.acked = true end
  elseif m.t == "done" then
    local pc = pending[m.id]
    if pc then
      pc.acked, pc.done = true, m
    end
    -- also when nobody waits (the main computer restarted): remember how the last command ended
    local s = registered(from) and stored(from) or {}
    if s.last and s.last.id == m.id then
      s.last.state, s.last.ok, s.last.err = "done", m.ok == true, m.err
      store.set("robots", store.get("robots"))
    end
  else
    return
  end
  if wasOnline ~= r.online or m.t == "status" or m.t == "ready" then rt.emit("robot_status", from) end
end

-- ---------- API ----------
function robots.init(c)
  cfg = c
  port = cfg.modemPort or 4711
  math.randomseed(os.time() + math.floor(computer.uptime() * 1000))
  idBase = string.format("%05x", math.random(0, 0xfffff))
  modem = findModem()
  if not modem then
    log.warn("robots: no modem found")
  else
    modem.open(port)
  end
  rt.on("modem_message", onMessage)
  rt.on("config_reloaded", function() cfg = require("config").get() end)
  rt.every(5, function()
    local t = now()
    for addr, r in pairs(seen) do
      if r.online and t - r.lastSeen > OFFLINE_AFTER then
        r.online = false
        rt.emit("robot_status", addr)
      end
      if registered(addr) then
        if not r.online and r.lastSeen > 0 and t - r.lastSeen > ALERT_AFTER then
          log.alert("robot:" .. addr, "warn", "Robot " .. short(addr) .. " is not answering")
        elseif r.online then
          log.clear("robot:" .. addr)
        end
      end
    end
  end)
end

function robots.list()
  local out = {}
  for _, a in ipairs((cfg and cfg.robots) or {}) do out[#out + 1] = a end
  return out
end

function robots.registered(addr) return registered(addr) end

function robots.get(addr)
  local r = seen[addr]
  if not r then
    if registered(addr) then return { address = addr, online = false, lastSeen = 0 } end
    return nil
  end
  return util.deepcopy(r)
end

-- robots that said hello or status but are not in cfg.robots (for the Setup page)
function robots.unregistered()
  local out = {}
  for addr, r in pairs(seen) do
    if not registered(addr) and now() - r.lastSeen < 120 then out[#out + 1] = util.deepcopy(r) end
  end
  table.sort(out, function(a, b) return a.address < b.address end)
  return out
end

function robots.ping(addr) send(addr, { t = "ping" }) end

function robots.abort(addr) send(addr, { t = "abort" }) end

-- the agent shuts the robot down and restarts it (new program from the EEPROM loader)
function robots.reboot(addr) send(addr, { t = "reboot" }) end

-- the Setup page's "restart all robots"
function robots.rebootAll()
  for _, a in ipairs((cfg and cfg.robots) or {}) do robots.reboot(a) end
end

-- How did the last click, take, put or equip command to this robot end? For jobs that were running when the main computer restarted.
-- Returns "none" | "running" | "finished" | "started" | "never" | "unknown", and the stored record { id, op, state, ok, err }.
--   finished: it ran to the end (the agent's done, or the journal says done); started: the robot restarted in the middle
--   (the effect is uncertain); never: the robot has not seen it; running: the agent is on it right now.
function robots.resolve(addr)
  local s = stored(addr)
  local last = s.last
  if not last then return "none" end
  if last.state == "done" then return "finished", last end
  local r = seen[addr]
  if r and r.lastId == last.id then return "finished", last end
  if r and r.busyId == last.id and r.busy then return "running", last end
  if r and r.journal then
    if r.journal.id == last.id then return (r.journal.done and "finished" or "started"), last end
    return "never", last
  end
  return "unknown", last
end

local function newId()
  idN = idN + 1
  return idBase .. "-" .. idN
end

local function doCall(addr, op, args, timeout)
  local id = newId()
  local pc = { addr = addr, acked = false }
  pending[id] = pc
  local s, all = stored(addr)
  local tracked = TRACKED[op]
  if tracked then
    s.last = { id = id, op = op, state = "sent", at = now() }
    store.set("robots", all)
  end
  if seen[addr] and op ~= "status" then seen[addr].journal = nil end    -- the hello journal is about an older command now
  local msg = { t = "cmd", id = id, op = op, args = args or {} }
  local t0, sent, lastSend = now(), 0, -1e9
  while true do
    local t = now()
    if pc.done or pc.rebooted then break end
    if not pc.acked then
      if t - lastSend >= ACK_WAIT then
        if sent >= MAX_SENDS then pending[id] = nil return nil, nil, "no answer" end
        send(addr, msg)
        sent, lastSend = sent + 1, t
      end
    else
      if t - t0 > timeout then pending[id] = nil return nil, nil, "timeout" end
      if t - lastSend >= RESEND_DONE then send(addr, msg) lastSend = t end
    end
    rt.sleep(0.1)
  end
  pending[id] = nil
  if pc.rebooted and not pc.done then
    if tracked then s.last.state = pc.rebooted.finished and "finished" or "started" end
    return false, pc.rebooted, "rebooted"
  end
  local d = pc.done
  if tracked then s.last.state, s.last.ok, s.last.err = "done", d.ok == true, d.err end
  if d.ok then return true, d.result end
  -- on failure the result is the whole done message: err, result, blocked, pos, why
  return false, d, d.err
end

-- inside a task. ok, result, err.
--   ok = true:  result = what the agent returned
--   ok = false: result = the done message (fields blocked, pos, why, result), err = the agent's error text
--   ok = nil:   err = "no answer" | "timeout" | "not registered" | "busy"
--   ok = false, err = "rebooted": the robot restarted while the command ran; result = { started, finished } from its journal
function robots.call(addr, op, args, timeout)
  if not registered(addr) then return nil, nil, "not registered" end
  timeout = timeout or 30
  local t0 = now()
  while calling[addr] do
    rt.sleep(0.2)
    if now() - t0 > timeout + 10 then return nil, nil, "busy" end
  end
  calling[addr] = true
  local r = table.pack(pcall(doCall, addr, op, args, timeout))
  calling[addr] = nil
  if not r[1] then error(r[2], 0) end
  return table.unpack(r, 2, r.n)
end

return robots
