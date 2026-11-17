-- OMEGA RUBY / ALPHA SAPPHIRE RECORD FORMATS, out of their GARCs.
--
-- Field names are the engine's own -- the ones src/import/Gen5Data.lua
-- writes -- so ORAS data lands in the tables the battle and menu code already
-- read. Every layout was CHECKED AGAINST THE DUMP (oras/tools/data_check.lua),
-- not taken on trust:
--
--   personal  a/1/9/5  827 x 0x50   Venusaur 80/82/83/80/100/100, Grass/Poison,
--                                   Overgrow / Chlorophyll
--   learnsets a/1/9/1  826          Bulbasaur: Tackle 1, Growl 3, Leech Seed 7
--   evolution a/1/9/2  826 x 48     Bulbasaur -> Ivysaur at 16; Eevee's eight
--   megas     a/1/9/3  826 x 24     Venusaur form 1 by Venusaurite
--   egg moves a/1/9/0  722          u16 count, then the moves
--   moves     a/1/8/9  one "WD" pack of 622 x 0x24   Pound 40/100/35 PP
--   items     a/1/9/7  776 x 0x24   Potion 300, Hyper Potion 1200
--   trainers  a/0/3/6  950 x 0x18 (trdata), a/0/3/8 their parties (trpoke),
--             a/0/3/7  280 x 0x10 per trainer class
--   TMs / HMs .code, 107 u16 moves in item-id order (Hone Claws ... Dive)

local G = {}

local function u8(s, at) return s:byte(at + 1) or 0 end
local function u16(s, at) return u8(s, at) + u8(s, at + 1) * 256 end
local function s8(s, at) local v = u8(s, at); return v >= 128 and v - 256 or v end
local function u32(s, at) return u16(s, at) + u16(s, at + 2) * 65536 end

-- Gen 6 adds FAIRY after Gen 5's seventeen (English bank 18 lists the same)
G.TYPES = { [0] = "NORMAL", "FIGHTING", "FLYING", "POISON", "GROUND", "ROCK", "BUG", "GHOST", "STEEL",
  "FIRE", "WATER", "GRASS", "ELECTRIC", "PSYCHIC", "ICE", "DRAGON", "DARK", "FAIRY" }
G.GROWTH = { [0] = "MEDIUM_FAST", "ERRATIC", "FLUCTUATING", "MEDIUM_SLOW", "FAST", "SLOW" }
G.CATEGORY = { [0] = "status", "physical", "special" }

