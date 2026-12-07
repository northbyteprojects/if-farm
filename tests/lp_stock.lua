-- lp_stock.lua: test 15.1. Can OpenComputers read Logistics Pipes' item list, with true drawer counts, and tell seeds
-- of different crops apart?
--
-- Setup: an OC cable from this computer touching one Logistics Pipes REQUEST pipe on a network that has a drawer
-- controller (with a Provider module) holding a few items, including more than 64 of one item and seeds of 2+ crops.
--
-- Usage:  lp_stock            list every Logistics Pipes pipe the computer touches, then the network's items
--         lp_stock seed       only items whose name contains "seed" (any text works as a filter)

local t = dofile(require("shell").resolve("tlib.lua"))
local component = require("component")
local filter = ({...})[1]

t.open(filter and ("lp_stock_" .. filter:gsub("%W", "")) or "lp_stock")   -- a filtered run keeps the full list

local pipes = t.lppipes()
if #pipes == 0 then
  t.log("No Logistics Pipes component found. Check the OC cable touches a request pipe.")
  t.log("All components:")
  for addr, typ in component.list() do t.log("  " .. typ .. "  " .. addr) end
  t.close() return
end

local req
for _, p in ipairs(pipes) do
  t.log("Component logisticspipe  " .. p.address)
  if not p.pipe then
    t.log("  getPipe failed: " .. tostring(p.err))
  else
    t.log("  pipe methods: " .. table.concat(t.methods(p.pipe), ", "))
    t.log("  router UUID: " .. tostring(t.call(p.pipe, "getRouterUUID")))
    t.log("  canAccess: " .. tostring(t.call(p.pipe, "canAccess")))
    if p.pipe.getAvailableItems and not req then req = p.pipe end
  end
end

if not req then t.log("None of the pipes has getAvailableItems: the computer must touch a Request pipe.") t.close() return end

local list, err = t.call(req, "getAvailableItems")
if not list then t.log("getAvailableItems failed: " .. tostring(err)) t.close() return end
t.log("getAvailableItems returned a " .. type(list))

local n, shown, first = 0, 0, true
for _, pair in pairs(list) do
  n = n + 1
  if first then
    first = false
    t.log("  an entry is a " .. type(pair) .. ", methods: " .. table.concat(t.methods(pair), ", "))
  end
  local item = t.call(pair, "getValue1")
  local count = t.call(pair, "getValue2")
  local name = item and t.call(item, "getName") or "?"
  if not filter or tostring(name):lower():find(filter:lower(), 1, true) then
    shown = shown + 1
    if shown == 1 and item then t.log("  an item is a " .. type(item) .. ", methods: " .. table.concat(t.methods(item), ", ")) end
    if shown <= 60 then
      local idName = item and t.call(item, "getIdName")
      local data = item and t.call(item, "getData")
      local hasTag = item and t.call(item, "hasTagCompound")
      t.log(string.format("%8s x %s   [%s:%s]%s", tostring(count), tostring(name), tostring(idName), tostring(data),
        hasTag and "  +NBT" or ""))
      if hasTag then
        local tag, terr = t.call(item, "getTagCompound")
        if type(tag) == "table" then t.dump(tag, 3, "           ") else t.log("           tag: " .. tostring(tag or terr)) end
      end
    end
  end
end
t.log(string.format("%d items on the network, %d shown%s", n, shown, shown > 60 and " (first 60 listed)" or ""))
t.log("Check: does an item you have more than 64 of show its real count? Do seeds of different crops show separately?")
t.close()
