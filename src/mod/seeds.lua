-- seeds: seed and sub-soil targets, what can be loaded, and the "make more" alerts (PLAN.md section 9).
-- Seed making is manual, so this module only counts and tells.
local config = require("config")
local crops = require("crops")
local stock = require("stock")
local store = require("store")

local M = {}

-- farms is required lazily: farms requires seeds at load time
local function farms() return require("farms") end

local ACTIVE = { LOADING = true, STARTING = true, FARMING = true, UNLOADING = true }

local function cfgFarms()
  local cfg = config.get()
  return (cfg and cfg.farms) or {}
end

-- every option of a crop's sub-soil, one canonical key for a set of options (crops sharing blocks share a set)
local function groupKey(c)
  if not c or not c.soil or #c.soil == 0 then return nil end
  local t = {}
  for i, k in ipairs(c.soil) do t[i] = k end
  table.sort(t)
  return table.concat(t, "|")
end

-- farm name -> true for farms whose seeds and blocks are out of storage (their soil block is "held")
local function holders()
  local h = {}
  local F = farms()
  for _, name in ipairs(F.list()) do
    local f = F.get(name)
    if f and f.soil and ACTIVE[f.state] then h[f.soil] = name end
  end
  return h
end

-- the sub-soil option to use: most stock among the options no other farm holds.
-- exceptFarm: that farm's own hold doesn't count against it.
function M.bestSoil(cropId, exceptFarm)
  local c = crops.get(cropId)
  if not c or not c.soil then return nil, 0 end
  local h = holders()
  local best, bestN = nil, -1
  for _, key in ipairs(c.soil) do
    local owner = h[key]
    if not owner or owner == exceptFarm then
      local n = stock.count(key) or 0
      if n > bestN then best, bestN = key, n end
    end
  end
  if not best then return nil, 0 end
  return best, bestN
end

-- farms holding any sub-soil option of this crop (other than a farm already running this crop)
function M.soilHolders(cropId)
  local c = crops.get(cropId)
  local out = {}
  if not c or not c.soil then return out end
  local h = holders()
  local seen = {}
  for _, key in ipairs(c.soil) do
    local name = h[key]
    if name and not seen[name] then
      seen[name] = true
      out[#out + 1] = name
    end
  end
  table.sort(out)
  return out
end

-- seeds a farm may take now: stock minus the reserved seed, limited by free sub-soil blocks.
-- Blocks held by running farms are already out of stock.
function M.loadable(cropId)
  local c = crops.get(cropId)
  if not c then return 0 end
  local n = (stock.count(c.seed) or 0) - 1
  if c.soil then
    local _, sn = M.bestSoil(cropId)
    n = math.min(n, sn)
  end
  if n < 0 then n = 0 end
  return n
end

local function largestCapacity(c)
  local F = farms()
  local best = 0
  for _, fc in ipairs(cfgFarms()) do
    if not fc.disabled and (fc.tier or 0) >= (c.minTier or -1) then
      local cap = F.capacity(fc.name)
      if cap > best then best = cap end
    end
  end
  return best
end

-- { [cropId] = { seeds = n, soil = n } }; soil = the shared set size for the crop's block group.
-- seeds = the largest farm's capacity plus the reserved seed (a farm is only filled when one more stays in storage),
-- so a crop with exactly a farm's worth asks for one more. soil = the same number as the seed target (PLAN.md section
-- 9), for the largest crop sharing the block: 362 for HV beds, as many blocks as seeds are kept.
function M.targets()
  local t, groupMax = {}, {}
  for id, c in pairs(crops.all()) do
    local cap = largestCapacity(c)
    local want = cap > 0 and cap + 1 or 0
    t[id] = { seeds = want, soil = 0 }
    local g = groupKey(c)
    if g and want > (groupMax[g] or 0) then groupMax[g] = want end
  end
  for id, c in pairs(crops.all()) do
    local g = groupKey(c)
    if g then t[id].soil = groupMax[g] or 0 end
  end
  return t
end

-- seeds of a crop sitting in farms (they count as owned)
local function heldSeeds(cropId)
  local F, n = farms(), 0
  for _, name in ipairs(F.list()) do
    local f = F.get(name)
    if f and f.crop == cropId and ACTIVE[f.state] then n = n + (f.seeds or 0) end
  end
  return n
end

local function heldSoil(c)
  local F, n = farms(), 0
  local set = {}
  for _, k in ipairs(c.soil or {}) do set[k] = true end
  for _, name in ipairs(F.list()) do
    local f = F.get(name)
    if f and f.soil and set[f.soil] and ACTIVE[f.state] then n = n + (f.soilCount or 0) end
  end
  return n
end

