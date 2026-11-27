-- ORAS PORT: sound effects and cries -- the archive's CSEQ sequences
-- (oras/audio/Bcsar.lua S.sequence) RENDERED ONCE to a SoundData with the
-- bank's instruments (oras/audio/Wave.lua), then played as LOVE Sources.
--
--   Sfx.play(rom, "SEQ_SE_DECIDE1")   -- or a sound index; returns the Source
--   Sfx.setLevel(0..7)                -- the engine's SFX VOL
--
-- CSEQ commands (the NW4C sequence set, as RSEQ): 0x00-0x7F note (key, vel
-- u8, length varlen), 0x80 wait varlen, 0x81 program varlen, 0x88 open
-- track (u8, u24), 0x89 jump u24, 0x8A call u24, 0xA0 random / 0xA1
-- variable / 0xA2 if / 0xA3-0xA5 time prefixes, 0xB0-0xDF one u8 (0xC3,
-- 0xC4 signed), 0xE0 / 0xE1 tempo / 0xE3 one s16, 0xF0 extended, 0xFC loop
-- end, 0xFD return, 0xFE alloc tracks u16, 0xFF end. Multi-byte arguments
-- are BIG-endian (Sfx.BIG; chosen by parsing all 1436 SEQ_SE both ways).
--
-- Rendering is approximate: each note plays its region's wave at
-- 2^((key - root + transpose + bend) / 12) * pitch, volume = velocity *
-- track volume * expression * region volume (and the sound's own volume),
-- linear pan; a looped wave holds for the note length then a short
-- release; a one-shot plays to its end. No ADSR shapes, no modulation /
-- portamento / sweep / filters yet.

local Bcsar = require("oras.audio.Bcsar")
local Wave = require("oras.audio.Wave")

local X = {}
X.RATE = 32728
X.MAX_SECONDS = 12
X.BIG = true
X.RELEASE = 0.08

local level = 1
function X.setLevel(v) level = math.max(0, math.min(7, tonumber(v) or 7)) / 7 end

-- --------------------------------------------------------------- parsing

local function track(at) return { at = at, prog = 0, vol = 127, expr = 127, pan = 64, transpose = 0,
                                  bend = 0, range = 2, noteWait = true, tick = 0, stack = {}, alive = true } end

-- run the sequence -> notes { t (seconds), key, vel, len (seconds), prog, vol, pan }
function X.events(data, start, opts)
  opts = opts or {}
  local big = opts.big
  if big == nil then big = X.BIG end
  local n = #data
  local function b(p) return data:byte(p + 1) or 0 end
  local function u16(p) if big then return b(p) * 256 + b(p + 1) end return b(p) + b(p + 1) * 256 end
  local function s16(p) local v = u16(p); return v >= 32768 and v - 65536 or v end
  local function u24(p) if big then return b(p) * 65536 + b(p + 1) * 256 + b(p + 2) end return b(p) + b(p + 1) * 256 + b(p + 2) * 65536 end
  local function varlen(p)
    local v = 0
    for _ = 1, 4 do
      local c = b(p); p = p + 1
      v = v * 128 + c % 128
      if c < 128 then break end
    end
    return v, p
  end
  local tempo, timebase = 120, 48
  local tracks = { track(start) }
  local notes = {}
  local steps, bad = 0, nil
  local maxTick = X.MAX_SECONDS * 2 * 48 * 8
  local function secs(tick) return tick * 60 / (tempo * timebase) end
  -- one command of track t (returns the ticks to wait, or nil when it ends)
  local function step(t)
    local p = t.at
    if p >= n then return nil end
    local c = b(p); p = p + 1
    local wait = 0
    -- prefixes: random (two s16 replace the argument), variable (u8), if, time
    local argMode
    if c == 0xA0 or c == 0xA1 or c == 0xA2 or c == 0xA3 or c == 0xA4 or c == 0xA5 then
      argMode = c
      c = b(p); p = p + 1
    end
    local function arg8()
      if argMode == 0xA0 then local lo, hi = s16(p), s16(p + 2); p = p + 4; return math.floor((lo + hi) / 2) end
      if argMode == 0xA1 then p = p + 1; return 0 end
      local v = b(p); p = p + 1; return v
    end
    local function argVar()
      if argMode == 0xA0 then local lo, hi = s16(p), s16(p + 2); p = p + 4; return math.floor((lo + hi) / 2) end
      if argMode == 0xA1 then p = p + 1; return 0 end
      local v; v, p = varlen(p); return v
    end
    local function argS16()
      if argMode == 0xA0 then local lo, hi = s16(p), s16(p + 2); p = p + 4; return math.floor((lo + hi) / 2) end
      if argMode == 0xA1 then p = p + 1; return 0 end
      local v = s16(p); p = p + 2; return v
    end
    if c < 0x80 then
      local vel = b(p); p = p + 1
      local len = argVar()
      notes[#notes + 1] = { tick = t.tick, key = c + t.transpose, vel = vel, lenTicks = len, prog = t.prog,
                            vol = t.vol * t.expr / 127, pan = t.pan, bend = t.bend * t.range / 127 }
      if t.noteWait then wait = len end
    elseif c == 0x80 then wait = argVar()
    elseif c == 0x81 then t.prog = argVar() % 65536
    elseif c == 0x88 then
      local id, off = b(p), u24(p + 1); p = p + 4
      if id > 0 then local nt = track(off); nt.tick = t.tick; tracks[#tracks + 1] = nt end
    elseif c == 0x89 then
      local off = u24(p); p = p + 3
      if off < t.at then t.at = n; return nil end    -- a loop back: play once
      p = off
    elseif c == 0x8A then
      local off = u24(p); p = p + 3
      t.stack[#t.stack + 1] = p
      if #t.stack > 8 then return nil end
      p = off
    elseif c >= 0xB0 and c <= 0xDF then
      local v = arg8()
      local sv = v >= 128 and v - 256 or v
      if c == 0xB0 then timebase = math.max(1, v)
      elseif c == 0xC0 then t.pan = v
      elseif c == 0xC1 then t.vol = v
      elseif c == 0xC3 then t.transpose = sv
      elseif c == 0xC4 then t.bend = sv
      elseif c == 0xC5 then t.range = v
      elseif c == 0xC7 then t.noteWait = v ~= 0
      elseif c == 0xD5 then t.expr = v
      end
    elseif c == 0xE0 or c == 0xE1 or c == 0xE2 or c == 0xE3 then
      local v = argS16()
      if c == 0xE1 and v > 0 then tempo = v end
    elseif c == 0xF0 then
      -- extended: sub-command u8 + u8 variable + s16 (0x80-0x8B set / math,
      -- 0x90-0x95 compares) or u8 + s16 (0xE0-0xE5 mod2 / user proc ...)
      local sub = b(p); p = p + 1
      if sub >= 0x80 and sub <= 0x95 then p = p + 3
      elseif sub >= 0xE0 then p = p + 2
      else p = p + 3 end
    elseif c == 0xFC then
    elseif c == 0xFD then
      if #t.stack == 0 then return nil end
      p = table.remove(t.stack)
    elseif c == 0xFE then p = p + 2
    elseif c == 0xFF then return nil
    else
      bad = ("op 0x%02X at %d"):format(c, p - 1)
      return nil
    end
    t.at = p
    return wait
  end
  -- run every track in tick order
  local active = true
  while active do
    active = false
    for _, t in ipairs(tracks) do
      if t.alive then
        active = true
        local w
        repeat
          steps = steps + 1
          if steps > 20000 then t.alive = false; break end
          w = step(t)
          if w == nil then t.alive = false; break end
        until w > 0
        if t.alive then t.tick = t.tick + w end
        if t.tick > maxTick then t.alive = false end
      end
    end
  end
  for _, e in ipairs(notes) do e.t, e.len = secs(e.tick), secs(e.lenTicks) end
  return notes, bad
end

-- -------------------------------------------------------------- rendering

local cache = {}

function X.render(rom, index)
  if cache[index] ~= nil then return cache[index] or nil end
  cache[index] = false
  local sar = Bcsar.open(rom)
  local q = sar and Bcsar.sequence(sar, index)
  if not q then return nil end
  local data = Bcsar.fileData(sar, rom, q.file)
  if not (data and data:sub(1, 4) == "CSEQ") then return nil end
  -- DATA block (0x5000) body
  local function u16(p) local a, c = data:byte(p + 1, p + 2); return a + c * 256 end
  local function u32(p) local a, c, d, e = data:byte(p + 1, p + 4); return a + c * 256 + d * 65536 + e * 16777216 end
  local body
  for i = 0, u16(0x10) - 1 do
    local at = 0x14 + i * 12
    if u16(at) == 0x5000 then body = data:sub(u32(at + 4) + 9) end
  end
  if not body then return nil end
  local notes = X.events(body, q.start)
  local bank = q.banks[1] and Wave.bank(sar, rom, q.banks[1])
  if not bank then return nil end
  -- mix
  local R = X.RATE
  local L, Rr = {}, {}
  local total = 0
  local gainAll = (q.volume or 127) / 127
  for _, e in ipairs(notes) do
    local reg = Wave.region(bank, e.prog, e.key, e.vel)
    local w = reg and reg.wave and Wave.wave(sar, rom, reg.wave.warc, reg.wave.index)
    if w and w[0] then
      local ratio = 2 ^ ((e.key - reg.key + e.bend) / 12) * (reg.pitch or 1) * w.rate / R
      local gain = (e.vel / 127) * (e.vol / 127) * (reg.volume / 127) * gainAll
      gain = gain * gain ^ 0  -- linear (the hardware's curve is not modelled)
      local pan = math.max(0, math.min(127, (e.pan - 64) + (reg.pan or 64))) / 127
      local gl, gr = gain * math.min(1, 2 * (1 - pan)), gain * math.min(1, 2 * pan)
      local start = math.floor(e.t * R)
      local dur
      if w.loop then dur = (e.len > 0 and e.len or 0.5) + X.RELEASE
      else dur = (w.n / w.rate) / (ratio * R / w.rate) end
      local count = math.min(math.floor(dur * R), X.MAX_SECONDS * R - start)
      local c0, c1 = w[0], w[1] or w[0]
      local loopLen = w.n - w.loopStart
      local relAt = w.loop and math.floor((dur - X.RELEASE) * R) or count
      for i = 0, count - 1 do
        local pos = i * ratio
        if pos >= w.n then
          if not w.loop or loopLen <= 0 then break end
          pos = w.loopStart + (pos - w.loopStart) % loopLen
        end
        local k = math.floor(pos)
        local fr = pos - k
        local a0, a1 = c0[k + 1] or 0, c0[k + 2] or c0[k + 1] or 0
        local b0, b1 = c1[k + 1] or 0, c1[k + 2] or c1[k + 1] or 0
        local env = 1
        if i > relAt then env = math.max(0, 1 - (i - relAt) / (X.RELEASE * R)) end
        local j = start + i + 1
        L[j] = (L[j] or 0) + (a0 + (a1 - a0) * fr) * gl * env
        Rr[j] = (Rr[j] or 0) + (b0 + (b1 - b0) * fr) * gr * env
        if j > total then total = j end
      end
    end
  end
  if total == 0 then return nil end
  local sd = love.sound.newSoundData(total, R, 16, 2)
  for i = 1, total do
    local l, r = (L[i] or 0) / 32768, (Rr[i] or 0) / 32768
    sd:setSample(i - 1, 1, math.max(-1, math.min(1, l)))
    sd:setSample(i - 1, 2, math.max(-1, math.min(1, r)))
  end
  cache[index] = sd
  return sd
end

-- name ("SEQ_SE_DECIDE1") or index -> index
function X.index(rom, what)
  if type(what) == "number" then return what % 0x1000000 end
  local sar = Bcsar.open(rom)
  if not sar then return nil end
  sar.byName = sar.byName or {}
  if not next(sar.byName) then
    for i, s in pairs(sar.sounds) do if s.name then sar.byName[s.name] = i end end
  end
  return sar.byName[what]
end

function X.play(rom, what)
  local i = rom and X.index(rom, what)
  if not i then return nil end
  local ok, sd = pcall(X.render, rom, i)
  if not (ok and sd) then X.lastError = not ok and tostring(sd) or ("no sound " .. tostring(what)); return nil end
  local src = love.audio.newSource(sd, "static")
  src:setVolume(level)
  src:play()
  return src
end

return X
