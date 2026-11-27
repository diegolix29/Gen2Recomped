-- ORAS PORT: the sound archive (RomFS sound/sango_sound.bcsar, "CSAR") --
-- read only for its TABLES: sound index -> label (STRG) and, for streams,
-- the external file it plays (sound/<label>.dspadpcm.bcstm). The game names
-- sounds by id (0x01000000 + index: zone headers, demo PlayBGM, scripts).
--
--   header  block refs (type u16, pad, offset u32, size u32) from 0x14:
--           0x2000 STRG, 0x2001 INFO, 0x2002 FILE
--   STRG    refs from STRG + 8: 0x2400 string table (count, then
--           (type, pad, offset from the table, size) per string), 0x2401
--           lookup tree (unused)
--   INFO    refs from INFO + 8: 0x2100 sounds, 0x2101 banks, 0x2102
--           players, 0x2103 wave archives, 0x2104 sound groups, 0x2105
--           groups, 0x2106 files, 0x220B project; each table = count u32,
--           then (type, pad, offset from the table)
--   sound   file id u32, player id u32, volume u8, filter u8, pad u16,
--           detail ref (type 0x2201 stream / 0x2202 wave / 0x2203 sequence),
--           option flags u32, then one u32 per set flag bit (bit 0 = the
--           string id)
--   file    location ref: 0x220C internal (in FILE), 0x220D external: a
--           NUL-terminated path after the ref
--
--   local sar = Bcsar.open(rom)
--   sar.sounds[i] = { name = "STRM_BGM_SG_TITLE_01", kind = "stream", file = "stream/..." , label = "bgm_sg_title_01" }
--   Bcsar.label(sar, id)   -- id or index -> the stream label (Bcstm.path)

local S = {}
S.PATH = "sound/sango_sound.bcsar"

local function u16(s, p) local a, b = s:byte(p + 1, p + 2); return a + b * 256 end
local function u32(s, p) local a, b, c, d = s:byte(p + 1, p + 4); return a + b * 256 + c * 65536 + d * 16777216 end

local KINDS = { [0x2201] = "stream", [0x2202] = "wave", [0x2203] = "sequence" }

local function cstr(s, p)
  local stop = s:find("\0", p + 1, true)
  return s:sub(p + 1, (stop or #s + 1) - 1)
end

function S.open(rom)
  rom._orasSar = rom._orasSar or false
  if rom._orasSar then return rom._orasSar end
  local file = rom:file(S.PATH)
  if not file then return nil, "no " .. S.PATH end
  local head = rom:readFile(file, 0, 0x40)
  if head:sub(1, 4) ~= "CSAR" then return nil, "not CSAR" end
  local blocks = {}
  for i = 0, u16(head, 0x10) - 1 do
    local at = 0x14 + i * 12
    blocks[u16(head, at)] = { offset = u32(head, at + 4), size = u32(head, at + 8) }
  end
  local out = { sounds = {}, files = {}, byLabel = {} }
  -- strings
  local strings = {}
  local sb = blocks[0x2000]
  if sb then
    local d = rom:readFile(file, sb.offset, sb.size)
    local tab = 8 + u32(d, 8 + 4)
    local n = u32(d, tab)
    for i = 0, n - 1 do
      local e = tab + 4 + i * 12
      strings[i] = cstr(d, tab + u32(d, e + 4))
    end
  end
  out.strings = strings
  local ib = blocks[0x2001]
  if not ib then return nil, "no INFO" end
  local d = rom:readFile(file, ib.offset, ib.size)
  out.info, out.file, out.fileBlock = d, file, blocks[0x2002]
  local tables = {}
  for i = 0, 7 do
    local at = 8 + i * 8
    tables[u16(d, at)] = 8 + u32(d, at + 4)
  end
  out.tables = tables
  -- files
  local ft = tables[0x2106]
  if ft then
    for i = 0, u32(d, ft) - 1 do
      local e = ft + u32(d, ft + 4 + i * 8 + 4)
      local kind, off = u16(d, e), u32(d, e + 4)
      if kind == 0x220D then out.files[i] = { external = cstr(d, e + off) }
      else out.files[i] = { internal = true, at = e } end
    end
  end
  -- sounds
  local st = tables[0x2100]
  if st then
    for i = 0, u32(d, st) - 1 do
      local e = st + u32(d, st + 4 + i * 8 + 4)
      local fileId = u32(d, e)
      local kind = KINDS[u16(d, e + 12)] or ("0x%04X"):format(u16(d, e + 12))
      local flags = u32(d, e + 20)
      local name
      if flags % 2 == 1 then name = strings[u32(d, e + 24)] end
      local f = out.files[fileId]
      local snd = { index = i, name = name, kind = kind, fileId = fileId, file = f and f.external,
                    at = e, detail = e + u32(d, e + 16), player = u32(d, e + 4), volume = d:byte(e + 9) }
      if snd.file then
        local base = snd.file:match("([^/\\]+)%.dspadpcm%.bcstm$") or snd.file:match("([^/\\]+)%.bcstm$")
        snd.label = base
        if base then out.byLabel[base] = i end
      end
      out.sounds[i] = snd
    end
  end
  rom._orasSar = out
  return out
end

-- an internal file's bytes (FILE block + 8 + offset), cached per id
function S.fileData(sar, rom, fileId)
  sar.cache = sar.cache or {}
  if sar.cache[fileId] then return sar.cache[fileId] end
  local f = sar.files[fileId]
  if not (f and f.internal and sar.fileBlock) then return nil end
  local d = sar.info
  local loc = f.at + u32(d, f.at + 4)
  local off, size = u32(d, loc + 4), u32(d, loc + 8)
  if off == 0xFFFFFFFF or size == 0 then return nil end
  local bytes = rom:readFile(sar.file, sar.fileBlock.offset + 8 + off, size)
  sar.cache[fileId] = bytes
  return bytes
end

local function entry(sar, tab, i)
  local d, base = sar.info, sar.tables[tab]
  if not base or i < 0 or i >= u32(d, base) then return nil end
  return base + u32(d, base + 4 + i * 8 + 4)
end

-- a sequence sound: { file, banks = { bank index ... }, start = byte offset,
-- priority }  (detail: ref to the bank id table, alloc tracks, option flags:
-- bit 0 start offset, bit 1 priority)
function S.sequence(sar, i)
  local s = sar.sounds[i]
  if not (s and s.kind == "sequence") then return nil end
  local d, e = sar.info, s.detail
  local banks = {}
  local bt = e + u32(d, e + 4)
  for k = 0, u32(d, bt) - 1 do banks[#banks + 1] = u32(d, bt + 4 + k * 4) % 0x1000000 end
  local flags = u32(d, e + 12)
  local p, start, prio = e + 16, 0, 64
  if flags % 2 == 1 then start = u32(d, p); p = p + 4 end
  if math.floor(flags / 2) % 2 == 1 then prio = d:byte(p + 1); p = p + 4 end
  return { file = s.fileId, banks = banks, start = start, priority = prio, volume = s.volume, name = s.name }
end

-- a bank index -> its file id
function S.bankFile(sar, b)
  local e = entry(sar, 0x2101, b)
  return e and u32(sar.info, e) or nil
end

-- a wave archive index -> its file id
function S.warcFile(sar, w)
  local e = entry(sar, 0x2103, w)
  return e and u32(sar.info, e) or nil
end

-- sound id (0x01xxxxxx) or index -> its stream label, or nil
function S.label(sar, id)
  if not (sar and id) then return nil end
  local i = id % 0x1000000
  local s = sar.sounds[i]
  return s and s.label or nil, s
end

return S
