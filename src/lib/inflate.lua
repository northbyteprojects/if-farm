-- inflate: gunzip (RFC 1951 + gzip header), after zlib's puff.c. Ported from tests/tlib.lua; same results, integer
-- bit operations instead of float arithmetic. Long runs give other tasks a turn when called inside one.
local inflate = {}

local function tick()
  local rt = rawget(_G, "rt")
  if rt and coroutine.isyieldable() then rt.yield() end
end

local function bits(r, n)
  while r.cnt < n do
    local b = r.s:byte(r.pos)
    if not b then error("compressed data ended early", 0) end
    r.pos = r.pos + 1
    r.buf = r.buf | (b << r.cnt)
    r.cnt = r.cnt + 8
  end
  local v = r.buf & ((1 << n) - 1)
  r.buf = r.buf >> n
  r.cnt = r.cnt - n
  return v
end

local function build(lengths, n)
  local count, offs, sym = {}, {}, {}
  for i = 0, 15 do count[i] = 0 end
  for i = 0, n - 1 do local l = lengths[i] or 0 count[l] = count[l] + 1 end
  offs[1] = 0
  for i = 1, 14 do offs[i + 1] = offs[i] + count[i] end
  for i = 0, n - 1 do
    local l = lengths[i] or 0
    if l ~= 0 then sym[offs[l]] = i offs[l] = offs[l] + 1 end
  end
  return { count = count, sym = sym }
end

local function decode(r, h)
  local code, first, index = 0, 0, 0
  for len = 1, 15 do
    code = code + bits(r, 1)
    local c = h.count[len]
    if code - c < first then return h.sym[index + (code - first)] end
    index = index + c
    first = (first + c) * 2
    code = code * 2
  end
  error("bad compressed data", 0)
end

local LBASE = {[0]=3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258}
local LEXT  = {[0]=0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0}
local DBASE = {[0]=1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577}
local DEXT  = {[0]=0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13}
local ORDER = {16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15}
local fixedL, fixedD

local function codes(r, out, lcode, dcode)
  local n = #out
  local sinceTick = 0
  while true do
    local sym = decode(r, lcode)
    if sym < 256 then
      n = n + 1
      out[n] = sym
      sinceTick = sinceTick + 1
    elseif sym == 256 then
      return
    else
      sym = sym - 257
      if sym >= 29 then error("bad length code", 0) end
      local len = LBASE[sym] + bits(r, LEXT[sym])
      local ds = decode(r, dcode)
      if ds >= 30 then error("bad distance code", 0) end
      local dist = DBASE[ds] + bits(r, DEXT[ds])
      if dist > n then error("distance too far back", 0) end
      for i = 1, len do out[n + i] = out[n + i - dist] end
      n = n + len
      sinceTick = sinceTick + len
    end
    if sinceTick > 8000 then sinceTick = 0 tick() end
  end
end

local function run(s, pos)
  local r, out = { s = s, pos = pos, buf = 0, cnt = 0 }, {}
  repeat
    local last = bits(r, 1)
    local typ = bits(r, 2)
    if typ == 0 then
      r.buf, r.cnt = 0, 0
      local a, b = s:byte(r.pos, r.pos + 1)
      local len = a + b * 256
      r.pos = r.pos + 4
      for i = 0, len - 1 do out[#out + 1] = s:byte(r.pos + i) end
      r.pos = r.pos + len
    elseif typ == 1 then
      if not fixedL then
        local l = {}
        for i = 0, 143 do l[i] = 8 end
        for i = 144, 255 do l[i] = 9 end
        for i = 256, 279 do l[i] = 7 end
        for i = 280, 287 do l[i] = 8 end
        fixedL = build(l, 288)
        local d = {}
        for i = 0, 29 do d[i] = 5 end
        fixedD = build(d, 30)
      end
      codes(r, out, fixedL, fixedD)
    elseif typ == 2 then
      local nlen, ndist, ncode = bits(r, 5) + 257, bits(r, 5) + 1, bits(r, 4) + 4
      local lengths = {}
      for i = 1, 19 do lengths[ORDER[i]] = 0 end
      for i = 1, ncode do lengths[ORDER[i]] = bits(r, 3) end
      local lencode = build(lengths, 19)
      local all, idx = {}, 0
      while idx < nlen + ndist do
        local sym = decode(r, lencode)
        if sym < 16 then
          all[idx] = sym idx = idx + 1
        else
          local len, rep = 0, 0
          if sym == 16 then
            if idx == 0 then error("repeat with no previous length", 0) end
            len = all[idx - 1] rep = 3 + bits(r, 2)
          elseif sym == 17 then rep = 3 + bits(r, 3)
          else rep = 11 + bits(r, 7) end
          for _ = 1, rep do all[idx] = len idx = idx + 1 end
        end
      end
      local l, d = {}, {}
      for i = 0, nlen - 1 do l[i] = all[i] end
      for i = 0, ndist - 1 do d[i] = all[nlen + i] end
      codes(r, out, build(l, nlen), build(d, ndist))
    else
      error("bad block type", 0)
    end
  until last == 1
  local parts = {}
  for i = 1, #out, 4096 do parts[#parts + 1] = string.char(table.unpack(out, i, math.min(i + 4095, #out))) end
  return require("fs").join(parts)   -- not table.concat: see fs.join
end

function inflate.gunzip(s)
  local b1, b2, _, flg = s:byte(1, 4)
  if b1 ~= 0x1f or b2 ~= 0x8b then error("not gzip data", 0) end
  local pos = 11
  if flg & 4 ~= 0 then local a, b = s:byte(pos, pos + 1) pos = pos + 2 + a + b * 256 end
  if flg & 8 ~= 0 then while s:byte(pos) ~= 0 do pos = pos + 1 end pos = pos + 1 end
  if flg & 16 ~= 0 then while s:byte(pos) ~= 0 do pos = pos + 1 end pos = pos + 1 end
  if flg & 2 ~= 0 then pos = pos + 2 end
  return run(s, pos)
end

return inflate
