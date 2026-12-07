-- stock_ae2: Applied Energistics 2 backend.
--
-- Findings, read from OpenComputers-1.12.71-GTNH.jar (li/cil/oc/integration/appeng) and the AE2 jar
-- (appliedenergistics2-rv3-beta-1104-GTNH). The classes named below are the ones to look at.
--
-- LISTING (NetworkControl, DriverController$Environment, DriverBlockInterface$Environment)
--   * Component type "me_controller" (an ME Controller block touching an Adapter) and "me_interface" (an ME
--     Interface block, or the part on a cable next to the Adapter) both implement NetworkControl, so either one reads
--     the whole network it is connected to.
--   * getItemsInNetwork([filter]) returns ONE table (array) holding one table per distinct item, with every
--     stack counted in full: name (registry name, "cropsnh:genericSeed"), damage (meta), size (a long, true total:
--     AEStackFactory.convert overwrites the int stack size with IAEStack.getStackSize), maxSize, maxDamage, label,
--     hasTag, isCraftable and, when hasTag and the OC setting allowItemStackNBTTags is on (ConverterItemStack), "tag":
--     the item NBT as a GZIPPED byte string (CompressedStreamTools.compress). Seeds of different crops are
--     different entries: gunzip + nbt.parse the tag and read tag.crop. One call, one game tick; the table is big
--     on a big network (the call has no paging; allItems() returns an iterator userdata if that ever hurts).
--     getItemInNetwork(name, damage, nbtString) looks up one stack.
--   * The same table shape ("name", "damage", "tag", optional "size") is accepted back as an item descriptor, see below.
--
-- SENDING exactly N items to a farm's input bus (DriverExportBus$Environment, PartExportBus, PartSharedItemBus)
--   * An ME Export Bus placed on a cable becomes the component "me_exportbus" when an Adapter touches the
--     CABLE (the driver works with any IPartHost holding a PartExportBus; one component per cable block, one bus
--     per side of it). Every method takes `side` first: the ABSOLUTE direction (0 down, 1 up, 2 north, 3 south,
--     4 west, 5 east; same numbers as util.dirs) of the face of the cable the bus is on, i.e. from the cable toward
--     the inventory it feeds.
--   * setExportConfiguration(side, slot, detail) sets one of the bus's ghost filter slots (slot 1-based; the bus
--     has 1 + 4 per Capacity card of them, slot 1 always exists). `detail` may be a plain table {name=, damage=, tag=}
--     (PartItemConfigurablePart$ConfigOps.setPartConfig takes args.isTable -> AEStackFactory.parse ->
--     ConverterItemStack.parse: name or id, damage, size (default 1, ignored by the bus), tag = the gzipped NBT
--     string exactly as getItemsInNetwork returned it). So no Database upgrade and no me_controller.store() is needed.
--     (The other form, setExportConfiguration(side, slot, databaseAddress, entry), needs a Database upgrade in
--     the computer or an adapter and filling it with me_controller.store(filter, dbAddress, startSlot, count).)
--     The filter is exact (findPrecise: same name, damage and NBT) unless a Fuzzy card is installed.
--   * exportIntoSlot(side, slot) makes the bus do ONE export operation now, into slot `slot` (1-based) of the
--     inventory in front of it (InventoryUtils.insertIntoInventorySlot with the opposite face, so the target must accept
--     items from that face: the GregTech input bus takes items from its front face, same as the Logistics Pipes
--     request pipe; put the cable on that face). One operation moves up to calculateAmountToSend() items: 1 with no
--     Speed card, 8 / 32 / 64 / 96 with 1..4 Speed cards (more with Superspeed / Superluminal). It returns true if
--     something moved, false if nothing could (slot full, item gone), or nil,"no inventory". The call pauses the
--     machine 0.25 s when it moved something. It works whatever the bus's redstone mode is.
--   * The bus also works on its own every few ticks, so without a signal it would keep topping up the input bus.
--     This backend sets setRedstoneControlled(side, "HIGH_SIGNAL") once per bus; with no redstone on the cable the bus
--     then sits idle and only moves what exportIntoSlot asks. (cfg.ae2.manageRedstone = false skips that.)
--   * EXACT N: with no Speed cards each call moves exactly one item, so N items = N calls (about 0.3 s each: a
--     full tier-3 farm of 361 seeds takes about two minutes). With Speed cards the unit is cfg.ae2.perCall
--     (set it to the card count's amount: 8, 32, 64, 96); send moves floor(N / perCall) * perCall and says so in its
--     third return value. Each call fills one input bus slot, so the loop walks slots 1.. (farm.exportSlots, default
--     16) until the number is reached; a full slot makes the call return false and the loop moves on.
--
-- NOT USED
--   * GT ME Input Bus / Hatch (DriverMEInputHatch, component "me_inputbus", setConfiguration(slot, detail),
--     setAutoPull): it keeps ghost-configured slots filled from the network by itself, up to a stack: no way to ask for N.
--   * ME Interface setConfig (BlockInterfaceEnvironment): it keeps its own storage slots stocked; getting N from there
--     into the bus needs a Transposer between interface and bus (transposer.transferItem(.., N) is exact). A
--     possible alternative if the export bus route is too slow; not implemented here.
--
-- BLOCKS WILL HAS TO PLACE
--   * Reading: one Adapter touching an ME Controller or ME Interface (on the network, with a channel), and the
--     Adapter in the OC network of the main computer (cable). cfg.ae2.controller = its component address if there are several.
--   * Per farm: an ME cable (with a channel) touching the farm's input bus on the bus's FRONT face, an ME Export
--     Bus on that cable pointing at the bus, and an OC Adapter touching that cable. Config:
--     farm.exportBus = component address of that cable's "me_exportbus" (a unique prefix is enough) and
--     farm.exportSide = the side of the cable holding the bus ("north", "up", ... or 0-5). cfg.ae2.exportBuses[farm.name]
--     = address or { addr, side } works too. Optional: farm.exportSlots (how many input bus slots to try, default 16),
--     farm.exportPerCall / cfg.ae2.perCall (items per exportIntoSlot, default 1).
--   * The pack setting allowItemStackNBTTags must be true (it is in this pack), or seeds cannot be told apart.
--
-- Contract: init(cfg), poll() -> counts, send(itemKey, n, farmName) -> ok, err, moved, dests(), check().

local util = require("util")
local inflate = require("inflate")
local nbt = require("nbt")

local ae = {}

local cfg
local desc = {}             -- itemKey -> list of { name, damage, tag, size } (biggest first), from the last poll
local tagCache = {}         -- gzipped tag -> crop id ("" when the stack has no crop)
local tagCacheSize = 0
local noTags = false        -- a stack had hasTag but no tag field: allowItemStackNBTTags is off
local prepared = {}         -- "addr/side" -> true once the bus is set to redstone controlled
local lastError

local SEED = "cropsnh:genericSeed"
local MAX_DESC = 12

local function resolve(addr, ctype)
  if not addr then return nil end
  for a in component.list(ctype) do
    if a == addr or a:sub(1, #addr) == addr then return a end
  end
end

local function network()
  local want = cfg.ae2 and cfg.ae2.controller
  if want then
    for _, t in ipairs({ "me_controller", "me_interface" }) do
      local a = resolve(want, t)
      if a then return a end
    end
    return nil
  end
  for _, t in ipairs({ "me_controller", "me_interface" }) do
    local a = component.list(t)()
    if a then return a end
  end
end

local function farmCfg(name)
  for _, f in ipairs(cfg.farms or {}) do
    if f.name == name then return f end
  end
end

local function sideNumber(s)
  if type(s) == "number" then return s end
  if type(s) == "string" then return util.dirs[s:lower()] end
end

-- address and side of the export bus for a farm; farm.exportBus / exportSide, or cfg.ae2.exportBuses[name]
local function busFor(farm)
  if not farm then return nil, nil, "unknown farm" end
  local addr, side = farm.exportBus, farm.exportSide
  local map = cfg.ae2 and cfg.ae2.exportBuses and cfg.ae2.exportBuses[farm.name]
  if map then
    if type(map) == "table" then addr, side = addr or map.addr or map[1], side or map.side or map[2]
    else addr = addr or map end
  end
  if not addr then return nil, nil, "exportBus not set" end
  local full = resolve(addr, "me_exportbus")
  if not full then return nil, nil, "no me_exportbus component " .. tostring(addr) end
  local s = sideNumber(side)
  if not s then return nil, nil, "exportSide not set (side of the cable the export bus is on)" end
  return full, s
end

local function perCall(farm)
  return math.max(1, math.floor((farm and farm.exportPerCall) or (cfg.ae2 and cfg.ae2.perCall) or 1))
end

local function cropOfTag(tag)
  if tag == nil then return nil end
  local c = tagCache[tag]
  if c == nil then
    local ok, parsed = pcall(function() return nbt.parse(inflate.gunzip(tag)) end)
    c = ""
    if ok and type(parsed) == "table" then
      local v = parsed.crop
      if type(v) == "string" then c = v end
    end
    if tagCacheSize > 4000 then tagCache, tagCacheSize = {}, 0 end
    tagCache[tag] = c
    tagCacheSize = tagCacheSize + 1
    rt.yield()
  end
  if c ~= "" then return c end
end

function ae.init(c)
  cfg = c
  prepared = {}
  lastError = nil
end

function ae.poll()
  local addr = network()
  if not addr then return nil, "no me_controller / me_interface component (Adapter touching the ME network?)" end
  local ok, list, err = pcall(component.invoke, addr, "getItemsInNetwork")
  if not ok then lastError = tostring(list) return nil, lastError end
  if type(list) ~= "table" then lastError = tostring(err or "getItemsInNetwork returned nothing") return nil, lastError end
  lastError = nil

  local counts, entries, missingTag = {}, {}, false
  for i, e in ipairs(list) do
    local name, size = e.name, e.size
    if name and size then
      size = math.tointeger(size) or math.floor(size)
      local damage = math.tointeger(e.damage) or e.damage or 0
      local key = name .. ":" .. tostring(damage)
      if name == SEED then
        local crop = cropOfTag(e.tag)
        if crop then key = key .. "#" .. crop end
      end
      if e.hasTag and not e.tag then missingTag = true end
      counts[key] = (counts[key] or 0) + size
      local l = entries[key]
      if not l then l = {} entries[key] = l end
      l[#l + 1] = { name = name, damage = damage, tag = e.tag, size = size }
    end
    if i % 100 == 0 then rt.yield() end
  end
  for _, l in pairs(entries) do
    if #l > 1 then table.sort(l, function(a, b) return a.size > b.size end) end
    for i = #l, MAX_DESC + 1, -1 do l[i] = nil end
  end
  desc, noTags = entries, missingTag
  return counts
end

local function invoke(addr, method, ...)
  local r = table.pack(pcall(component.invoke, addr, method, ...))
  return r
end

local function prepare(bus, side)
  local id = bus .. "/" .. side
  if prepared[id] then return end
  prepared[id] = true
  if cfg.ae2 and cfg.ae2.manageRedstone == false then return end
  local r = invoke(bus, "setRedstoneControlled", side, "HIGH_SIGNAL")
  if not r[1] then log.warn("stock_ae2: could not set the export bus to redstone controlled: %s", tostring(r[2])) end
end

function ae.send(itemKey, n, farmName)
  local farm = farmCfg(farmName)
  local bus, side, err = busFor(farm)
  if not bus then return nil, farmName .. ": " .. err end
  local entries = desc[itemKey]
  if not entries or #entries == 0 then return nil, "item not on the network at the last poll: " .. tostring(itemKey) end
  prepare(bus, side)
  local per = perCall(farm)
  local slots = math.floor(farm.exportSlots or 16)
  local remaining, moved = n, 0

  for _, e in ipairs(entries) do
    if remaining < per then break end
    local detail = { name = e.name, damage = e.damage }
    if e.tag then detail.tag = e.tag end
    local c = invoke(bus, "setExportConfiguration", side, 1, detail)
    if not c[1] then return nil, "setExportConfiguration failed: " .. tostring(c[2]), moved end
    local left = e.size
    local slot = 1
    while slot <= slots and remaining >= per and left > 0 do
      local r = invoke(bus, "exportIntoSlot", side, slot)
      if not r[1] then
        -- "invalid slot": the bus has fewer slots than we try
        if tostring(r[2]):find("invalid slot", 1, true) then break end
        return nil, "exportIntoSlot failed: " .. tostring(r[2]), moved
      end
      if r[2] == true then
        local step = math.min(per, left)
        remaining, moved, left = remaining - step, moved + step, left - step
      elseif r[2] == nil and r[3] == "no inventory" then
        return nil, farmName .. ": no inventory next to the export bus on side " .. tostring(side), moved
      else
        slot = slot + 1       -- this slot is full (or takes nothing of it): try the next one
      end
    end
  end

  if remaining < per then return true, nil, moved end
  return nil, string.format("moved %d of %d", moved, n), moved
end

function ae.dests()
  local out = {}
  if not network() then return out end
  for _, f in ipairs(cfg.farms or {}) do
    if busFor(f) then out[f.name] = true end
  end
  return out
end

function ae.check()
  local problems = {}
  if not network() then
    problems[#problems + 1] = "no me_controller / me_interface component: put an Adapter next to an ME Controller or ME Interface"
  elseif lastError then
    problems[#problems + 1] = "reading the ME network failed: " .. lastError
  end
  if noTags then
    problems[#problems + 1] = "item NBT is missing from the ME list: allowItemStackNBTTags is off, seeds cannot be told apart"
  end
  for _, f in ipairs(cfg.farms or {}) do
    local _, _, err = busFor(f)
    if err then problems[#problems + 1] = f.name .. ": " .. err end
  end
  return problems
end

return ae
