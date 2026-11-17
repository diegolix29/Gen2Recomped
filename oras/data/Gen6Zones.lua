-- OMEGA RUBY / ALPHA SAPPHIRE ZONES: the 538 "ZO" packs of a/0/1/3 and the
-- map matrices ("MM" packs, a/0/4/0) they point at.
--
-- A ZO pack has five parts (536 of 538; one has 2, one is a 536-part table):
--
--   0  header, 0x38 bytes. Known so far:
--        word 2   map matrix (a/0/4/0 member): Littleroot / Oldale / Routes
--                 101, 103 -> 1, Dewford 3, Lavaridge 7, Fallarbor 8 (checked
--                 by where their people stand). Word 1 (8, 10, 14, 15 ...) is
--                 something else; it was taken for the matrix until the
--                 first in-game test put Littleroot in Fallarbor.
--        word 14  bits 0-8: place name (game-text bank 90): zones 0-5 are
--                 Littleroot Town (170), 23 Route 101 (204), 24 Route 102 (206)
--      Every word is kept as `words` for the steps that need more.
--   1  entities: u32 size, then u8 counts (furniture, people, warps,
--      triggers, triggers2) padded to 8, then the records -- furniture 0x14,
--      people 0x30, warps 0x18, triggers 0x18 each -- then a u32-sized AMX
--      script. size = 8 + the records exactly, in every zone (data_check).
--        person   word 0 id, 1 model, 5 script, 6 facing, 20/21 tile x / y
--        warp     word 0 destination zone, 1 destination warp,
--                 4 / 6 x / y in fine units (18 per tile, centred: 117 = 6.5)
--        trigger  word 0 id, 6/7 tile x / y, 8/9 width / height
--   2  the zone's AMX scripts (step 6)
--   3  wild encounters (empty in towns): 0x0E bytes of rates, then 61 slots
--      { u16 species (low 11 bits) + form (high 5), u8 min, u8 max }:
--        grass 12, tall grass 12, special 3, surf 5, rock smash 5,
--        old rod 3, good rod 3, super rod 3, horde A 5, B 5, C 5
--      Checked: Route 101 grass Wurmple / Zigzagoon / Poochyena L2 and a
--      Zigzagoon horde; Route 102 surf Marill ... Masquerain, rods Magikarp /
--      Goldeen / Corphish; Seafloor Cavern Golbat, Graveler by Rock Smash.
--   4  12 bytes, zero so far
--
-- A matrix (MM part 0): u16 ?, u16 ?, u16 width, u16 height, then width x
-- height u16 cells (a terrain pack in a/0/3/9, 0xFFFF = none); the rest of
-- the part and part 1 are kept raw-sized for step 5.

local Z = {}

local function u8(s, at) return s:byte(at + 1) or 0 end
local function u16(s, at) return u8(s, at) + u8(s, at + 1) * 256 end
local function s16(s, at) local v = u16(s, at); return v >= 32768 and v - 65536 or v end
local function u32(s, at) return u16(s, at) + u16(s, at + 2) * 65536 end

local function words(s, at, n)
  local t = {}
  for i = 0, n - 1 do t[i + 1] = u16(s, at + i * 2) end
  return t
end

-- Game Freak mini pack: 2-char tag, u16 count, count + 1 u32 offsets
function Z.unpack(s)
  if type(s) ~= "string" or #s < 8 then return nil end
  local n = u16(s, 2)
  local parts = {}
  for i = 0, n - 1 do parts[i] = s:sub(u32(s, 4 + i * 4) + 1, u32(s, 8 + i * 4)) end
  return parts, n, s:sub(1, 2)
end

Z.SIZES = { furniture = 0x14, people = 0x30, warps = 0x18, triggers = 0x18, triggers2 = 0x18 }
Z.KINDS = { "furniture", "people", "warps", "triggers", "triggers2" }

function Z.entities(s)
  local out = { furniture = {}, people = {}, warps = {}, triggers = {}, triggers2 = {} }
  if type(s) ~= "string" or #s < 12 then return out end
  local size = u32(s, 0)
  local counts = {}
  for k, kind in ipairs(Z.KINDS) do counts[kind] = u8(s, 3 + k) end
  local at = 12
  local used = 8
  for _, kind in ipairs(Z.KINDS) do
    local sz = Z.SIZES[kind]
    for i = 1, counts[kind] do
      local w = words(s, at, sz / 2)
      local rec = { words = w }
      if kind == "people" then
        rec.id, rec.model, rec.script, rec.facing, rec.x, rec.y = w[1], w[2], w[6], w[7], w[21], w[22]
      elseif kind == "warps" then
        rec.zone, rec.warp = w[1], w[2]
        rec.fx, rec.fy = w[5], w[7]
        rec.x, rec.y = math.floor(w[5] / 18), math.floor(w[7] / 18)
        rec.z = s16(s, at + 10)
      elseif kind == "triggers" or kind == "triggers2" then
        rec.id, rec.x, rec.y, rec.width, rec.height = w[1], w[7], w[8], w[9], w[10]
      end
      out[kind][i] = rec
      at = at + sz
      used = used + sz
    end
  end
  out.counts = counts
  out.size, out.consistent = size, size == used
  local scriptSize = u32(s, 4 + size)
  out.scriptSize = (4 + size + 4 + scriptSize <= #s) and scriptSize or 0
  return out
end

Z.SECTIONS = {
  { "grass", 12 }, { "tallGrass", 12 }, { "special", 3 }, { "surf", 5 }, { "rockSmash", 5 },
  { "oldRod", 3 }, { "goodRod", 3 }, { "superRod", 3 },
  { "hordeA", 5 }, { "hordeB", 5 }, { "hordeC", 5 },
}

function Z.encounters(s)
  if type(s) ~= "string" or #s < 0x0E + 4 then return nil end
  local out = { rates = {} }
  for i = 0, 0x0D do out.rates[i + 1] = u8(s, i) end
  local slot, any = 0, false
  for _, sec in ipairs(Z.SECTIONS) do
    local list = {}
    for k = 1, sec[2] do
      local at = 0x0E + slot * 4
      slot = slot + 1
      if at + 4 <= #s then
        local v = u16(s, at)
        local sp = v % 2048
        if sp > 0 then
          list[#list + 1] = { species = sp, form = math.floor(v / 2048), min = u8(s, at + 2), max = u8(s, at + 3), slot = k }
          any = true
        end
      end
    end
    if #list > 0 then out[sec[1]] = list end
  end
  return any and out or nil
end

function Z.zone(packBytes)
  local parts, n = Z.unpack(packBytes)
  -- the 2-part and the 536-part members are not zones
  if not parts or n ~= 5 or #parts[0] < 0x38 then return nil end
  local h = parts[0]
  local w = words(h, 0, math.floor(#h / 2))
  return {
    words = w,
    matrix = w[3],
    place = w[15] % 512,
    entities = Z.entities(parts[1]),
    scriptBytes = #parts[2],
    encounters = Z.encounters(parts[3]),
  }
end

function Z.matrix(packBytes)
  local parts = Z.unpack(packBytes)
  if not parts or not parts[0] or #parts[0] < 8 then return nil end
  local p = parts[0]
  local width, height = u16(p, 4), u16(p, 6)
  local cells = {}
  for i = 0, width * height - 1 do
    local v = u16(p, 8 + i * 2)
    cells[i + 1] = v ~= 0xFFFF and v or false
  end
  return { width = width, height = height, cells = cells, head = { u16(p, 0), u16(p, 2) },
           restBytes = #p - 8 - width * height * 2, part1Bytes = parts[1] and #parts[1] or 0 }
end

return Z
