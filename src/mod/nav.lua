-- nav: the learned obstacle map and A* routes (ARCHITECTURE.md, "Navigation").
-- Cells are whole blocks {x=, y=, z=}. The map lives in store.nav = { blocked = {["x,y,z"]=true}, flown = {...} }.
-- Unknown cells count as free: a failed move marks its cell and the caller plans again.

local store = require("store")

local nav = {}

local NODE_LIMIT = 20000
local YIELD_EVERY = 500
local MARGIN = 16            -- the search box: from/to bounding box plus this many cells on every side
local FLOWN_COST = 0.8       -- a cell a robot already flew through is cheaper, so routes settle into corridors
local FLOWN_CAP = 20000      -- forget the flown set past this size (it is only a preference)
-- Fly high: each step costs a tiny bit more the lower its cell (HEIGHT_EPS per block below the search box's top).
-- Summed over a whole route it stays far below 0.2, the smallest difference in cost between routes of different
-- length or corridor use, so it only chooses among routes that are otherwise equal: climbs come first, descents last,
-- and a robot never goes up only to come down again later (that would be two more steps).
local HEIGHT_EPS = 5e-6

local cfg, map
local floor, abs = math.floor, math.abs

local DIRS = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 0, 1 }, { 0, 0, -1 }, { 0, 1, 0 }, { 0, -1, 0 } }

local function key(x, y, z) return string.format("%d,%d,%d", floor(x), floor(y), floor(z)) end

local function cellKey(c) return key(c.x, c.y, c.z) end
nav.key = cellKey

local function ensure()
  if map then return end
  map = store.get("nav")
  if type(map) ~= "table" then map = {} store.set("nav", map) end
  map.blocked = map.blocked or {}
  map.flown = map.flown or {}
  map.nflown = map.nflown or 0
end

function nav.init(c)
  cfg = c
  ensure()
  if rt and rt.on then
    rt.on("config_reloaded", function() cfg = require("config").get() end)
  end
end

local function config()
  if not cfg then cfg = require("config").get() end
  return cfg
end

-- block centre coordinates (x.5) or whole numbers -> cell
function nav.cell(x, y, z)
  if type(x) == "table" then x, y, z = x.x, x.y, x.z end
  return { x = floor(x), y = floor(y), z = floor(z) }
end

function nav.same(a, b) return a and b and a.x == b.x and a.y == b.y and a.z == b.z end

function nav.estimate(a, b) return abs(a.x - b.x) + abs(a.y - b.y) + abs(a.z - b.z) end

function nav.markBlocked(c)
  ensure()
  local k = cellKey(c)
  map.blocked[k] = true
  if map.flown[k] then map.flown[k] = nil map.nflown = map.nflown - 1 end
  store.set("nav", map)
end

function nav.markFree(c)
  ensure()
  local k = cellKey(c)
  if not map.blocked[k] then return end
  map.blocked[k] = nil
  store.set("nav", map)
end

function nav.isBlocked(c) ensure() return map.blocked[cellKey(c)] == true end

-- walls learned, cells flown
function nav.counts()
  ensure()
  local n = 0
  for _ in pairs(map.blocked) do n = n + 1 end
  return n, map.nflown
end

-- Forget the learned map (after a rebuild: a wall that is gone stays marked until a robot stands in its cell, and
-- routes go round it). The robots learn the walls again as they bump into them; trips in progress plan from here on.
function nav.forget()
  ensure()
  local walls, flown = nav.counts()
  map.blocked, map.flown, map.nflown = {}, {}, 0
  store.set("nav", map)
  log.info("nav: learned map forgotten (%d walls, %d flown cells)", walls, flown)
  return walls, flown
end

-- cells a robot really flew through (steps of a finished path)
function nav.markFlown(cells)
  ensure()
  if map.nflown > FLOWN_CAP then map.flown, map.nflown = {}, 0 end
  for _, c in ipairs(cells) do
    local k = cellKey(c)
    if not map.flown[k] and not map.blocked[k] then map.flown[k] = true map.nflown = map.nflown + 1 end
  end
  store.set("nav", map)
end

-- named place -> { x, y, z, face, ... } | nil. Names: "base", "charger", "toolboxCharger", "supply", "refill" (cfg.spots),
-- "click:<farm>" and "maint:<group>": cfg.spots[name] if set, else farm.click / maintGroups[group].spot.
-- A click or maint spot that is set nowhere raises the alert "spot:<name>" (cleared once it exists).
function nav.spot(name)
  local c = config()
  local s = (c.spots or {})[name]
  local kind, rest = tostring(name):match("^(%a+):(.+)$")
  if s == nil and kind == "click" then
    for _, f in ipairs(c.farms or {}) do if f.name == rest then s = f.click end end
  elseif s == nil and kind == "maint" then
    local g = (c.maintGroups or {})[rest]
    s = g and g.spot
  end
  if type(s) ~= "table" or not s.x then
    if kind == "click" or kind == "maint" then
      local where = kind == "click" and ("click of farm " .. rest) or ("spot of maintenance group " .. rest)
      log.alert("spot:" .. name, "warn", string.format('No place for %s: set the %s, or spots["%s"], in the config', name, where, name))
    end
    return nil
  end
  if kind == "click" or kind == "maint" then log.clear("spot:" .. name) end
  local out = {}
  for k, v in pairs(s) do out[k] = v end
  return out
