-- jobs: the job queue, dispatch to robots, preemption between steps, tool handling (ARCHITECTURE.md "Jobs",
-- PLAN.md sections 7 and 8).
--
-- A job is a list of steps run by one robot. Steps are plain data so the queue survives a reboot (store.jobs):
--   { "tools", need = { "screwdriver", "mallet", "tape" } }   make sure the robot carries these (supply chest if not)
--   { "goto", spot = "click:F1" }                             fly there and face the spot's direction
--   { "click", tool = "screwdriver", spot = "click:F1", n = 1 }
--   { "getToolbox" } / { "returnToolbox", unlessQueued = true }
--   { "fetch", item = "screwdriver" }
--   { "charge" }
--   { "check", name = "maintClear" | "farmOn", farm = F, wait = 5, skip = n, failAlert = true, redoTo = i, maxRedo = n }
-- A click step goes to its spot first when the robot is not there, so a job preempted between steps resumes cleanly.

local util = require("util")
local store = require("store")
local nav = require("nav")
local robots = require("robots")

local jobs = {}

local MAINT_PRIO = 1e9        -- math.huge cannot be stored; anything >= this counts as maintenance
local CHARGE_PRIO = 5e8       -- a charge job for a low robot: before everything but maintenance
local LOW_ENERGY = 0.30
local CRIT_ENERGY = 0.10      -- below this even maintenance waits for the Charger
local CHARGE_DONE = 0.95
local STOCK_PRIO = 0.2        -- an idle robot's own fetch of a missing screwdriver / soft mallet (real work comes first)
local LINGER = 180            -- an idle robot waits up to this long (s) before parking while a farm loads or starts
local IDLE_CHARGE = 0.75      -- an idle robot below this joins the Charger queue; charged (CHARGE_DONE) it parks again
local CHARGE_TIMEOUT = 900
local MAX_REPLAN = 5           -- failed moves into cells the map already had as walls, per trip
local MAX_LEARN = 60          -- new walls learned in one trip (a fresh map around a busy base needs a few dozen)
local MAX_BUMPS = 60          -- waits for other robots in the way during one trip (about 2 minutes)
local WAIT_MAX = 900          -- seconds a robot waits for a spot another robot holds before the step fails
local TOOLBOX_WAIT = 600      -- seconds a maintenance job waits for a toolbox to come back before using tape alone
local SETTLE = 5              -- seconds after a click before the signal is read again
local MODES = { input = 0, farm = 1, output = 2 }
local HISTORY = 20

local cfg, S
local rstates = {}            -- [robot address] = in-memory state of its runner
local rstate                  -- rstate(addr): that state, made on first use (defined with the runner helpers)
local manualMode = false

local function now() return rt.now() end
local function short(a) return tostring(a):sub(1, 8) end

local function config()
  if not cfg then cfg = require("config").get() end
  return cfg
end

local function load()
  if S then return end
  S = store.get("jobs")
  if type(S) ~= "table" then S = {} store.set("jobs", S) end
  S.nextId = S.nextId or 1
  S.list = S.list or {}
  S.history = S.history or {}
  -- what was running when the main computer stopped goes back in the queue, remembering where it was
  for _, j in ipairs(S.list) do
    if j.status == "running" then j.status = "queued" j.resumed = true end
  end
end

local function save() store.set("jobs", S) end

function jobs.init(c)
  cfg = c
  load()
  rt.on("config_reloaded", function() cfg = require("config").get() end)
  -- the Setup page's drive mode: the robot is the player's until they leave it; its moves update where it stands
  rt.on("robot_drive", function(_, addr, on) rstate(addr).driving = on or nil end)
  rt.on("robot_moved", function(_, addr, pos)
    local rs = rstate(addr)
    if type(pos) == "table" and pos.x then
      rs.pos, rs.at = { x = pos.x, y = pos.y, z = pos.z }, nil
      rs.claim = nav.key(nav.cell(pos))
    end
  end)
end

local function farmCfg(name)
  for _, f in ipairs(config().farms or {}) do if f.name == name then return f end end
end

local function registeredRobots()
  return (config().robots) or {}
end

-- ---------- step lists ----------
local function modeDelta(from, to)
  if MODES[from] == nil or MODES[to] == nil then return 1 end
  return (MODES[to] - MODES[from]) % 3
end

