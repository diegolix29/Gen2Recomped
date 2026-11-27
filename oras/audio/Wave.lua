-- ORAS PORT: the sound archive's instruments -- CBNK banks and the CWAR
-- wave archives (CWAV waves) they play, from sound/sango_sound.bcsar
-- (oras/audio/Bcsar.lua). Layouts in context.md "AUDIO SFX step 2".
--
--   W.bank(sar, rom, bankIndex)  -> { waves = { {warc, index} ... },
--                                     inst = { [program] = node } }
--   W.region(bank, program, key, velocity) -> region { wave, key, volume, pan, pitch, adshr }
--   W.wave(sar, rom, warc, index) -> { rate, loop, loopStart, n, [ch] = s16 list (1-based) }

local Bcsar = require("oras.audio.Bcsar")
local Bcstm = require("oras.audio.Bcstm")

local W = {}

local function u16(s, p) local a, b = s:byte(p + 1, p + 2); return (a or 0) + (b or 0) * 256 end
local function s16(s, p) local v = u16(s, p); return v >= 32768 and v - 65536 or v end
local function u32(s, p) local a, b, c, d = s:byte(p + 1, p + 4); return (a or 0) + (b or 0) * 256 + (c or 0) * 65536 + (d or 0) * 16777216 end
local function f32(s, p) return require("oras.ctr.Bch").f32(u32(s, p)) end

-- the first block of a CTR file with this type -> its offset
local function block(s, kind)
  for i = 0, u16(s, 0x10) - 1 do
    local at = 0x14 + i * 12
    if u16(s, at) == kind then return u32(s, at + 4) end
  end
end

-- ------------------------------------------------------------------ banks

-- a velocity region (0x5902) at `p`
local function velRegion(s, p)
  local r = { waveIndex = u32(s, p), key = 60, volume = 127, pan = 64, pitch = 1,
              adshr = { 127, 127, 127, 0, 127 } }
  local flags = u32(s, p + 4)
  local q = p + 8
  local function has(bit) return math.floor(flags / 2 ^ bit) % 2 == 1 end
  if has(0) then r.key = u32(s, q) % 256; q = q + 4 end
  if has(1) then r.volume = u32(s, q) % 256; q = q + 4 end
  if has(2) then r.pan = s:byte(q + 1); q = q + 4 end
  if has(3) then r.pitch = f32(s, q); q = q + 4 end
  if has(4) then r.noteOff = s:byte(q + 1) ~= 0; q = q + 4 end
  if has(5) then q = q + 4 end
  if has(6) then q = q + 4 end
  if has(7) then q = q + 4 end
  if has(8) then q = q + 4 end
  if has(9) then
    local a = p + u32(s, q)             -- a ref (type, offset) to the curve
    local c = a + u32(s, a + 4)
    r.adshr = { s:byte(c + 1), s:byte(c + 2), s:byte(c + 3), s:byte(c + 4), s:byte(c + 5) }
  end
  return r
end

-- a range table (0x6000 direct / 0x6001 range: count u32, top keys u8
-- (padded to 4), refs; 0x6002 index: lo, hi, refs; ref offsets from the
-- table; 0x5903 = no region) at `p` whose
-- leaves are read by `leaf` -> function(value) -> leaf
local function rangeTable(s, kind, p, leaf)
  if kind == 0x6000 then
    local t, off = u16(s, p), u32(s, p + 4)
    local x = leaf(s, t, p + off)
    return function() return x end
  elseif kind == 0x6001 then
    local n = u32(s, p)
    local tops, base = {}, p + 4
    for i = 0, n - 1 do tops[i] = s:byte(base + i + 1) end
    local refs = base + math.ceil(n / 4) * 4
    local leaves = {}
    for i = 0, n - 1 do
      local r = refs + i * 8
      leaves[i] = leaf(s, u16(s, r), p + u32(s, r + 4))   -- offsets from the table
    end
    return function(v)
      for i = 0, n - 1 do if v <= tops[i] then return leaves[i] end end
      return leaves[n - 1]
    end
  elseif kind == 0x6002 then
    local lo, hi = s:byte(p + 1), s:byte(p + 2)
    local base = p + 4
    local leaves = {}
    for i = 0, hi - lo do
      local r = base + i * 8
      leaves[i] = leaf(s, u16(s, r), p + u32(s, r + 4))
    end
    return function(v)
      v = math.max(lo, math.min(hi, v))
      return leaves[v - lo]
    end
  end
  return function() return nil end
end

