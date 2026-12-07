local t = component.proxy(next(component.list("simtest")))
local function check(name, ok, detail) t.check(name, ok and true or false, detail and tostring(detail) or "") end
local tp = component.proxy(next(component.list("transposer")))
-- sides are absolute: 0 down 1 up 2 north 3 south 4 west 5 east. chest east (5), tank west (4), chest above (1), farm bus south (3)
check("inventory name/size", tp.getInventorySize(5) == 9 and tp.getInventoryName(5) == "chest")
check("no inventory", tp.getInventorySize(2) == nil)
local s = tp.getStackInSlot(5, 1)
check("stack fields", s.size == 64 and s.name == "minecraft:cobblestone" and s.label == "Cobblestone" and s.damage == 0 and s.maxSize == 64)
check("second stack", tp.getStackInSlot(5, 2).size == 6 and tp.getStackInSlot(5, 3) == nil)
check("tank", tp.getTankCount(4) == 1 and tp.getFluidInTank(4, 1).amount == 1500 and tp.getFluidInTank(4, 1).capacity == 8000
      and tp.getFluidInTank(4, 1).name == "water" and tp.getTankCount(5) == 0)
local all = tp.getAllStacks(5)
local n = 0
for st in all do if st.size then n = n + 1 end end
check("getAllStacks iterates", n == 2, n)
-- move: chest -> chest above
local moved = tp.transferItem(5, 1, 50)
check("transferItem", moved == 50 and tp.getStackInSlot(1, 1).size == 50, moved)
check("source reduced", tp.getStackInSlot(5, 1).size == 14, tp.getStackInSlot(5, 1).size)
check("move into slot", tp.transferItem(5, 1, 3, 2, 3) == 3 and tp.getStackInSlot(1, 3).size == 3)
check("transfer without inventory", not pcall(tp.transferItem, 2, 1, 1))
-- the farm's input bus (south of the transposer is (0,64,1)) accepts items only on its insert face (up here)
local bus = tp.getInventorySize(3)
check("bus size 17", bus == 17, bus)
check("read from any face", tp.getStackInSlot(3, 1) == nil)
check("insert from the transposer face works for up-facing bus? (transposer touches its north face)", tp.transferItem(5, 3, 5) == 0)
t.done()