local function buildSteps(job)
  local steps = {}
  local function add(s) steps[#steps + 1] = s return #steps end
  if job.kind == "click" then
    local n = modeDelta(job.from, job.to)
    if n > 0 then
      local spot = "click:" .. job.farm
      add({ "tools", need = job.kick and { "screwdriver", "mallet" } or { "screwdriver" } })
      add({ "goto", spot = spot })
      add({ "click", tool = "screwdriver", spot = spot, n = n })
      -- wake the farm (see farms.requestClicks): soft mallet off, then on; switching on makes GregTech check
      if job.kick then add({ "click", tool = "mallet", spot = spot, n = 2 }) end
    end
  elseif job.kind == "restart" then
    local spot = "click:" .. job.farm
    -- already on again (switched on by someone else): a toggling mallet would switch it off, so stop here, before
    -- even fetching a mallet
    add({ "check", name = "farmOn", farm = job.farm, skip = 4 })
    add({ "tools", need = { "mallet" } })
    add({ "goto", spot = spot })
    add({ "click", tool = "mallet", spot = spot })
    add({ "check", name = "farmOn", farm = job.farm, wait = SETTLE, failAlert = true })
  elseif job.kind == "maint" then
    local spot = "maint:" .. job.group
    add({ "tools", need = { "tape", "mallet" } })
    add({ "getToolbox" })
    add({ "goto", spot = spot })
    local boxClick = add({ "click", tool = "toolbox", spot = spot })
    add({ "check", name = "maintClear", wait = SETTLE, skip = 4 })
    -- a shared hatch gives each fix to one controller: when both farms needed the same tool, a second toolbox
    -- click fixes the other one. Tape (and its alert) only if that still leaves the signal on.
    add({ "click", tool = "toolbox", spot = spot })
    add({ "check", name = "maintClear", wait = SETTLE, skip = 2 })
    add({ "click", tool = "tape", spot = spot })
    add({ "check", name = "maintClear", wait = SETTLE })
    local g = (config().maintGroups or {})[job.group] or {}
    for _, f in ipairs(g.farms or {}) do
      add({ "check", name = "farmOn", farm = f, skip = 3 })
      add({ "goto", spot = "click:" .. f })
      add({ "click", tool = "mallet", spot = "click:" .. f })
      add({ "check", name = "farmOn", farm = f, wait = SETTLE, failAlert = true })
    end
    -- a shared hatch hands each fix to whichever controller ticks first: go again while the signal stays on
    add({ "check", name = "maintClear", wait = 2, failAlert = true, redoTo = boxClick, maxRedo = 2 })
    add({ "returnToolbox", unlessQueued = true })
  elseif job.kind == "charge" then
    add({ "goto", spot = "charger" })
    add({ "charge" })
  elseif job.kind == "park" then
    add({ "goto", spot = "base" })
  elseif job.kind == "fetch" then
    add({ "goto", spot = "supply" })
    add({ "fetch", item = job.item })
  end
  return steps
end

local function describe(job)
  if job.kind == "click" then
    return string.format("%s: switch %s -> %s", job.farm, tostring(job.from or "?"), tostring(job.to or "?"))
  elseif job.kind == "restart" then return job.farm .. ": switch on with a soft mallet"
  elseif job.kind == "maint" then return "maintenance " .. tostring(job.group)
  elseif job.kind == "charge" then return "charge"
  elseif job.kind == "fetch" then return "fetch " .. tostring(job.item) end
  return job.kind
end

-- ---------- queue ----------
local function active(j) return j.status ~= "done" and j.status ~= "failed" and j.status ~= "cancelled" end

local function firstGoto(job)
  for i = job.step or 1, #job.steps do if job.steps[i][1] == "goto" then return job.steps[i].spot end end
end

local function lastGoto(job)
  for i = #job.steps, 1, -1 do if job.steps[i][1] == "goto" then return job.steps[i].spot end end
end

local function spotDist(a, b)
  local sa, sb = a and nav.spot(a), b and nav.spot(b)
  if not sa or not sb then return 10 end
  return nav.estimate(sa, sb)
end

local function finish(job, ok, err, status)
  job.status = status or (ok and "done" or "failed")
  job.err = err
  job.finished = now()
  for i, j in ipairs(S.list) do if j == job then table.remove(S.list, i) break end end
  table.insert(S.history, 1, { id = job.id, kind = job.kind, farm = job.farm, group = job.group, status = job.status,
                               err = err, text = describe(job), finished = job.finished })
  while #S.history > HISTORY do table.remove(S.history) end
  save()
  if job.kind == "click" then
    local ok2, farms = pcall(require, "farms")
    if ok2 and farms.onClickDone then
      local ok3, e = pcall(farms.onClickDone, job.farm, job.id, ok)
      if not ok3 then log.error("jobs: farms.onClickDone: %s", tostring(e)) end
    end
  end
  if not ok then log.warn("job %d (%s) failed: %s", job.id, describe(job), tostring(err)) end
  rt.emit("job_changed", job.id)
end

local function sorted()
  local l = {}
  for _, j in ipairs(S.list) do l[#l + 1] = j end
  table.sort(l, function(a, b)
    if a.priority ~= b.priority then return a.priority > b.priority end
    return a.id < b.id
  end)
  return l
end

-- spec: { kind, farm, group, from, to, priority, item, robot, visit }
function jobs.request(spec)
  load()
  local kind = spec.kind
  if kind ~= "click" and kind ~= "maint" and kind ~= "restart" and kind ~= "charge" and kind ~= "fetch" and kind ~= "park" then
    return nil, "unknown job kind " .. tostring(kind)
  end
  if (kind == "click" or kind == "restart") and not farmCfg(spec.farm) then return nil, "unknown farm " .. tostring(spec.farm) end
  if kind == "maint" and not (config().maintGroups or {})[spec.group] then return nil, "unknown group " .. tostring(spec.group) end
  local prio = math.min(tonumber(spec.priority) or 0, MAINT_PRIO)
  for _, j in ipairs(S.list) do
    if active(j) and j.kind == kind then
      if kind == "maint" and j.group == spec.group then return j.id end
      if kind == "restart" and j.farm == spec.farm then return j.id end
      if (kind == "charge" or kind == "park") and j.robot == spec.robot and j.robot then
        if j.status == "queued" and prio > j.priority then j.priority = prio save() end
        return j.id
      end
      if kind == "click" and j.farm == spec.farm and j.from == spec.from and j.to == spec.to then return j.id end
    end
  end
  local job = { id = S.nextId, kind = kind, farm = spec.farm, group = spec.group, from = spec.from, to = spec.to,
                item = spec.item, priority = prio, status = "queued", created = now(), step = 1, robot = spec.robot,
                kick = spec.kick, state = {} }
  S.nextId = S.nextId + 1
  job.steps = buildSteps(job)
  job.visit = spec.visit or firstGoto(job) or ("job" .. job.id)
  S.list[#S.list + 1] = job
  save()
  rt.emit("job_changed", job.id)
  if #job.steps == 0 then
    -- nothing to do (a click from the mode the farm is already in): answer after the caller has the id
    rt.after(0.1, function() if active(job) then finish(job, true) end end)
  end
  return job.id
end

function jobs.list()
  load()
  local out = {}
  for _, j in ipairs(sorted()) do
    local c = util.deepcopy(j)
    c.text, c.nsteps = describe(j), #j.steps
    out[#out + 1] = c
  end
  return out
end

function jobs.history() load() return util.deepcopy(S.history) end

function jobs.get(id)
  load()
  for _, j in ipairs(S.list) do
    if j.id == id then local c = util.deepcopy(j) c.text, c.nsteps = describe(j), #j.steps return c end
  end
end

function jobs.cancel(id)
  load()
  for _, j in ipairs(S.list) do
    if j.id == id then
      if j.status == "running" then
        j.cancel = true
        if j.robot then robots.abort(j.robot) end
      else
        finish(j, false, "cancelled", "cancelled")
      end
      return true
    end
  end
  return false
end

-- reset.soft: cancel every job of these kinds ({ click = true, ... }); a robot running one stops
function jobs.cancelKinds(kinds)
  load()
  local ids = {}
  for _, j in ipairs(S.list) do if kinds[j.kind] and active(j) then ids[#ids + 1] = j.id end end
  for _, id in ipairs(ids) do jobs.cancel(id) end
  return #ids
end

-- ---------- manual mode (no robots configured) ----------
function jobs.manualPrompts()
  load()
  local out = {}
  -- by hand only when no robot can do it: none registered, or none online (a robot that comes back takes over)
  for _, a in ipairs(registeredRobots()) do
    local r = robots.get(a)
    if r and r.online then return out end
  end
  -- a farm going two modes on (input -> output to unload) has one click job per step: say which step this is
  local chain = {}
  for _, j in ipairs(S.list) do
    if j.kind == "click" and active(j) then
      chain[j.farm] = chain[j.farm] or {}
      table.insert(chain[j.farm], j)
    end
  end
  for _, l in pairs(chain) do table.sort(l, function(a, b) return a.id < b.id end) end
  for _, j in ipairs(sorted()) do
    if (j.kind == "click" or j.kind == "restart") and active(j) and j.status ~= "running" then
      local f = farmCfg(j.farm)
      local text
      if j.kind == "click" then
        text = string.format("%s: switch the farm from %s to %s with a screwdriver (right-click the controller front), %d click(s)",
          j.farm, tostring(j.from or "?"), tostring(j.to or "?"), modeDelta(j.from, j.to))
        local l = chain[j.farm]
        if l and #l > 1 then
          local idx = 1
          for i, x in ipairs(l) do if x == j then idx = i end end
          text = text .. string.format("; step %d of %d, on the way to %s mode", idx, #l, tostring(l[#l].to))
        end
        -- the farm does not start by itself after this change (farms.requestClicks): its GUI wakes it
        if j.kick then text = text .. ", then open and close its GUI so it starts" end
      else
        text = j.farm .. ": the farm switched itself off; right-click the controller with a soft mallet"
      end
      out[#out + 1] = { id = j.id, farm = j.farm, kind = j.kind, from = j.from, to = j.to, text = text, spot = f and f.click }
    end
  end
  return out
end

function jobs.confirmManual(id)
  load()
  for _, j in ipairs(S.list) do
    -- never one a robot is doing right now: that click would happen twice
    if j.id == id and (j.kind == "click" or j.kind == "restart") and j.status ~= "running" then finish(j, true) return true end
  end
  return false
end

local function maintState()
  local ok, m = pcall(function() return require("maint").state() end)
  if ok and type(m) == "table" then return { groups = m.groups or {}, off = m.off or {} } end
  return { groups = {}, off = {} }
end

local function manualTick()
  local ms = maintState()
  for _, j in ipairs(sorted()) do
    if j.kind == "maint" then
      j.status = "manual"
      if ms.groups[j.group] then
        log.alert("maint:" .. j.group, "warn", "Maintenance group " .. j.group .. " needs fixing by hand (no robots configured)")
      else
        log.clear("maint:" .. j.group)
        finish(j, true)
      end
    elseif j.kind == "restart" then
      j.status = "manual"
      if ms.off[j.farm] == false then finish(j, true) end
    elseif j.kind == "click" then
      j.status = "manual"
    elseif j.kind == "charge" or j.kind == "fetch" then
      finish(j, false, "no robots")
    end
  end
end

-- ---------- items on the robot ----------
local function kindOf(e)
  if not e then return nil end
  local l = tostring(e.label or ""):lower()
  if l:find("toolbox", 1, true) or tostring(e.name):find("Toolbox", 1, true) then return "toolbox" end
  if l:find("duct tape", 1, true) then return "tape" end
  if l:find("screwdriver", 1, true) then return "screwdriver" end
  if l:find("mallet", 1, true) or l:find("soft hammer", 1, true) then return "mallet" end
end

local TOOLS = { "wrench", "screwdriver", "softMallet", "hardHammer", "crowbar", "solderingIron" }
local TOOLNAMES = { wrench = "wrench", screwdriver = "screwdriver", softMallet = "soft mallet", hardHammer = "hard hammer",
                    crowbar = "crowbar", solderingIron = "soldering iron" }
local FIX_COST = 11000        -- a full toolbox click costs about 10,300 EU

-- what a toolbox lacks for a full fix: list of texts, and whether its battery is too low for one
local function toolboxLacks(sum)
  local out = {}
  if not sum or not sum.tools then return { "contents unreadable" }, false end
  for _, t in ipairs(TOOLS) do
    local e = sum.tools[t]
    if not e then out[#out + 1] = "no " .. TOOLNAMES[t]
    elseif not e.electric and e.max and e.max - (e.wear or 0) < 200 then out[#out + 1] = TOOLNAMES[t] .. " nearly worn out" end
  end
  if (sum.solder or 0) < 1 then out[#out + 1] = "no solder" end
  return out, (sum.battery or 0) < FIX_COST
end

rstate = function(addr)
  local rs = rstates[addr]
  if not rs then rs = { addr = addr } rstates[addr] = rs end
  return rs
end

-- every command jobs sends waits while the player drives the robot on the Setup page
local function call(rs, op, args, timeout)
  while rs.driving do rt.sleep(1) end
  local ok, res, err = robots.call(rs.addr, op, args, timeout)
  if err == "rebooted" then rs.pos, rs.at, rs.handOk = nil, nil, false end
  return ok, res, err
end

local function robotCell(rs)
  if rs.pos then return rs.pos end
  local ok, res = call(rs, "status", {}, 10)
  if ok and res.pos then rs.pos = res.pos rs.facing = res.facing return rs.pos end
end

local function inventory(rs, hand)
  local ok, res, err = call(rs, "inv", { hand = hand }, 20)
  if not ok then return nil, err or "inv failed" end
  return res
end

local function findKind(inv, kind)
  for _, e in ipairs(inv) do if kindOf(e) == kind then return e end end
end

local function freeSlot(inv, used)
  local size = inv.size or 16
  local taken = used or {}
  for _, e in ipairs(inv) do taken[e.slot] = true end
  for s = 1, size do if not taken[s] then return s, taken end end
end

-- ---------- movement and traffic ----------
-- To OpenComputers a robot is a block: a move into another robot fails as "solid", like a wall. So every robot claims
-- the cell it is heading to, routes go around the cells other robots stand on, fly through or claimed, and a move
-- that fails next to another robot means "wait and plan again", never "mark a wall". A spot another robot holds is
-- waited for; a robot that is idle, only waiting itself, or sitting on a charger by choice steps aside when asked.
-- "charger" and "base" are pools: charger, charger2, charger3 ... and base, base2 ... (any free one will do).
local POOLS = { charger = true, base = true }

local function cellOf(rs)
  if rs.pos then return nav.cell(rs.pos) end
  local r = robots.get(rs.addr)
  return r and type(r.pos) == "table" and r.pos.x and nav.cell(r.pos) or nil
end

local function others(rs)
  local out = {}
  for _, a in ipairs(registeredRobots()) do if a ~= rs.addr then out[#out + 1] = rstate(a) end end
  return out
end

local function online(o) local r = robots.get(o.addr) return r and r.online end

-- cells to route around: where the other robots stand, the paths they are flying, the cells they claimed
local function avoidSet(rs)
  local set = {}
  for _, o in ipairs(others(rs)) do
    local c = cellOf(o)
    if c then set[nav.key(c)] = true end
    local r = robots.get(o.addr)
    if r and type(r.pos) == "table" and r.pos.x then set[nav.key(nav.cell(r.pos))] = true end
    for _, s in ipairs(o.flight or {}) do set[nav.key(s)] = true end
    if o.claim and online(o) then set[o.claim] = true end
  end
  return set
end

-- the other robot that has cell c: stands on it, or (while online) is on its way there
local function holder(rs, c)
  local k = nav.key(c)
  for _, o in ipairs(others(rs)) do
    local oc = cellOf(o)
    if (oc and nav.key(oc) == k) or (o.claim == k and online(o)) then return o end
  end
end

-- a move into c failed: "at" when another robot stands in c, is flying through it or heading there; "near" when
-- one is next to it (its reported position may lag a move); nil when no robot can explain it
local function robotAt(rs, c)
  local k, near = nav.key(c), nil
  for _, o in ipairs(others(rs)) do
    local oc = cellOf(o)
    if (oc and nav.key(oc) == k) or o.claim == k then return "at" end
    for _, s in ipairs(o.flight or {}) do if nav.same(s, c) then return "at" end end
    local r = robots.get(o.addr)
    local sc = r and type(r.pos) == "table" and r.pos.x and nav.cell(r.pos)
    if sc and nav.key(sc) == k then return "at" end
    if (oc and nav.estimate(oc, c) <= 1) or (sc and nav.estimate(sc, c) <= 1) then near = "near" end
  end
  return near
end

local function idleJob(j) return j and (j.kind == "charge" or j.kind == "park") and j.priority < 1 end

-- may robot o be asked to leave its cell for a job of priority prio? A robot on a charge job keeps its cell until it
-- is charged (the Charger is first come, first served).
local function yieldable(o, prio)
  if o.driving then return false end                      -- the player is driving it
  if o.waiting then return true end                       -- standing still, waiting for a spot itself
  if not o.cur then return true end                       -- idle
  return o.cur.kind == "park" and o.cur.priority < 1 and prio > o.cur.priority
end


-- the spot name to go to for spotName: itself, or for a pool the cell this robot stands on, else the free one nearest
-- (ties: the lower number). Second value true: every cell of the pool is taken.
local function pickCell(rs, spotName)
  if not POOLS[spotName] then return spotName, false end
  local cells = nav.cells(spotName)
  if #cells == 0 then return nil end
  local here = cellOf(rs)
  for _, n in ipairs(cells) do if here and nav.same(here, nav.spot(n)) then return n, false end end
  local best, bd
  for _, n in ipairs(cells) do
    local s = nav.spot(n)
    if not holder(rs, s) then
      local d = here and nav.estimate(here, s) or 0
      if not bd or d < bd then best, bd = n, d end
    end
  end
  if best then return best, false end
  return cells[1], true
end

-- is the robot on a cell of this pool (or on this spot)?
local function onSpot(rs, spotName)
  local here = rs.pos and nav.cell(rs.pos)
  if not here then return false end
  for _, n in ipairs(POOLS[spotName] and nav.cells(spotName) or { spotName }) do
    local s = nav.spot(n)
    if s and nav.same(here, s) then return true end
  end
  return false
end

local function freeIn(rs, pool)
  local _, taken = pickCell(rs, pool)
  return nav.spot(pool) ~= nil and not taken
end

local gotoSpot

-- robots waiting for a charge cell, in the order they asked: a free cell goes to the first of them
local chargeQueue = {}

local function unqueue(addr)
  for i = #chargeQueue, 1, -1 do if chargeQueue[i] == addr then table.remove(chargeQueue, i) end end
end

-- free charge cells, as this robot sees them, and how many robots still waiting asked before it
local function chargeTurn(rs)
  local free = 0
  for _, n in ipairs(nav.cells("charger")) do if not holder(rs, nav.spot(n)) then free = free + 1 end end
  local ahead = 0
  for _, a in ipairs(chargeQueue) do
    if a == rs.addr then break end
    local o = rstates[a]
    if o and o.waiting == "charger" and online(o) then ahead = ahead + 1 end
  end
  return ahead < free
end

-- a queued job of this robot that outranks prio (an idle robot's wait for a cell gives way to real work)
local function higherQueued(rs, prio)
  for _, j in ipairs(S.list) do
    if j.robot == rs.addr and j.status == "queued" and j ~= rs.cur and (not j.notBefore or j.notBefore <= now())
       and j.priority > prio then return true end
  end
  return false
end

-- leave this cell for another robot (or the Charger once charged): a free park cell when park, else a free neighbour
-- that is no spot
local function stepAside(rs, park, why)
  log.info("jobs: robot %s %s", short(rs.addr), why or ("steps aside for robot " .. short(rs.yieldReq and rs.yieldReq.by or "?")))
  rs.yieldReq = nil
  if park and freeIn(rs, "base") and not onSpot(rs, "base") then
    local ok = gotoSpot(rs, "base", { nowait = true })
    if ok == true then return true end
  end
  local here = robotCell(rs)
  if not here then return false end
  local avoid = avoidSet(rs)
  for _, d in ipairs({ { 0, 1, 0 }, { 1, 0, 0 }, { -1, 0, 0 }, { 0, 0, 1 }, { 0, 0, -1 }, { 0, -1, 0 } }) do
    local c = { x = here.x + d[1], y = here.y + d[2], z = here.z + d[3] }
    if not avoid[nav.key(c)] and not nav.isBlocked(c) and not nav.isSpotCell(c) then
      rs.claim = nav.key(c)
      local ok, res = call(rs, "path", { steps = { c } }, 15)
      if ok then rs.pos = res.pos or c rs.at = nil return true end
      if res and res.pos then rs.pos = res.pos end
    end
  end
  rs.claim = here and nav.key(here) or nil
  return false
end

-- fly to a named spot (or a cell of a pool) and face its direction.
-- opt.nowait: give up with false, "taken" instead of waiting when another robot has the spot.
-- Returns true | false, err | "suspend" (only for an idle robot's own trip, when real work came in while it waited).
gotoSpot = function(rs, spotName, opt)
  opt = opt or {}
  local prio = rs.cur and rs.cur.priority or 0
  local t0 = now()
  local name, spot
  -- the Charger is first come, first served: join its queue unless already on a charge cell
  local queued = spotName == "charger" and not onSpot(rs, "charger")
  if queued then unqueue(rs.addr) chargeQueue[#chargeQueue + 1] = rs.addr end
  local function leave(...) rs.waiting = nil unqueue(rs.addr) return ... end
  while true do
    name = pickCell(rs, spotName)
    spot = name and nav.spot(name)
    if not spot then return leave(false, "unknown spot " .. tostring(spotName)) end
    local h = holder(rs, spot)
    local turn = not queued or chargeTurn(rs)
    if not h and turn then break end
    if opt.nowait then return leave(false, "taken") end
    if h and turn and not h.yieldReq and yieldable(h, prio) then h.yieldReq = { by = rs.addr, prio = prio } end
    if not rs.waiting then
      if h then log.info("jobs: robot %s waits for %s (robot %s there)", short(rs.addr), spotName, short(h.addr))
      else log.info("jobs: robot %s waits its turn for the Charger", short(rs.addr)) end
    end
    rs.waiting = spotName
    if rs.yieldReq then stepAside(rs, false) end
    if rs.cur and rs.cur.cancel then return leave(false, "cancelled") end
    if idleJob(rs.cur) and higherQueued(rs, prio) then return leave("suspend") end
    if now() - t0 > WAIT_MAX then
      log.alert("wait:" .. rs.addr, "warn", string.format("Robot %s waited %d minutes for %s%s",
        short(rs.addr), WAIT_MAX // 60, spotName, h and (": robot " .. short(h.addr) .. " is there") or ""))
      return leave(false, "waited too long for " .. spotName)
    end
    rt.sleep(1)
  end
  leave()
  log.clear("wait:" .. rs.addr)
  local target = { x = spot.x, y = spot.y, z = spot.z }
  rs.claim = nav.key(target)
  local replans, bumps, suspect, learned = 0, 0, {}, 0
  local function fail(msg) rs.claim = nil return false, msg end
  while true do
    while rs.driving do rt.sleep(1) end
    local pos = robotCell(rs)
    if not pos then return fail("robot position unknown") end
    nav.markFree(pos)                     -- the robot stands there, so it is no wall
    if nav.same(pos, target) then break end
    local avoid = avoidSet(rs)
    local steps, err = nav.route(pos, target, avoid)
    if not steps and next(avoid) and nav.route(pos, target) then
      steps, err = nil, "robots in the way"     -- only other robots close the way: wait for them to move
    end
    if steps then
      rs.flight = steps
      local ok, res, err2 = call(rs, "path", { steps = steps }, 20 + #steps * 2)
      rs.flight = nil
      if ok then
        rs.pos = res.pos or target
        nav.markFlown(steps)
      elseif err2 == "blocked" and res and res.blocked then
        local why = tostring(res.why or "")
        if res.pos then rs.pos = res.pos end
        -- a robot right there explains a "solid"; one merely next to it explains it once (a wall beside a robot,
        -- such as the Charger, is learned the second time)
        local who = robotAt(rs, res.blocked)
        local bk = nav.key(res.blocked)
        if who == "near" then suspect[bk] = (suspect[bk] or 0) + 1 if suspect[bk] < 2 then who = "at" end end
        local wall = (why:find("solid", 1, true) or why:find("impossible", 1, true)) and who ~= "at"
        if wall and not nav.isSpotCell(res.blocked) then
          -- a wall the map did not know is progress (a new base is learned wall by wall); the same wall again is not
          if nav.isBlocked(res.blocked) then replans = replans + 1 else learned = learned + 1 end
          nav.markBlocked(res.blocked)
        elseif wall then
          replans = replans + 1                 -- a spot's own cell is never a wall: something stands there
          rt.sleep(2)
        else
          bumps = bumps + 1                     -- another robot or a player: wait a moment, plan around it
          rt.sleep(1 + math.random())
        end
      elseif err2 == "not adjacent" or err2 == "position" then
        -- the robot is not where the route began (driven on the Setup page meanwhile): plan again from where it is
        rs.pos = res and type(res.pos) == "table" and res.pos.x and res.pos or nil
        replans = replans + 1
      elseif err2 == "aborted" then
        return fail("aborted")
      elseif err2 == "rebooted" then
        rs.pos = nil
        rt.sleep(5)
      else
        rs.pos = nil
        return fail("move: " .. tostring(err2))
      end
    elseif err == "robots in the way" then
      bumps = bumps + 1
      rt.sleep(2)
    else
      return fail(err)
    end
    if replans > MAX_REPLAN or bumps > MAX_BUMPS or learned > MAX_LEARN then
      log.alert("nav:" .. spotName, "warn", "Robot " .. short(rs.addr) .. " found no way to " .. spotName ..
        (bumps > MAX_BUMPS and " (other robots in the way)" or ""))
      return fail("no route to " .. spotName)
    end
  end
  log.clear("nav:" .. spotName)
  rs.yieldReq = nil
  if spot.face then
    local ok, _, err = call(rs, "face", { dir = spot.face }, 10)
    if not ok then return false, "face: " .. tostring(err) end
  end
  rs.at = spotName
  return true
end

local function ensureAt(rs, spotName, opt)
  if rs.at == spotName and onSpot(rs, spotName) then
    local name = pickCell(rs, spotName)
    local s = name and nav.spot(name)
    if s and rs.pos and nav.same(nav.cell(rs.pos), s) then return true end
  end
  return gotoSpot(rs, spotName, opt)
end

-- ---------- tools ----------
local function fetchFromSupply(rs, items)
  local ok, err = gotoSpot(rs, "supply")
  if not ok then return false, err end
  local inv, e1 = inventory(rs, false)
  if not inv then return false, e1 end
  local ok2, scan, e2 = call(rs, "scan", { side = "front" }, 20)
  if not ok2 then return false, "scan supply: " .. tostring(e2) end
  local used = {}
  for _, item in ipairs(items) do
    local from
    for slot, s in pairs(scan.stacks) do
      if kindOf(s) == item and (not from or slot < from) then from = slot end
    end
    if not from then
      log.alert("supply:" .. item, "warn", "The supply chest has no " .. item)
      return false, "supply chest has no " .. item
    end
    local free
    free, used = freeSlot(inv, used)
    if not free then return false, "robot inventory full" end
    used[free] = true
    local ok3, r, e3 = call(rs, "take", { side = "front", slot = from, n = item == "tape" and 2 or 1, into = free }, 15)
    if not ok3 or r.moved < 1 then return false, "take " .. item .. ": " .. tostring(e3 or "nothing moved") end
    if item == "screwdriver" then
      local ok4, _, e4 = call(rs, "equip", { slot = free }, 10)
      if not ok4 then return false, "equip: " .. tostring(e4) end
    end
    log.clear("supply:" .. item)
    rs.at = nil
  end
  return true
end

-- the robot must carry these; the screwdriver lives in the tool slot
local function ensureTools(rs, need)
  local inv, err = inventory(rs, true)
  if not inv then return false, err end
  local missing = {}
  for _, tool in ipairs(need) do
    if tool == "screwdriver" then
      if not (inv.hand and kindOf(inv.hand) == "screwdriver") then
        local e = findKind(inv, "screwdriver")
        if e then
          local ok, _, e2 = call(rs, "equip", { slot = e.slot }, 10)
          if not ok then return false, "equip: " .. tostring(e2) end
        else
          missing[#missing + 1] = tool
        end
      end
    elseif not findKind(inv, tool) then
      missing[#missing + 1] = tool
    end
  end
  rs.handOk = true
  if #missing == 0 then return true end
  return fetchFromSupply(rs, missing)
end

local function getToolbox(rs, job)
  local inv, err = inventory(rs, false)
  if not inv then return false, err end
  if findKind(inv, "toolbox") then return true end
  local ok, e1 = gotoSpot(rs, "toolboxCharger")
  if not ok then return false, e1 end
  local ok2, scan, e2 = call(rs, "scan", { side = "front" }, 20)
  if not ok2 then return false, "scan toolbox charger: " .. tostring(e2) end
  local best, bestScore
  for slot, s in pairs(scan.stacks) do
    if kindOf(s) == "toolbox" then
      local lacks = toolboxLacks(s.toolbox)
      local frac = (s.maxCharge and s.maxCharge > 0) and (s.charge or 0) / s.maxCharge or 0
      local score = (#lacks == 0 and 1000 or 0) + frac * 100 - #lacks * 10
      if not bestScore or score > bestScore then best, bestScore = slot, score end
    end
  end
  if not best then
    job.state.boxSince = job.state.boxSince or now()
    if now() - job.state.boxSince < TOOLBOX_WAIT then
      log.alert("toolbox:none", "warn", "No toolbox in the charger: maintenance waits for one to come back")
      job.notBefore = now() + 30
      return "wait"
    end
    job.state.noToolbox = true
    return true
  end
  log.clear("toolbox:none")
  local free = freeSlot(inv)
  if not free then return false, "robot inventory full" end
  local ok3, r, e3 = call(rs, "take", { side = "front", slot = best, n = 1, into = free }, 15)
  if not ok3 or r.moved < 1 then return false, "take toolbox: " .. tostring(e3 or "nothing moved") end
  return true
end

local function maintQueuedElsewhere(job)
  for _, j in ipairs(S.list) do
    if j ~= job and j.kind == "maint" and j.status == "queued" then return true end
  end
  return false
end

local function returnToolbox(rs, job, step)
  local inv, err = inventory(rs, false)
  if not inv then return false, err end
  local box = findKind(inv, "toolbox")
  if not box then return true end
  if step.unlessQueued and maintQueuedElsewhere(job) then return true end
  local lacks, lowBattery = toolboxLacks(box.toolbox)
  local target = "toolboxCharger"
  if #lacks > 0 and nav.spot("refill") then target = "refill" end
  local ok, e1 = gotoSpot(rs, target)
  if not ok then return false, e1 end
  local ok2, r, e2 = call(rs, "put", { side = "front", from = box.slot, n = 1 }, 15)
  if not ok2 or r.moved < 1 then
    log.alert("toolbox:full", "warn", "Could not put the toolbox back (" .. target .. " full?)")
    return false, "put toolbox: " .. tostring(e2 or "nothing moved")
  end
  log.clear("toolbox:full")
  if #lacks > 0 then
    log.alert("toolbox:lacks", "warn", "A toolbox went to " .. target .. ": " .. table.concat(lacks, ", "))
  else
    log.clear("toolbox:lacks")
  end
  if lowBattery then log.alert("toolbox:battery", "warn", "A toolbox battery is low") else log.clear("toolbox:battery") end
  return true
end

-- what happened to a click that was cut off by a restart: "done" | "repeat" | "uncertain"
local function inflightPolicy(tool, state)
  if state == "finished" then return "done" end
  if state == "started" or state == "unknown" then
    if tool == "screwdriver" then return "uncertain" end     -- a mode click twice would skip a mode: let farms re-check
    if tool == "mallet" then return "repeat" end              -- it only ever switches on
    return "done"                                             -- toolbox, tape: the check step after it decides
  end
  return "repeat"
end

local function waitOnline(rs, secs)
  local t0 = now()
  while now() - t0 < secs do
    local r = robots.get(rs.addr)
    if r and r.online then return true end
    rt.sleep(1)
  end
  return false
end

local function doClick(rs, job, step)
  local tool = step.tool
  if tool == "toolbox" and job.state.noToolbox then return true end    -- waited long enough: tape alone
  if tool == "screwdriver" and not rs.handOk then
    local okt, et = ensureTools(rs, { "screwdriver" })
    if not okt then return false, et end
  end
  local ok, err = ensureAt(rs, step.spot)
  if not ok then return false, err end
  local n = step.n or 1
  local first = (job.state.clicked or 0) + 1
  -- a click cut off by a restart (of the robot or of this computer): the verdict was taken from the journal before
  -- anything else was sent (runJob), so it is not about a later command
  if job.inflight and job.inflight.step == job.step then
    local policy = job.inflight.policy or "repeat"
    job.inflight = nil
    if policy == "done" then first = first + 1
    elseif policy == "uncertain" then return false, "click interrupted by a restart: result uncertain" end
  end
  local replaced = false
  local i = first
  local slot                -- the tool's slot: the inventory is read once per step (again after a new tool)
  while i <= n do
    if tool == "screwdriver" then
      local ok2, st = call(rs, "status", {}, 10)
      local why = ok2 and st.tool and st.tool.why
      if ok2 and st.tool and st.tool.durability == nil and tostring(why):find("no tool", 1, true) then
        if replaced then return false, "no screwdriver" end
        local okf, ef = fetchFromSupply(rs, { "screwdriver" })
        if not okf then return false, ef end
        replaced = true
        local okg, eg = ensureAt(rs, step.spot)
        if not okg then return false, eg end
      end
    elseif not slot then
      local inv, e = inventory(rs, false)
      if not inv then return false, e end
      local item = findKind(inv, tool)
      if not item then return false, "robot has no " .. tool end
      slot = item.slot
      if tool == "toolbox" then job.state.lacks = toolboxLacks(item.toolbox) job.state.lowBattery = select(2, toolboxLacks(item.toolbox)) end
    end
    job.inflight = { step = job.step, i = i }
    save()
    -- the remaining clicks of a step go in one command (the robot spaces them a quarter second apart): a mallet kick
    -- is off and on again at once, not two round trips with an inventory read each
    local times = tool == "screwdriver" and 1 or (n - i + 1)
    local okc, res, errc = call(rs, "use", { slot = slot, face = "front", sneak = false, times = times }, 25)
    if errc == "rebooted" then
      local policy = inflightPolicy(tool, res.finished and "finished" or "started")
      waitOnline(rs, 60)
      job.inflight = nil
      if policy == "uncertain" then return false, "click interrupted by a robot restart: result uncertain" end
      if policy == "done" then okc, res = true, { used = true } else okc = nil end
    else
      job.inflight = nil
    end
    if okc and res and res.used then
      local took = math.max(1, math.min(tonumber(res.count) or 1, times))   -- an older robot program clicks once
      i = i + took
      job.state.clicked = i - 1
      if i <= n then rt.sleep(0.25) end
    elseif okc == nil and errc == "rebooted" then
      rs.handOk, slot = false, nil   -- retry the same click once the robot is back
    else
      if (tool == "screwdriver" or tool == "mallet") and not replaced then
        -- the click failed: the tool is probably gone or worn out; get a new one and try again
        local okf, ef = fetchFromSupply(rs, { tool })
        if not okf then return false, ef end
        replaced, slot = true, nil
        local okg, eg = ensureAt(rs, step.spot)
        if not okg then return false, eg end
      else
        return false, string.format("%s click on %s failed: %s", tool, step.spot, tostring(errc or (res and res.how)))
      end
    end
  end
  job.state.clicked = nil
  if tool == "tape" then
    local lacks = job.state.lacks or {}
    local why = #lacks > 0 and table.concat(lacks, ", ") or "nothing missing, but the toolbox click did not clear it"
    if job.state.lowBattery then why = why .. "; toolbox battery low" end
    if job.state.noToolbox then why = "no toolbox was available" end
    log.alert("tape:" .. tostring(job.group), "warn",
      "Duct tape was used on maintenance group " .. tostring(job.group) .. ": " .. why)
  end
  return true
end

local function doCheck(rs, job, step, i)
  if step.wait then rt.sleep(step.wait) end
  local ms = maintState()
  local cond
  if step.name == "maintClear" then cond = not ms.groups[job.group]
  elseif step.name == "farmOn" then cond = not ms.off[step.farm] end
  if cond then
    if step.name == "maintClear" and job.group then log.clear("maint:" .. job.group) end
    if step.name == "farmOn" then log.clear("restart:" .. step.farm) end
    if step.skip then return true, nil, i + 1 + step.skip end
    return true
  end
  if step.redoTo and (job.state.redo or 0) < (step.maxRedo or 1) then
    job.state.redo = (job.state.redo or 0) + 1
    return true, nil, step.redoTo
  end
  if step.failAlert then
    if step.name == "maintClear" then
      log.alert("maint:" .. tostring(job.group), "error",
        "Maintenance group " .. tostring(job.group) .. " still needs maintenance after the toolbox and duct tape")
    else
      log.alert("restart:" .. tostring(step.farm), "error", "Farm " .. tostring(step.farm) .. " is still switched off after a soft mallet click")
    end
    return false, "still " .. (step.name == "maintClear" and "needs maintenance" or "switched off")
  end
  return true
end

local function energyFrac(rs)
  local r = robots.get(rs.addr)
  if not r or not r.maxEnergy or r.maxEnergy <= 0 then return 1 end
  return (r.energy or 0) / r.maxEnergy
end

local function bestQueuedPriority(rs, below)
  local hp
  for _, j in ipairs(S.list) do
    if j.robot == rs.addr and j.status == "queued" and (not j.notBefore or j.notBefore <= now()) then
      if not hp or j.priority > hp then hp = j.priority end
    end
  end
  return hp
end

local function doCharge(rs, job)
  local okAt, eAt = ensureAt(rs, "charger")
  if okAt == "suspend" then return "suspend" end
  if not okAt then return false, eAt end
  local t0 = now()
  while true do
    local ok, st = call(rs, "status", {}, 10)
    local frac = (ok and st.maxEnergy and st.maxEnergy > 0) and st.energy / st.maxEnergy or energyFrac(rs)
    if frac >= CHARGE_DONE then
      log.clear("charger:" .. rs.addr)
      -- charged: free the cell for the next robot, unless work is waiting (the robot leaves for it anyway)
      if not bestQueuedPriority(rs) then stepAside(rs, true, "is charged and leaves the Charger") end
      return true
    end
    if now() - t0 > CHARGE_TIMEOUT then
      log.alert("charger:" .. rs.addr, "warn", "Robot " .. short(rs.addr) .. " is not charging: is the Charger powered, and switched to charge without redstone (right-click it once with a screwdriver)?")
      return false, "charger timeout"
    end
    -- maintenance may cut a long charge short once the robot has enough to work
    local hp = bestQueuedPriority(rs)
    if hp and hp >= MAINT_PRIO and frac >= CRIT_ENERGY and job.priority < MAINT_PRIO then return "suspend" end
    if job.priority < 1 and hp and hp > job.priority then return "suspend" end
    rt.sleep(5)
  end
end

local function execStep(rs, job, step, i)
  local op = step[1]
  if op == "goto" then
    -- a park trip does not wait for a taken cell: it just does not happen
    local ok, err = gotoSpot(rs, step.spot, { nowait = job.kind == "park" })
    if err == "taken" then return true, nil, #job.steps + 1 end
    return ok, err
  elseif op == "tools" then
    return ensureTools(rs, step.need)
  elseif op == "click" then
    return doClick(rs, job, step)
  elseif op == "getToolbox" then
    local r, err = getToolbox(rs, job)
    if r == "wait" then return "suspend" end
    return r, err
  elseif op == "returnToolbox" then
    return returnToolbox(rs, job, step)
  elseif op == "fetch" then
    return fetchFromSupply(rs, { step.item })
  elseif op == "charge" then
    return doCharge(rs, job)
  elseif op == "check" then
    return doCheck(rs, job, step, i)
  end
  return false, "unknown step " .. tostring(op)
end

local function shouldPreempt(rs, job)
  local hp = bestQueuedPriority(rs)
  return hp ~= nil and hp > job.priority
end

local function cleanup(rs, job)
  -- a failed maintenance job must not keep a toolbox out of the charger
  if job.kind == "maint" and not maintQueuedElsewhere(job) then
    local ok, err = pcall(returnToolbox, rs, job, {})
    if not ok then log.error("jobs: return toolbox after failure: %s", tostring(err)) end
  end
end

-- a job that was in the middle of a click when something restarted: how did that click end?
local function judgeInflight(rs, job)
  local step = job.steps[job.inflight.step]
  if not step or step[1] ~= "click" or job.inflight.policy then return end
  local state = robots.resolve(rs.addr)
  if state == "unknown" then
    robots.ping(rs.addr)
    rt.sleep(1.5)
    state = robots.resolve(rs.addr)
  end
  if state == "running" then
    waitOnline(rs, 30)
    rt.sleep(2)
    state = robots.resolve(rs.addr)
  end
  job.inflight.policy = inflightPolicy(step.tool, state)
  save()
end

local function runJob(rs, job)
  rs.yieldReq = nil
  job.status, job.robot = "running", rs.addr
  job.started = job.started or now()
  rs.cur = job
  if job.inflight then judgeInflight(rs, job) end
  rt.emit("job_changed", job.id)
  while job.step <= #job.steps do
    if job.cancel then finish(job, false, "cancelled") rs.cur = nil return end
    if shouldPreempt(rs, job) then
      job.status = "queued"
      save()
      rs.cur = nil
      rt.emit("job_changed", job.id)
      return
    end
    local i = job.step
    local ok, err, jump = execStep(rs, job, job.steps[i], i)
    if ok == "suspend" then
      job.status = "queued"
      save()
      rs.cur = nil
      rt.emit("job_changed", job.id)
      return
    end
    if not ok and not job.cancel and tostring(err):match("^unknown spot") then
      -- a spot not saved yet (nav.spot raised "spot:<name>" / the Setup page shows it): wait for it, do not fail
      job.status, job.notBefore = "queued", now() + 30
      save()
      rs.cur = nil
      rt.emit("job_changed", job.id)
      return
    end
    if not ok then
      if job.cancel then err = "cancelled" end
      cleanup(rs, job)
      finish(job, false, err)
      rs.cur = nil
      return
    end
    job.step = jump or (i + 1)
    save()
  end
  finish(job, true)
  rs.lastVisit = job.visit
  rs.cur = nil
end

-- ---------- dispatch ----------
local function robotAvailable(addr)
  local r = robots.get(addr)
  return r and r.online
end

-- estimated seconds until robot addr could finish job: its queue, plus travel from where it will be
local function estimate(addr, job)
  local total, endSpot = 0, nil
  local rs = rstate(addr)
  local here = rs.at
  for _, j in ipairs(S.list) do
    if j.robot == addr and active(j) and j ~= job then
      local first = firstGoto(j)
      total = total + spotDist(endSpot or here, first) + #j.steps * 2
      endSpot = lastGoto(j) or endSpot
    end
  end
  local travel
  if (endSpot or here) and job.visit and (endSpot == firstGoto(job) or (not endSpot and here == firstGoto(job))) then
    travel = 0                      -- already at that spot: chain it
  else
    local fromSpot = endSpot or here
    if fromSpot then travel = spotDist(fromSpot, firstGoto(job))
    else
      local rec = robots.get(addr)
      local sp = firstGoto(job) and nav.spot(firstGoto(job))
      travel = (rec and rec.pos and sp) and nav.estimate(rec.pos, sp) or 20
    end
  end
  if energyFrac(rs) < LOW_ENERGY then total = total + 60 end
  return total + travel + #job.steps * 2
end

local function assign()
  for _, job in ipairs(sorted()) do
    if active(job) and not job.robot then
      local best, bestEst
      for _, addr in ipairs(registeredRobots()) do
        if robotAvailable(addr) then
          local e = estimate(addr, job)
          if not bestEst or e < bestEst then best, bestEst = addr, e end
        end
      end
      if best then
        job.robot = best
        save()
      end
    end
  end
end

-- queued jobs of a robot that stopped answering go back to the pool (not ones that already started)
local function release()
  local t = now()
  for _, job in ipairs(S.list) do
    if job.status == "manual" then job.status = "queued" end
    if job.robot and job.status == "queued" and (job.step or 1) == 1 and not job.inflight then
      local r = robots.get(job.robot)
      local known = false
      for _, a in ipairs(registeredRobots()) do if a == job.robot then known = true end end
      if not known or (r and not r.online and t - (r.lastSeen or 0) > 60 and (r.lastSeen or 0) > 0) then
        job.robot = nil
        save()
      end
    end
  end
end

local function pickJob(rs)
  local best
  for _, j in ipairs(S.list) do
    if j.robot == rs.addr and j.status == "queued" and (not j.notBefore or j.notBefore <= now()) then
      if not best or j.priority > best.priority
        or (j.priority == best.priority and j.visit == rs.lastVisit and best.visit ~= rs.lastVisit)
        or (j.priority == best.priority and ((j.visit == rs.lastVisit) == (best.visit == rs.lastVisit)) and j.id < best.id) then
        best = j
      end
    end
  end
  return best
end


local function farmsClickSoon()
  local ok, farms = pcall(require, "farms")
  if not ok or type(farms) ~= "table" or not farms.clickSoon then return false end
  local ok2, soon = pcall(farms.clickSoon)
  return ok2 and soon == true
end

local function runnerLoop(rs)
  local idleSince, idleStart    -- idleSince restarts every 10 s (the park/charge check); idleStart stays
  while true do
    local known = false
    for _, a in ipairs(registeredRobots()) do if a == rs.addr then known = true end end
    if not known then return end
    local rec = robots.get(rs.addr)
    if rec and rec.helloAt ~= rs.helloAt then
      rs.helloAt = rec.helloAt
      rs.pos, rs.at, rs.handOk, rs.stocked = nil, nil, false, nil
    end
    if not (rec and rec.online) then
      rt.sleep(2)
    elseif rs.driving then
      idleSince, idleStart = nil, nil
      rt.sleep(1)
    else
      local job = pickJob(rs)
      local frac = energyFrac(rs)
      if job and job.kind ~= "charge" and nav.spot("charger") and
         (frac < CRIT_ENERGY or (frac < LOW_ENERGY and job.priority < MAINT_PRIO)) then
        local id = jobs.request({ kind = "charge", robot = rs.addr, priority = frac < CRIT_ENERGY and MAINT_PRIO or CHARGE_PRIO })
        for _, j in ipairs(S.list) do
          if j.id == id then
            j.robot, job = rs.addr, j
            j.priority = math.max(j.priority, frac < CRIT_ENERGY and MAINT_PRIO or CHARGE_PRIO)
          end
        end
      end
      if job then
        idleSince, idleStart = nil, nil
        if job.kind ~= "fetch" then rs.stocked = nil end      -- look at the tools again once this job is done
        local ok, err = pcall(runJob, rs, job)
        if not ok then
          log.error("jobs: job %d crashed: %s", job.id, tostring(err))
          if job.status ~= "done" and job.status ~= "failed" then finish(job, false, "internal error: " .. tostring(err)) end
          rs.cur = nil
        end
      else
        idleSince = idleSince or now()
        idleStart = idleStart or now()
        -- another robot needs this cell
        if rs.yieldReq then stepAside(rs, true) end
        -- carry a screwdriver and a soft mallet at all times, so a mode click and the kick after it (two mallet
        -- clicks, farms.requestClicks) never wait for a trip to the supply chest. Checked once when idle, and again
        -- after every job (a tool may have broken).
        if not rs.stocked and now() - idleSince > 5 and nav.spot("supply") then
          rs.stocked = true
          local inv = inventory(rs, true)
          if inv then
            local hasDriver = (inv.hand and kindOf(inv.hand) == "screwdriver") or findKind(inv, "screwdriver")
            for _, item in ipairs({ hasDriver and "" or "screwdriver", findKind(inv, "mallet") and "" or "mallet" }) do
              if item ~= "" then
                jobs.request({ kind = "fetch", robot = rs.addr, item = item, priority = STOCK_PRIO })
                log.info("jobs: robot %s fetches a %s to carry", short(rs.addr), item)
              end
            end
          else
            rs.stocked = false
          end
        end
        -- idle robots wait on a park cell; below IDLE_CHARGE they queue for the Charger, and once charged they leave
        -- it again (doCharge), so the charge cells stay free for the next robot
        if now() - idleSince > 10 then
          local pos = robotCell(rs)
          local frac = energyFrac(rs)
          if pos and nav.spot("charger") and ((onSpot(rs, "charger") and frac < CHARGE_DONE) or frac < IDLE_CHARGE) then
            jobs.request({ kind = "charge", robot = rs.addr, priority = 0 })
          elseif pos and onSpot(rs, "charger") then
            stepAside(rs, true, "is charged and leaves the Charger")
          elseif pos and nav.spot("base") and not onSpot(rs, "base") and freeIn(rs, "base")
              and not (now() - idleStart < LINGER and farmsClickSoon()) then
            -- a farm that is loading or starting will want its start clicks soon: wait here (up to LINGER) rather
            -- than flying home and straight back
            jobs.request({ kind = "park", robot = rs.addr, priority = 0 })
          end
          idleSince = now()
        end
        rt.sleep(1)
      end
    end
  end
end

local function runner(addr)
  local rs = rstate(addr)
  rs.running = true
  local ok, err = pcall(runnerLoop, rs)
  rs.running = false
  if not ok then log.error("jobs: runner %s stopped: %s", short(addr), tostring(err)) end
end

local noRobotsSince

-- the dispatcher: one task for the queue, one task per robot
function jobs.task()
  load()
  while true do
    local list = registeredRobots()
    manualMode = #list == 0
    if manualMode then
      manualTick()
    else
      release()
      for _, addr in ipairs(list) do
        local rs = rstate(addr)
        if not rs.running then
          rs.running = true
          rt.spawn("robot:" .. short(addr), runner, addr)
        end
      end
      assign()
      local anyOnline = false
      for _, a in ipairs(list) do if robotAvailable(a) then anyOnline = true end end
      if anyOnline then noRobotsSince = nil log.clear("robots:none")
      elseif #S.list > 0 then
        noRobotsSince = noRobotsSince or now()
        if now() - noRobotsSince > 120 then log.alert("robots:none", "warn", "Jobs are waiting and no robot is online") end
      end
    end
    rt.sleep(1)
  end
end

return jobs