-- leaves: a velocity region, a key region (-> velocity table), an instrument (-> key table)
local function velLeaf(s, t, p) if t == 0x5902 then return velRegion(s, p) end end
local function keyLeaf(s, t, p)
  if t ~= 0x5901 then return nil end
  return rangeTable(s, u16(s, p), p + u32(s, p + 4), velLeaf)
end
local function instLeaf(s, t, p)
  if t ~= 0x5900 then return nil end
  return rangeTable(s, u16(s, p), p + u32(s, p + 4), keyLeaf)
end

function W.bank(sar, rom, b)
  sar.banks = sar.banks or {}
  if sar.banks[b] ~= nil then return sar.banks[b] or nil end
  sar.banks[b] = false
  local fid = Bcsar.bankFile(sar, b)
  local s = fid and Bcsar.fileData(sar, rom, fid)
  if not (s and s:sub(1, 4) == "CBNK") then return nil end
  local info = block(s, 0x5800)
  if not info then return nil end
  local base = info + 8
  local out = { waves = {}, inst = {} }
  -- wave id table
  local wt = base + u32(s, base + 4)
  for i = 0, u32(s, wt) - 1 do
    out.waves[i] = { warc = u32(s, wt + 4 + i * 8) % 0x1000000, index = u32(s, wt + 8 + i * 8) }
  end
  -- instruments, by program number
  local it = base + u32(s, base + 12)
  for i = 0, u32(s, it) - 1 do
    local r = it + 4 + i * 8
    local okI, inst = pcall(instLeaf, s, u16(s, r), it + u32(s, r + 4))
    if okI and inst then out.inst[i] = inst end
  end
  sar.banks[b] = out
  return out
end

function W.region(bank, program, key, velocity)
  local inst = bank and bank.inst[program or 0]
  if not inst then return nil end
  local vt = inst(key)
  local r = vt and vt(velocity)
  if not r then return nil end
  r.wave = bank.waves[r.waveIndex]
  return r
end

-- ------------------------------------------------------------------ waves

local function decodeCwav(s)
  if s:sub(1, 4) ~= "CWAV" then return nil end
  local info, data = block(s, 0x7000), block(s, 0x7001)
  if not (info and data) then return nil end
  local p = info + 8
  local w = { encoding = s:byte(p + 1), loop = s:byte(p + 2) ~= 0, rate = u32(s, p + 4),
              loopStart = u32(s, p + 8), n = u32(s, p + 12) }
  local ct = p + 20
  local chans = u32(s, ct)
  for c = 0, chans - 1 do
    local ci = ct + u32(s, ct + 4 + c * 8 + 4)
    local sampleAt = data + 8 + u32(s, ci + 4)
    local out = {}
    if w.encoding == 2 then
      local ai = ci + u32(s, ci + 12)
      local co = {}
      for k = 0, 15 do co[k] = s16(s, ai + k * 2) end
      local bytes = s:sub(sampleAt + 1, sampleAt + math.ceil(w.n / 14) * 8)
      Bcstm.decode(bytes, co, s16(s, ai + 34), s16(s, ai + 36), w.n, out)
    elseif w.encoding == 1 then
      for i = 0, w.n - 1 do out[i + 1] = s16(s, sampleAt + i * 2) end
    else
      for i = 0, w.n - 1 do local v = s:byte(sampleAt + i + 1) or 0; out[i + 1] = (v >= 128 and v - 256 or v) * 256 end
    end
    w[c] = out
  end
  w.channels = chans
  return w
end

-- wave `index` of a CWAR file's bytes -> the decoded wave, or nil
function W.cwar(s, index)
  if not (s and s:sub(1, 4) == "CWAR") then return nil end
  local info, file = block(s, 0x6800), block(s, 0x6801)
  if not (info and file) then return nil end
  local p = info + 8
  if index >= u32(s, p) then return nil end
  local e = p + 4 + index * 12
  local at = file + 8 + u32(s, e + 4)
  local ok, w = pcall(decodeCwav, s:sub(at + 1, at + u32(s, e + 8)))
  return ok and w or nil
end

function W.wave(sar, rom, warc, index)
  sar.waves = sar.waves or {}
  local key = warc * 65536 + index
  if sar.waves[key] ~= nil then return sar.waves[key] or nil end
  sar.waves[key] = false
  local fid = Bcsar.warcFile(sar, warc)
  local s = fid and Bcsar.fileData(sar, rom, fid)
  sar.waves[key] = W.cwar(s, index) or false
  return sar.waves[key] or nil
end

return W
