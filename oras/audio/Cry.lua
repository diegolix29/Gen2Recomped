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

-- WAVE ORDER (found 2026-11-27, after the title roar played the wrong cry):
-- NOT "dex - 1". Each species' alternate-form cries follow its base cry:
-- Mega cries are ~1.6 s waves right after their base (Venusaur k2 -> Mega
-- k3; Charizard k6 -> X k7 / Y k8, similar to each other; Blastoise k11 ->
-- k12; Beedrill k18 -> k19; Pidgeot k22 -> k23), so Pikachu = k30, and
-- with the 40 Megas before it Kyogre = k421 (Primal k422), Groudon = k423
-- (2.49 s), Rayquaza = k425 (2.50 s, the longest wave; Mega k426). No
-- extra cries for Unown, Castform or Cosplay Pikachu (offsets check out).
-- C.EXTRA = form cries after a species' base cry: the ORAS Megas + Primals.
-- The other ~47 alternate-form cries (Gen 4-6 forms) are not placed yet, so
-- species past the first unlisted form species may still be off.
C.EXTRA = {
  [3] = 1, [6] = 2, [9] = 1, [15] = 1, [18] = 1, [65] = 1, [80] = 1, [94] = 1, [115] = 1,
  [127] = 1, [130] = 1, [142] = 1, [150] = 2, [181] = 1, [208] = 1, [212] = 1, [214] = 1,
  [229] = 1, [248] = 1, [254] = 1, [257] = 1, [260] = 1, [282] = 1, [302] = 1, [303] = 1,
  [306] = 1, [308] = 1, [310] = 1, [319] = 1, [323] = 1, [334] = 1, [354] = 1, [359] = 1,
  [362] = 1, [373] = 1, [376] = 1, [380] = 1, [381] = 1, [382] = 1, [383] = 1, [384] = 1,
  [428] = 1, [445] = 1, [448] = 1, [460] = 1, [475] = 1, [531] = 1, [719] = 1,
}

local before
-- species / form -> the cry wave index k
function C.index(species, form)
  species = tonumber(species) or 0
  if species < 1 or species > C.SPECIES then return nil end
  if not before then
    before = {}
    local n = 0
    for s = 1, C.SPECIES do before[s] = n; n = n + (C.EXTRA[s] or 0) end
  end
  form = math.max(0, math.min(tonumber(form) or 0, C.EXTRA[species] or 0))
  return species - 1 + before[species] + form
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
