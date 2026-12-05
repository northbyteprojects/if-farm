-- lp_stock.lua: test 15.1. Can OpenComputers read Logistics Pipes' item list, with true drawer counts, and tell seeds
-- of different crops apart?
--
-- Setup: an OC cable from this computer touching one Logistics Pipes REQUEST pipe on a network that has a drawer
-- controller (with a Provider module) holding a few items, including more than 64 of one item and seeds of 2+ crops.
--
-- Usage:  lp_stock            list every Logistics Pipes component, then the network's items
--         lp_stock seed       only items whose name contains "seed" (any text works as a filter)

local t = dofile(require("shell").resolve("tlib.lua"))
local component = require("component")
local filter = ({...})[1]

t.open("lp_stock")

local found = t.find("logistic")
if #found == 0 then
  t.log("No Logistics Pipes component found. Check the OC cable touches a request pipe.")
  t.log("All components:")
  for addr, typ in component.list() do t.log("  " .. typ .. "  " .. addr) end
  t.close() return
end

local req
for _, c in ipairs(found) do
  t.log("Component " .. c.type .. "  " .. c.address)
  local names = {}
  for m in pairs(component.methods(c.address)) do names[#names + 1] = m end
  table.sort(names)
  t.log("  methods: " .. table.concat(names, ", "))
  local p = component.proxy(c.address)
  t.log("  router UUID: " .. tostring(t.call(p, "getRouterUUID")))
  t.log("  canAccess: " .. tostring(t.call(p, "canAccess")))
  if component.methods(c.address).getAvailableItems then req = p end
end

if not req then t.log("None of them has getAvailableItems: it must be a Request pipe.") t.close() return end

local list, err = t.call(req, "getAvailableItems")
if not list then t.log("getAvailableItems failed: " .. tostring(err)) t.close() return end
t.log("getAvailableItems returned a " .. type(list))

local n, shown = 0, 0
for _, pair in pairs(list) do
  n = n + 1
  local item = t.call(pair, "getValue1")
  local count = t.call(pair, "getValue2")
  local name = item and t.call(item, "getName") or "?"
  if not filter or tostring(name):lower():find(filter:lower(), 1, true) then
    shown = shown + 1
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