end

-- A pool: the spot "<name>" and any "<name>2", "<name>3", ... (charge cells "charger", "charger2"; park cells "base",
-- "base2"). Returns the spot names in order, the plain name first.
function nav.cells(name)
  local out, nums = {}, {}
  for k, v in pairs(config().spots or {}) do
    if type(k) == "string" and type(v) == "table" and v.x then
      local n = k:match("^" .. name .. "(%d*)$")
      if n then nums[#nums + 1] = { k, tonumber(n) or 1 } end
    end
  end
  table.sort(nums, function(a, b) return a[2] < b[2] end)
  for _, e in ipairs(nums) do out[#out + 1] = e[1] end
  return out
end

-- is c the cell of any configured spot (a place a robot stands, so never a wall)?
function nav.isSpotCell(c)
  local cf = config()
  local function at(s) return type(s) == "table" and s.x and floor(s.x) == c.x and floor(s.y) == c.y and floor(s.z) == c.z end
  for _, s in pairs(cf.spots or {}) do if at(s) then return true end end
  for _, f in ipairs(cf.farms or {}) do if at(f.click) then return true end end
  for _, g in pairs(cf.maintGroups or {}) do if type(g) == "table" and at(g.spot) then return true end end
  return false
end

-- binary min-heap on node.f
local function push(h, n)
  local i = #h + 1
  h[i] = n
  while i > 1 do
    local p = i // 2
    if h[p].f <= n.f then break end
    h[i], h[p] = h[p], h[i]
    i = p
  end
end

local function pop(h)
  local top = h[1]
  local last = table.remove(h)
  local n = #h
  if n > 0 then
    h[1] = last
    local i = 1
    while true do
      local l, r, m = i * 2, i * 2 + 1, i
      if l <= n and h[l].f < h[m].f then m = l end
      if r <= n and h[r].f < h[m].f then m = r end
      if m == i then break end
      h[i], h[m] = h[m], h[i]
      i = m
    end
  end
  return top
end

-- inside a task. Returns the cells to enter, in order, start excluded (empty list when from == to).
-- avoid: optional set of cell keys to treat as blocked for this search only (other robots), the goal excepted.
local function routeImpl(from, to, avoid)
  ensure()
  from, to = nav.cell(from), nav.cell(to)
  if nav.same(from, to) then return {} end
  local goalKey = cellKey(to)
  local lox, hix = math.min(from.x, to.x) - MARGIN, math.max(from.x, to.x) + MARGIN
  local loy, hiy = math.max(1, math.min(from.y, to.y) - MARGIN), math.min(255, math.max(from.y, to.y) + MARGIN)
  local loz, hiz = math.min(from.z, to.z) - MARGIN, math.max(from.z, to.z) + MARGIN
  local blocked, flown = map.blocked, map.flown
  local heap, best, closed = {}, {}, {}
  local start = { x = from.x, y = from.y, z = from.z, g = 0 }
  start.f = nav.estimate(from, to)
  push(heap, start)
  best[cellKey(from)] = 0
  local expanded = 0
  while #heap > 0 do
    local n = pop(heap)
    local nk = key(n.x, n.y, n.z)
    if not closed[nk] then
      closed[nk] = true
      if nk == goalKey then
        local path = {}
        while n.parent do path[#path + 1] = { x = n.x, y = n.y, z = n.z } n = n.parent end
        local out = {}
        for i = #path, 1, -1 do out[#out + 1] = path[i] end
        return out
      end
      expanded = expanded + 1
      if expanded > NODE_LIMIT then return nil, "no route within " .. NODE_LIMIT .. " nodes" end
      if expanded % YIELD_EVERY == 0 and rt and rt.yield then rt.yield() end
      for _, d in ipairs(DIRS) do
        local x, y, z = n.x + d[1], n.y + d[2], n.z + d[3]
        if x >= lox and x <= hix and y >= loy and y <= hiy and z >= loz and z <= hiz then
          local k = key(x, y, z)
          if not closed[k] and (k == goalKey or not (blocked[k] or (avoid and avoid[k]))) then
            local g = n.g + (flown[k] and FLOWN_COST or 1) + HEIGHT_EPS * (hiy - y)
            if not best[k] or g < best[k] then
              best[k] = g
              push(heap, { x = x, y = y, z = z, g = g, parent = n,
                           f = g + (abs(x - to.x) + abs(y - to.y) + abs(z - to.z)) * 1.001 })
            end
          end
        end
      end
    end
  end
  return nil, "no route (search space exhausted)"
end

-- timed by the perf module when it is there (the real time includes the turns other tasks get at each rt.yield)
function nav.route(from, to, avoid)
  local ok, perf = pcall(require, "perf")
  if ok and type(perf) == "table" and perf.time then return perf.time("nav.route", routeImpl, from, to, avoid) end
  return routeImpl(from, to, avoid)
end

return nav
