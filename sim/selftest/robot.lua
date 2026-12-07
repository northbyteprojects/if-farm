local t = component.proxy(next(component.list("simtest")))
local function check(name, ok, detail) t.check(name, ok and true or false, detail and tostring(detail) or "") end
local robot = component.proxy(next(component.list("robot")))
local nav = component.proxy(next(component.list("navigation")))
local ic = component.proxy(next(component.list("inventory_controller")))
local sides = {bottom = 0, top = 1, back = 2, front = 3, right = 4, left = 5}

local function pos() local x, y, z = nav.getPosition() return x, y, z end
local x, y, z = pos()
check("getPosition is a block centre", x == 0.5 and y == 64.5 and z == 0.5, x .. "," .. y .. "," .. z)
check("facing north = 2, range 128", nav.getFacing() == 2 and nav.getRange() == 128)
check("inventory size / selected", robot.inventorySize() == 16 and robot.select() == 1)

-- walls
check("detect air ahead", select(2, robot.detect(sides.front)) == "air")
check("detect solid below", select(2, robot.detect(sides.bottom)) == "solid")
check("move forward", robot.move(sides.front) == true)
x, y, z = pos()
check("position changed", z == -0.5, z)
check("detect the wall", select(2, robot.detect(sides.front)) == "solid")
local ok, why = robot.move(sides.front)
check("move into the wall fails with solid", ok == nil and why == "solid", why)
x, y, z = pos()
check("failed move changes nothing", z == -0.5)
check("move back", robot.move(sides.back) == true and select(3, pos()) == 0.5)

-- turning
check("turn clockwise goes north -> east", robot.turn(true) == true and nav.getFacing() == 5)
check("turn back", robot.turn(false) == true and nav.getFacing() == 2)

-- flight limit: 8 blocks above the ground
local ups = 0
local lastwhy
for i = 1, 12 do
  local o, w = robot.move(sides.top)
  if o then ups = ups + 1 else lastwhy = w break end
end
check("climbs 7 blocks above its start, then 'impossible move'", ups == 7 and lastwhy == "impossible move", ups .. " " .. tostring(lastwhy))
for i = 1, ups do robot.move(sides.bottom) end
check("back on the ground", select(2, pos()) == 64.5)

-- energy
check("energy went down", computer.energy() < computer.maxEnergy(), computer.energy())

-- a chest to the west
robot.turn(false)
check("chest size", ic.getInventorySize(sides.front) == 27)
check("chest stack", ic.getStackInSlot(sides.front, 1).size == 20 and ic.getStackInSlot(sides.front, 1).label == "Stick")
robot.select(5)
check("suckFromSlot", ic.suckFromSlot(sides.front, 1, 8) == true and ic.getStackInInternalSlot(5).size == 8)
check("chest reduced", ic.getStackInSlot(sides.front, 1).size == 12)
check("dropIntoSlot", ic.dropIntoSlot(sides.front, 2, 5) == true and ic.getStackInSlot(sides.front, 2).size == 5)
robot.select(1)

-- walk to the maintenance hatch: east x2, facing east
robot.turn(true) robot.turn(true)
check("facing east", nav.getFacing() == 5)
robot.move(sides.front) robot.move(sides.front)
local px = pos()
check("at x=2", px == 2.5, px)
check("hatch ahead is solid", select(2, robot.detect(sides.front)) == "solid")

-- click with an empty hand
check("click with nothing in hand fails", robot.use(sides.front, sides.back) == false)

-- toolbox in slot 1: swap into the tool slot
local st = ic.getStackInInternalSlot(1)
check("toolbox stack", st.label == "Toolbox" and st.hasTag == true and type(st.tag) == "string" and st.tag:sub(1, 2) == "\x1f\x8b" and st.charge == 100000, st.charge)
robot.select(1)
check("equip", ic.equip() == true)
check("toolbox is not damageable", select(1, robot.durability()) == nil)
check("front face without the face argument is refused", robot.use(sides.front) == false)
check("click with the face named works", robot.use(sides.front, sides.back) == true)
ic.equip()
check("toolbox back in slot 1, battery paid for the fixes", ic.getStackInInternalSlot(1).charge == 89700, ic.getStackInInternalSlot(1).charge)

-- duct tape in slot 2
robot.select(2)
ic.equip()
check("tape click", robot.use(sides.front, sides.back) == true)
ic.equip()
check("one roll used", ic.getStackInInternalSlot(2).size == 3, ic.getStackInInternalSlot(2).size)

-- controller: south one block, facing south (front face of the controller looks north)
robot.turn(true)
robot.move(sides.front)
check("controller ahead", select(2, robot.detect(sides.front)) == "solid")
robot.select(3)
ic.equip()
local d = robot.durability()
check("screwdriver durability", d ~= nil and d <= 1 and d > 0.99, d)
check("screwdriver without face fails (near face)", robot.use(sides.front) == false)
check("screwdriver with face works", robot.use(sides.front, sides.back) == true)
local d2 = robot.durability()
check("click wore the screwdriver", d2 < d, tostring(d2) .. " " .. tostring(d))
ic.equip()
robot.select(4)
ic.equip()
check("soft mallet click", robot.use(sides.front, sides.back) == true)
ic.equip()
t.done()