local function bits(s, at, bytes)
  local out = {}
  for b = 0, bytes - 1 do
    local byte = u8(s, at + b)
    for k = 0, 7 do if math.floor(byte / 2 ^ k) % 2 == 1 then out[#out + 1] = b * 8 + k end end
  end
  return out
end

-- PERSONAL (0x50 bytes): Gen 5's first 0x28 bytes, then
--   28 TM/HM bits (16 bytes; bit n = machine n in the .code table's order)
--   38 type-tutor bits (u32)   3C ORAS move-tutor bits (4 x u32, 16 bytes)
function G.personal(s)
  if type(s) ~= "string" or #s < 0x50 then return nil end
  local ev = u16(s, 0x0A)
  local function evAt(k) return math.floor(ev / 4 ^ k) % 4 end
  local t1, t2 = u8(s, 6), u8(s, 7)
  local p = {
    baseStats = { hp = u8(s, 0), attack = u8(s, 1), defense = u8(s, 2), speed = u8(s, 3),
                  spatk = u8(s, 4), spdef = u8(s, 5) },
    typeIds = { t1, t2 },
    types = { G.TYPES[t1], G.TYPES[t2] },
    catchRate = u8(s, 8), stage = u8(s, 9),
    evYield = { hp = evAt(0), attack = evAt(1), defense = evAt(2), speed = evAt(3), spatk = evAt(4), spdef = evAt(5) },
    heldItems = { common = u16(s, 0x0C), rare = u16(s, 0x0E), dream = u16(s, 0x10) },
    genderRatio = u8(s, 0x12), hatchCycles = u8(s, 0x13), baseFriendship = u8(s, 0x14),
    expRate = u8(s, 0x15), growthRate = G.GROWTH[u8(s, 0x15)],
    eggGroups = { u8(s, 0x16), u8(s, 0x17) },
    abilityIds = { u8(s, 0x18), u8(s, 0x19), u8(s, 0x1A) },
    fleeRate = u8(s, 0x1B),
    formStatsIndex = u16(s, 0x1C), formSpriteIndex = u16(s, 0x1E), formCount = u8(s, 0x20),
    bodyColor = u8(s, 0x21) % 64,
    baseExp = u16(s, 0x22), height = u16(s, 0x24), weight = u16(s, 0x26),
    machineBits = bits(s, 0x28, 16),
    typeTutorBits = bits(s, 0x38, 4),
    tutorBits = bits(s, 0x3C, 16),
  }
  p.baseStats.spAttack, p.baseStats.spDefense = p.baseStats.spatk, p.baseStats.spdef
  if t2 == t1 then p.types = { G.TYPES[t1] } end
  return p
end

-- LEARNSET: { u16 move, u16 level } until 0xFFFF (Gen 5's)
function G.learnset(s)
  local out = {}
  if type(s) ~= "string" then return out end
  for at = 0, #s - 4, 4 do
    local move, level = u16(s, at), u16(s, at + 2)
    if move == 0xFFFF then break end
    out[#out + 1] = { move = move, level = level }
  end
  return out
end

-- EVOLUTIONS: eight { u16 method, u16 parameter, u16 species } (Gen 5 had seven)
function G.evolutions(s)
  local out = {}
  if type(s) ~= "string" then return out end
  for at = 0, math.min(#s, 48) - 6, 6 do
    local method, param, target = u16(s, at), u16(s, at + 2), u16(s, at + 4)
    if method ~= 0 and target ~= 0 then out[#out + 1] = { method = method, param = param, species = target } end
  end
  return out
end

-- MEGA EVOLUTIONS: three { u16 form, u16 method (1 = held item), u16 item, u16 0 }
function G.megas(s)
  local out = {}
  if type(s) ~= "string" then return out end
  for at = 0, math.min(#s, 24) - 8, 8 do
    local form, method, arg = u16(s, at), u16(s, at + 2), u16(s, at + 4)
    if method ~= 0 then out[#out + 1] = { form = form, method = method, item = arg } end
  end
  return out
end

-- EGG MOVES: u16 count, then that many u16 moves
function G.eggMoves(s)
  local out = {}
  if type(s) ~= "string" or #s < 2 then return out end
  local n = u16(s, 0)
  for k = 1, n do
    local at = k * 2
    if at + 2 > #s then break end
    out[#out + 1] = u16(s, at)
  end
  return out
end

-- MOVE (0x24 bytes): Gen 5's record except the flags, a u32 at 0x1E
function G.move(s)
  if type(s) ~= "string" or #s < 0x22 then return nil end
  local t = u8(s, 0)
  local cat = u8(s, 2)
  return {
    typeId = t, type = G.TYPES[t], class = G.CATEGORY[cat], category = G.CATEGORY[cat],
    effectClass = u8(s, 1), power = u8(s, 3), accuracy = u8(s, 4), pp = u8(s, 5),
    priority = s8(s, 6), hitsMin = u8(s, 7) % 16, hitsMax = math.floor(u8(s, 7) / 16),
    condition = u16(s, 8), conditionChance = u8(s, 0x0A), conditionKind = u8(s, 0x0B),
    turnsMin = u8(s, 0x0C), turnsMax = u8(s, 0x0D), critStage = u8(s, 0x0E), flinch = u8(s, 0x0F),
    effect = u16(s, 0x10), recoil = s8(s, 0x12), heal = u8(s, 0x13), target = u8(s, 0x14),
    statChanges = {
      { stat = u8(s, 0x15), amount = s8(s, 0x18), chance = u8(s, 0x1B) },
      { stat = u8(s, 0x16), amount = s8(s, 0x19), chance = u8(s, 0x1C) },
      { stat = u8(s, 0x17), amount = s8(s, 0x1A), chance = u8(s, 0x1D) },
    },
    flags = u32(s, 0x1E),
  }
end

-- The moves archive is one Game Freak mini pack: "WD", u16 count, then
-- count + 1 u32 offsets. Returns { [0..count-1] = record bytes }.
function G.unpackMini(s, magic)
  if type(s) ~= "string" or #s < 8 or (magic and s:sub(1, 2) ~= magic) then return nil end
  local n = u16(s, 2)
  local out = {}
  for i = 0, n - 1 do
    local a, b = u32(s, 4 + i * 4), u32(s, 8 + i * 4)
    out[i] = s:sub(a + 1, b)
  end
  return out, n
end

-- ITEM (0x24 bytes): Gen 5's layout (price stored in tens, pocket in bits
-- 7..10 of +0x08, ...); see src/import/Gen5Data.lua for every field
function G.item(s)
  if type(s) ~= "string" or #s < 0x10 then return nil end
  return {
    price = u16(s, 0) * 10, holdEffect = u8(s, 2), holdEffectParam = u8(s, 3),
    naturalGiftEffect = u8(s, 4), flingEffect = u8(s, 5), flingPower = u8(s, 6),
    naturalGiftPower = u8(s, 7), naturalGiftType = u16(s, 8) % 32,
    pocket = math.floor(u16(s, 8) / 128) % 16,
    fieldUse = u8(s, 0x0A), battleUse = u8(s, 0x0B), battlePocket = u8(s, 0x0D),
    consumable = u8(s, 0x0E), sortIndex = u8(s, 0x0F),
    battleMask = math.floor(u16(s, 8) / 2048) % 32, itemType = u8(s, 0x0D),
    partyUse = u8(s, 0x0C),
    partyUseParam = (u8(s, 0x0C) == 1 and #s >= 0x24) and s:sub(0x11, 0x24) or nil,
  }
end

-- TRAINER (trdata, 0x18 bytes)
--   00 u16 format (bit 0 moves, bit 1 held items)   02 u16 class (280 classes)
--   06 battle type (0 single, 1 double -- the Twins, ...)   07 party size
--   08 u16 items x4   10 u32 AI flags   14 healer   15 money rate   16 u16 prize item
G.BATTLE_TYPES = { [0] = "single", "double", "triple", "rotation", "horde" }
function G.trainer(s)
  if type(s) ~= "string" or #s < 0x18 then return nil end
  local fmt = u16(s, 0)
  local bt = u8(s, 6)
  return {
    hasMoves = fmt % 2 == 1, hasItems = math.floor(fmt / 2) % 2 == 1,
    class = u16(s, 2), battleType = G.BATTLE_TYPES[bt] or "single",
    doubleBattle = bt == 1 or nil, partySize = u8(s, 7),
    items = { u16(s, 8), u16(s, 0x0A), u16(s, 0x0C), u16(s, 0x0E) },
    aiFlags = u32(s, 0x10), healer = u8(s, 0x14) ~= 0, moneyRate = u8(s, 0x15),
    prizeItem = u16(s, 0x16),
  }
end

-- TRAINER PARTY (trpoke): per Pokemon { u8 IV difficulty, u8 gender/ability,
-- u16 level, u16 species, u16 form }, then u16 item if the trainer has
-- items, then four u16 moves if it has moves (Gen 5's, level now 16-bit)
function G.party(s, tr)
  local out = {}
  if type(s) ~= "string" or not tr then return out end
  local size = 8 + (tr.hasItems and 2 or 0) + (tr.hasMoves and 8 or 0)
  for i = 0, tr.partySize - 1 do
    local at = i * size
    if at + size > #s then break end
    local mon = { difficulty = u8(s, at), genderAbility = u8(s, at + 1), level = u16(s, at + 2),
                  species = u16(s, at + 4), form = u16(s, at + 6) }
    local o = at + 8
    if tr.hasItems then mon.item = u16(s, o); o = o + 2 end
    if tr.hasMoves then
      mon.moves = { u16(s, o), u16(s, o + 2), u16(s, o + 4), u16(s, o + 6) }
    end
    out[#out + 1] = mon
  end
  return out
end

-- TM / HM MOVES in .code: 107 u16 moves in the order of their item ids,
-- found by the first five (Hone Claws, Dragon Claw, Psyshock, Calm Mind,
-- Roar -- Black and White's opening too). Returns { [k] = move }, 0-based.
G.TM_SIGNATURE = string.char(0xD4, 0x01, 0x51, 0x01, 0xD9, 0x01, 0x5B, 0x01, 0x2E, 0x00)
G.MACHINE_COUNT = 107
function G.machines(code)
  if type(code) ~= "string" then return nil end
  local at = code:find(G.TM_SIGNATURE, 1, true)
  if not at then return nil end
  local out = {}
  for k = 0, G.MACHINE_COUNT - 1 do out[k] = u16(code, at - 1 + k * 2) end
  return out, at - 1
end

return G
