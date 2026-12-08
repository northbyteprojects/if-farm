-- stock_lp: Logistics Pipes backend (facts from the in-game tests, PLAN.md section 15.1 and 15.2).
--
-- Every LP pipe that touches an OpenComputers block is a component "logisticspipe" with one method, getPipe(). It
-- returns a value the machine wraps as a table whose fields are callable methods (call with a dot, no self). A request
-- pipe has getAvailableItems / getItemAmount / makeRequest; every routed pipe has getRouterUUID.
--
-- Listing: getAvailableItems() on any cabled request pipe gives pairs (ItemIdentifier, count). Sending: makeRequest on
-- the farm's own request pipe (its router UUID is cfg.farms[i].inputPipe) delivers into the inventory it touches.
-- getPipeForUUID is not used: it needs an upgrade with no recipe in GTNH.

local lp = {}

local cfg
local pipes = {}            -- component address -> { addr, pipe, uuid, request = bool }
local dirty = true          -- a pipe component came or went since the last scan
local lastScan = -1e9
local preferred             -- address of the request pipe that read last time
local held = {}             -- itemKey -> (identifier, count) pair object from the last poll, for wanted keys only
local wanted = {}           -- itemKey -> time a send last asked for it (kept WANT_FOR seconds)
local WANT_FOR = 120
local hooked = false

local SEED = "cropsnh:genericSeed"

-- A poll keeps nothing but the entries sends have asked for. Every object OC hands back carries a small table per
-- method (about 15 for an identifier): keeping one per seed and sub-soil type (300+ with every crop stocked) held
-- hundreds of KB, and a 2 MB computer ran out. A send for an item the last poll did not keep marks it wanted, asks
-- for a poll at once (event "stock_poll_now") and returns "WAITING"; the farm sends on its next tick.
-- obj.name(...) first (how OC wraps returned objects); obj.name(obj, ...) if that raises.
local function call(obj, name, ...)
  local okIdx, f = pcall(function() return obj[name] end)
  if not okIdx or f == nil then return nil, "no method " .. name end
  local r = table.pack(pcall(f, ...))
  if r[1] then return table.unpack(r, 2, r.n) end
  local r2 = table.pack(pcall(f, obj, ...))
  if r2[1] then return table.unpack(r2, 2, r2.n) end
  return nil, tostring(r[2])
end

local function hasMethod(obj, name)
  local ok, f = pcall(function() return obj[name] end)
  return ok and f ~= nil
end

local function scan()
  local found = {}
  for addr in component.list("logisticspipe") do
    local ok, pipe = pcall(component.invoke, addr, "getPipe")
    if ok and pipe ~= nil then
      local uuid = call(pipe, "getRouterUUID")
      found[addr] = { addr = addr, pipe = pipe, uuid = uuid and tostring(uuid):lower() or nil,
                      request = hasMethod(pipe, "getAvailableItems") }
    else
      log.warn("stock_lp: getPipe failed on %s: %s", addr, tostring(pipe))
    end
  end
  pipes, dirty, lastScan = found, false, rt.now()
end

-- Rescan after a component signal; also now and then when something we need is missing (a pipe can come up late).
local function ensure(force)
  if dirty or (force and rt.now() - lastScan > 20) then scan() end
end

local function farmCfg(name)
  for _, f in ipairs(cfg.farms or {}) do
    if f.name == name then return f end
  end
end