-- priority of a crop for alert order: highest priority among its configured resources that are wanted at all
-- (stop above 0). nil: no such resource, so no "make more seeds" alert (a min = 0, stop = 0 entry is a placeholder)
local function cropPriority(id)
  local cfg = config.get()
  local best = nil
  for _, key in ipairs(crops.dropsOf(id)) do
    if cfg.resources and cfg.resources[key] then
      local r = config.resource(key)
      if (tonumber(r.stop) or 0) > 0 then
        local p = r.priority or 0
        if not best or p > best then best = p end
      end
    end
  end
  return best
end

local function catalystText(c)
  local cat = c.catalyst
  if not cat then return "" end
  if type(cat) == "table" then cat = table.concat(cat, ", ") end
  return " (catalyst: " .. cat .. ")"
end

-- Blocks that are a crop's product and also a sub-soil (Andesite Lily drops Andesite and grows on it; Withereed's
-- skulls are the Essence Berry's sub-soil). They are one item, so storage holds them in one pile and every count
-- sees both. The sub-soil comes first: of such a block, enough stays reserved to make up the sub-soil target of each
-- crop using it whose seeds you have (in storage or in a farm), whether or not it is grown now (target minus blocks
-- already in farms, minus the other accepted blocks in storage); only the rest counts as product (productCount).
-- Cached for 2 s (the planner asks once per resource).
local resvCache, resvAt = nil, -1e9

function M.soilReserve(key)
  local t = computer.uptime()
  if not resvCache or t - resvAt > 2 then
    resvCache, resvAt = {}, t
    local isDrop = {}
    for _, c in pairs(crops.all()) do
      for _, d in ipairs(c.drops or {}) do isDrop[d.key] = true end
    end
    local targets = M.targets()
    for id, c in pairs(crops.all()) do
      if c.soil and ((stock.count(c.seed) or 0) > 0 or heldSeeds(id) > 0) then
        local hasDrop = false
        for _, k in ipairs(c.soil) do if isDrop[k] then hasDrop = true end end
        if hasDrop then
          local need = math.max(0, (targets[id] and targets[id].soil or 0) - heldSoil(c))
          local total = 0
          for _, k in ipairs(c.soil) do total = total + (stock.count(k) or 0) end
          for _, k in ipairs(c.soil) do
            if isDrop[k] then
              local mine = stock.count(k) or 0
              local r = math.min(mine, math.max(0, need - (total - mine)))
              if r > (resvCache[k] or 0) then resvCache[k] = r end
            end
          end
        end
      end
    end
  end
  return resvCache[key] or 0
end

-- stock of a product, without the blocks kept back as sub-soil (soilReserve); nil when the stock is unknown
function M.productCount(key)
  local n = stock.count(key)
  if n == nil then return nil end
  return math.max(0, n - M.soilReserve(key))
end

function M.refreshAlerts()
  local targets = M.targets()
  local plan = store.get("plan") or {}
  local neededCrops = plan.cropNeeded or {}
  local list = {}
  for id in pairs(crops.all()) do
    local p = cropPriority(id)
    if p then list[#list + 1] = { id = id, p = p } end
  end
  table.sort(list, function(a, b)
    if a.p ~= b.p then return a.p > b.p end
    return a.id < b.id
  end)
  local raised = {}
  local soilNeed = {}
  for _, e in ipairs(list) do
    local c = crops.get(e.id)
    local tg = targets[e.id]
    if tg.seeds > 0 then
      local have = (stock.count(c.seed) or 0) + heldSeeds(e.id)
      local missing = tg.seeds - have
      if missing > 0 then
        local id = "seeds:" .. e.id
        log.alert(id, neededCrops[e.id] and "warn" or "info",
          string.format("Make %d more %s seeds%s", missing, c.name, catalystText(c)))
        raised[id] = true
      end
      local g = groupKey(c)
      if g and not soilNeed[g] then
        -- the set is sized for the largest crop sharing it; count the best single option
        local have2 = 0
        for _, key in ipairs(c.soil) do
          local n = (stock.count(key) or 0)
          if n > have2 then have2 = n end
        end
        have2 = have2 + heldSoil(c)
        local miss2 = tg.soil - have2
        soilNeed[g] = true
        if miss2 > 0 then
          local name = c.soilName
          if not name then
            local it = crops.item(c.soil[1])
            name = it and it.name or c.soil[1]
          end
          local id = "soil:" .. g
          log.alert(id, neededCrops[e.id] and "warn" or "info", string.format("Need %d more %s", miss2, name))
          raised[id] = true
        end
      end
    end
  end
  for _, a in ipairs(log.alerts()) do
    local pre = a.id:sub(1, 6)
    if (pre == "seeds:" or a.id:sub(1, 5) == "soil:") and not raised[a.id] then log.clear(a.id) end
  end
end

return M
