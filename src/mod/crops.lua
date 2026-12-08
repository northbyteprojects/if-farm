-- Crop table access. The data itself is generated (tools/build_crops.py) into data/crops.lua, kept compact to save
-- memory: a crop's drops are item keys, items[key] is the display name, stacks[key] the stack size when it is not 64.
local data = require("crops_data")

local crops = {}

local byName, itemByName, dropping = {}, {}, {}
local ids = {}   -- sorted crop ids, so every answer has a stable order

for id in pairs(data.crops) do ids[#ids + 1] = id end
table.sort(ids)

for _, id in ipairs(ids) do
  local c = data.crops[id]
  byName[c.name] = id
  for _, d in ipairs(c.drops) do
    local list = dropping[d]
    if not list then list = {}; dropping[d] = list end
    list[#list + 1] = id
  end
end

-- Names are not unique across items (a few items share a display name); the first key in sorted order wins, which is
-- deterministic. Drops win over other items so a drop name always maps to something a crop produces.
do
  local keys = {}
  for k in pairs(data.items) do keys[#keys + 1] = k end
  table.sort(keys)
  local isDrop = {}
  for k in pairs(dropping) do isDrop[k] = true end
  for _, k in ipairs(keys) do
    local n = data.items[k]
    local cur = itemByName[n]
    if not cur or (isDrop[k] and not isDrop[cur]) then itemByName[n] = k end
  end
end

crops.version = data.version

function crops.get(id) return data.crops[id] end
function crops.all() return data.crops end
function crops.ids() return ids end
function crops.byName(name) return byName[name] end
function crops.itemByName(name) return itemByName[name] end
-- { name, stack } for an item key, or nil (a new table each call: the data keeps only the name)
function crops.item(key)
  local n = data.items[key]
  if not n then return nil end
  return { name = n, stack = (data.stacks and data.stacks[key]) or 64 }
end

-- every item display name that crops know about (drops and sub-soil blocks), sorted; for "did you mean" lists
function crops.itemNames()
  local seen, out = {}, {}
  for _, n in pairs(data.items) do
    if not seen[n] then seen[n] = true; out[#out + 1] = n end
  end
  table.sort(out)
  return out
end

function crops.dropsOf(id)
  local c = data.crops[id]
  local out = {}
  if c then for i, d in ipairs(c.drops) do out[i] = d end end
  return out
end

function crops.cropsDropping(key)
  local list = dropping[key]
  local out = {}
  if list then for i, id in ipairs(list) do out[i] = id end end
  return out
end

return crops
