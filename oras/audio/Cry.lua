-- ORAS PORT: Pokemon cries.
--
-- The cries are NOT in sound/sango_sound.bcsar: that archive only has twelve
-- empty run-time slots (SEQ_PV_SLOT_00-11 -> BANK_PV_SLOT_00-11 (banks
-- 1412-1423, one instrument) -> WARC_PV_SLOT_00-11 (warcs 1412-1423, file
-- size 0)). The game loads a Pokemon's cry into a slot from the RomFS GARC
-- a/1/0/0 (4594 members, survey 2026-11-27):
--
--   members 0..3775     CSEQ  cry sequences (a plain one = C2 vol, 81 00
--                             program 0, 3C 7F 00 = note 60 vel 127 len 0:
--                             the whole wave once; others are variants with
--                             pitch bends / repeats -- Amie, low HP, ...)
--   members 3776..4593  CWAR  818 cry wave archives, ONE DSP-ADPCM wave each
--                             (rates 24000-32728 Hz)
--
-- Cry wave k = member 3776 + k. Base species: k = national dex - 1 (the 721
-- species first, then 97 alternate-form cries). The form -> k table is NOT
-- read yet (personal formStatsIndex - 1 does not fit: ORAS-added forms run
-- past 817; nothing found in .code by value scans): forms play the base cry.
-- Which CSEQ the game picks per species / situation is not read either: the
-- plain sequence (the wave once at its own pitch) is what plays here.
--
--   Cry.play(rom, species, form, opts)  -- opts.pitch (1 = as recorded),
--                                       -- opts.volume (0..1); -> Source

local GARC = require("oras.ctr.GARC")
local Wave = require("oras.audio.Wave")

local C = {}
C.GARC = "a/1/0/0"
C.FIRST_WAVE = 3776
C.WAVES = 818
C.SPECIES = 721

local level = 1
function C.setLevel(v) level = math.max(0, math.min(7, tonumber(v) or 7)) / 7 end

-- species / form -> the cry wave index k
function C.index(species, form)
  species = tonumber(species) or 0
  if species < 1 or species > C.SPECIES then return nil end
  return species - 1
end

local cache = {}

local function garc(rom)
  if rom._orasCryGarc == nil then
    local g = GARC.open(rom, C.GARC)
    rom._orasCryGarc = g or false
  end
  return rom._orasCryGarc or nil
end

-- cry wave k -> SoundData (mono, the wave's own rate), cached
function C.sound(rom, k)
  if cache[k] ~= nil then return cache[k] or nil end
  cache[k] = false
  local g = garc(rom)
  if not g or k < 0 or k >= C.WAVES then return nil end
  local bytes = g:member(C.FIRST_WAVE + k)
  local w = Wave.cwar(bytes, 0)
  if not (w and w[0] and w.n > 0) then return nil end
  local sd = love.sound.newSoundData(w.n, w.rate, 16, 1)
  local s = w[0]
  for i = 1, w.n do
    local v = (s[i] or 0) / 32768
    sd:setSample(i - 1, v < -1 and -1 or (v > 1 and 1 or v))
  end
  cache[k] = sd
  return sd
end

function C.play(rom, species, form, opts)
  opts = opts or {}
  local k = C.index(species, form)
  if not (rom and k) then return nil end
  local ok, sd = pcall(C.sound, rom, k)
  if not (ok and sd) then C.lastError = not ok and tostring(sd) or ("no cry " .. tostring(species)); return nil end
  local src = love.audio.newSource(sd, "static")
  src:setVolume(level * (opts.volume or 1))
  if opts.pitch and opts.pitch ~= 1 then src:setPitch(opts.pitch) end
  src:play()
  C.last = ("#%d k%d %.2fs"):format(species, k, sd:getDuration())
  return src
end

return C