local function pipeForFarm(farm)
  if not farm or not farm.inputPipe then return nil end
  local want = tostring(farm.inputPipe):lower()
  local hit, n = nil, 0
  for _, p in pairs(pipes) do
    if p.uuid == want then return p end
    if p.uuid and p.uuid:sub(1, #want) == want then hit, n = p, n + 1 end   -- a unique start of the UUID is enough
  end
  if n == 1 then return hit end
end

-- crop id from an NBT table as LP gives it ({type=..., value = { crop = {type=..., value="cropsnh:x"} }}); a plain
-- {crop = "cropsnh:x"} works too.
local function cropOf(tag)
  if type(tag) ~= "table" then return nil end
  local v = type(tag.value) == "table" and tag.value or tag
  local c = v.crop
  if type(c) == "table" then c = c.value end
  if type(c) == "string" and c ~= "" then return c end
end

-- nil, err when a call fails (out of memory, say): a key without its crop would count seeds as the wrong item
local function keyOf(it)
  local idName, e1 = call(it, "getIdName")
  if not idName then return nil, e1 end
  idName = tostring(idName)
  local meta, e2 = call(it, "getData")
  if meta == nil and e2 then return nil, e2 end
  local key = idName .. ":" .. tostring(math.tointeger(meta) or meta or 0)
  if idName == SEED then
    local has, e3 = call(it, "hasTagCompound")
    if has == nil and e3 then return nil, e3 end
    if has then
      local tag, e4 = call(it, "getTagCompound")
      if tag == nil and e4 then return nil, e4 end
      local crop = cropOf(tag)
      if crop then key = key .. "#" .. crop end
    end
  end
  return key
end

-- A failed read of one entry: out of memory means the whole list is suspect (an entry skipped would read as none in
-- storage, and the planner would ask for seeds it has), so the poll fails and the last counts stay.
local function fatal(err)
  return tostring(err or ""):find("memory", 1, true) ~= nil
end

function lp.init(c)
  cfg = c
  dirty = true
  preferred = nil
  if not hooked then
    hooked = true
    local function mark(_, _, ctype) if ctype == nil or ctype == "logisticspipe" then dirty = true end end
    rt.on("component_added", mark)
    rt.on("component_removed", mark)
  end
end

-- Reads one request pipe's list: counts by item key, and the pair objects of wanted keys.
-- nil, err when the list cannot be had or a read runs out of memory part way.
local function readList(p)
  local list, err = call(p.pipe, "getAvailableItems")
  if type(list) ~= "table" then return nil, tostring(err or "getAvailableItems returned nothing") end
  local now = rt.now()
  for k, t in pairs(wanted) do if now - t > WANT_FOR then wanted[k] = nil end end
  local counts, kept, seen, skipped, why = {}, {}, 0, 0, nil
  for k, pair in pairs(list) do
    list[k] = nil                            -- let each entry go as soon as it is read
    local it, e1 = call(pair, "getValue1")
    local n, e2 = call(pair, "getValue2")
    local key, e3
    if it and n then key, e3 = keyOf(it) end
    local e = (not it and e1) or (not n and e2) or (not key and e3)
    it = nil
    if key then
      n = math.tointeger(n) or n
      counts[key] = (counts[key] or 0) + n
      if wanted[key] and not kept[key] then kept[key] = pair end
    elseif e and fatal(e) then
      return nil, "reading the item list ran out of memory after " .. seen .. " entries"
    else
      skipped, why = skipped + 1, why or e
    end
    seen = seen + 1
    if seen % 50 == 0 then rt.yield() end
  end
  if skipped > 0 and rt.now() - (lp.lastSkipLog or -1e9) > 300 then
    lp.lastSkipLog = rt.now()
    log.warn("stock_lp: %d of %d entries could not be read (%s)", skipped, seen, tostring(why))
  end
  return counts, nil, kept
end

local function requestPipes()
  local order = {}
  if preferred and pipes[preferred] and pipes[preferred].request then order[1] = pipes[preferred] end
  for addr, p in pairs(pipes) do
    if p.request and addr ~= preferred then order[#order + 1] = p end
  end
  return order
end

function lp.poll()
  ensure(false)
  held = {}                                  -- the new list replaces it; never two lists' objects at once
  local order = requestPipes()
  if #order == 0 then
    ensure(true)
    order = requestPipes()
  end
  if #order == 0 then return nil, "no cabled Logistics Pipes request pipe" end
  local lastErr
  for _, p in ipairs(order) do
    local counts, err, kept = readList(p)
    if counts then
      held, preferred = kept, p.addr
      return counts
    end
    lastErr = err
  end
  dirty = true
  return nil, lastErr
end

-- The identifier object for itemKey from the last poll, or nil, "WAITING ..." after asking for a poll that keeps it.
local function find(itemKey)
  wanted[itemKey] = rt.now()
  local pair = held[itemKey]
  if pair then
    local it, err = call(pair, "getValue1")
    if it then return it end
    held[itemKey] = nil
    return nil, "cannot read the item: " .. tostring(err)
  end
  if rt.now() - (lp.lastAsk or -1e9) > 3 then lp.lastAsk = rt.now() rt.emit("stock_poll_now") end
  return nil, "WAITING for the next stock read to find " .. tostring(itemKey)
end

function lp.send(itemKey, n, farmName)
  ensure(false)
  local farm = farmCfg(farmName)
  if not farm then return nil, "unknown farm " .. tostring(farmName) end
  local p = pipeForFarm(farm)
  if not p then
    ensure(true)
    p = pipeForFarm(farm)
  end
  if not p then return nil, "no cabled request pipe with router UUID " .. tostring(farm.inputPipe) end
  if not hasMethod(p.pipe, "makeRequest") then return nil, "pipe at " .. farmName .. " is not a request pipe" end
  local it, ferr = find(itemKey)
  if not it then return nil, ferr end
  -- a float: Lua 5.3 integers become Java Long and makeRequest only has a Double overload
  local res = table.pack(pcall(p.pipe.makeRequest, it, n * 1.0))
  if not res[1] then return nil, "makeRequest raised: " .. tostring(res[2]) end
  if res[2] == "DONE" then return true end
  local parts = {}
  for i = 2, res.n do
    local v = res[i]
    if type(v) == "table" then
      local sub = {}
      for _, x in pairs(v) do sub[#sub + 1] = tostring(x) end
      v = "{" .. table.concat(sub, ", ") .. "}"
    end
    parts[#parts + 1] = tostring(v)
  end
  local msg = table.concat(parts, " ")
  log.warn("stock_lp: makeRequest %s x%d for %s: %s", itemKey, n, farmName, msg)
  return nil, "request refused: " .. msg
end

function lp.dests()
  ensure(false)
  local out = {}
  for _, f in ipairs(cfg.farms or {}) do
    local p = pipeForFarm(f)
    if p and hasMethod(p.pipe, "makeRequest") then out[f.name] = true end
  end
  return out
end

function lp.check()
  ensure(true)
  local problems = {}
  local count, requests = 0, 0
  for _, p in pairs(pipes) do
    count = count + 1
    if p.request then requests = requests + 1 end
  end
  if count == 0 then
    problems[#problems + 1] = "no Logistics Pipes component: cable a request pipe to the computer with OC cable"
  elseif requests == 0 then
    problems[#problems + 1] = "no cabled pipe can list items (a Request pipe is needed)"
  end
  for _, f in ipairs(cfg.farms or {}) do
    if not f.inputPipe then
      problems[#problems + 1] = f.name .. ": inputPipe (router UUID) not set"
    else
      local p = pipeForFarm(f)
      if not p then
        problems[#problems + 1] = f.name .. ": no cabled pipe has router UUID " .. tostring(f.inputPipe)
      elseif not hasMethod(p.pipe, "makeRequest") then
        problems[#problems + 1] = f.name .. ": its pipe is not a request pipe"
      end
    end
  end
  return problems
end

return lp
