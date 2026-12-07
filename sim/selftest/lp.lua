local t = component.proxy(next(component.list("simtest")))
local function check(name, ok, detail) t.check(name, ok and true or false, detail and tostring(detail) or "") end
local pipes = {}
for addr in component.list("logisticspipe") do pipes[#pipes + 1] = component.proxy(addr) end
check("two pipe components", #pipes == 2)
local only = pipes[1]
check("component has only getPipe", only.getPipe ~= nil and only.getAvailableItems == nil)
local req, basic
for _, p in ipairs(pipes) do
  local o = p.getPipe()
  if o.getAvailableItems then req = o else basic = o end
end
check("basic pipe has no item methods", basic ~= nil and basic.makeRequest == nil and type(basic.getRouterUUID) == "function")
check("request pipe methods are functions", type(req.getAvailableItems) == "function" and type(req.makeRequest) == "function")
check("router uuid / canAccess", req.getRouterUUID() == "uuid-farm-1" and req.canAccess() == true)
local list = req.getAvailableItems()
check("list is an array of pairs", #list == 2 and type(list[1].getValue1) == "function")
local carrot, stone
for _, pair in ipairs(list) do
  local it, n = pair.getValue1(), pair.getValue2()
  if it.getIdName() == "cropsnh:genericSeed" then carrot = {it, n} end
  if it.getIdName() == "minecraft:cobblestone" then stone = {it, n} end
end
check("true counts", stone and stone[2] == 200 and carrot and carrot[2] == 40)
check("item identifier", carrot[1].getName() == "Carrot Seeds" and carrot[1].getData() == 0 and carrot[1].hasTagCompound() == true
      and stone[1].hasTagCompound() == false)
local tag = carrot[1].getTagCompound()
check("tag compound", tag.type == "NBTTagCompound" and tag.value.crop.type == "NBTTagString"
      and tag.value.crop.value == "cropsnh:carrot" and tag.value.gr.value == 1, tag.value.crop.value)
-- integer amounts are rejected exactly like the real game, floats accepted
local r1, r2 = req.makeRequest(stone[1], 8)
check("integer amount rejected", r1 == nil and r2:find("^Method 'makeRequest%(ItemIdentifier, Long%)' not found") ~= nil, r2)
check("nothing moved yet", #req.getAvailableItems() == 2)
local status, what = req.makeRequest(stone[1], 8 * 1.0)
check("float amount accepted", status == "DONE" and type(what) == "table", status)
local status2 = req.makeRequest(carrot[1], 8.0)
check("seeds too", status2 == "DONE")
local status3 = req.makeRequest(stone[1], 5000.0)
check("more than stored is not DONE", status3 ~= "DONE", status3)
computer.pullSignal(3)         -- delivery takes a second or so
for _, pair in ipairs(req.getAvailableItems()) do
  if pair.getValue1().getIdName() == "minecraft:cobblestone" then check("storage reduced", pair.getValue2() == 192, pair.getValue2()) end
end
check("getItemAmount", req.getItemAmount(stone[1]) == 192)
t.done()
