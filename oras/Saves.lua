-- ORAS SAVES, through the same slot registry every game uses
-- (src/core/SaveData.lua): saves/<version>/<slotId>.lua with its .bak/.tmp
-- recovery, the launcher's SAVE SLOT card (rows, active slot, rename,
-- delete to saves/<version>/deleted/, backups, cloud sync) -- the way
-- src/zelda/ZeldaSaves.lua does it for Zelda. The file is our own story
-- table (oras/Runtime.lua Host:storyTable), never cartridge save data.
--
-- Before this (until 2026-11-27) the story lived in one flat file per game,
-- oras_story_<version>.lua in the save dir: Saves.migrate copies it into the
-- active slot once (only into an EMPTY slot) and keeps the old file renamed
-- to oras_story_<version>.lua.bak.

local GameVersion = require("src.core.GameVersion")

local Saves = {}

Saves.LEGACY = "oras_story_%s.lua"
Saves.FORMAT = 1

local function SaveData() return require("src.core.SaveData") end

-- The launcher's row text (SaveData.slotSummary hook): name, play time,
-- the place saved in, Pokedex count (Pokemon caught so far).
function Saves.summary(save, version)
  if type(save) ~= "table" then return nil, nil end
  -- the story keeps playSeconds; the engine's reader looks for playTime
  local t = math.floor(tonumber(save.playSeconds) or SaveData().playSeconds(save))
  local timeText = ("%d:%02d"):format(math.floor(t / 3600), math.floor(t / 60) % 60)
  local place = type(save.summary) == "table" and save.summary.place or nil
  local line = place and (tostring(place) .. " - " .. timeText) or timeText
  local name = type(save.player) == "table" and save.player.name or nil
  return name and tostring(name) or nil, {
    line = line, timeText = timeText,
    badges = tonumber(save.badges) or 0,
    dexCount = type(save.summary) == "table" and tonumber(save.summary.dex) or 0,
  }
end

-- The active slot id, creating slot1 when the game has none yet.
function Saves.activeSlot(version)
  local SD = SaveData()
  local id = SD.activeSlot(version)
  if not id then
    id = SD.createSlot(version)
    if id then SD.setActiveSlot(version, id) end
  end
  return id
end

-- The story table in a slot, or nil (an empty slot = NEW GAME only).
function Saves.load(version, slotId)
  local SD = SaveData()
  slotId = slotId or Saves.activeSlot(version)
  if not slotId then return nil end
  for _, row in ipairs(SD.listSlots(version) or {}) do
    if row.id == slotId and not row.exists then return nil, slotId end
  end
  local main = "saves/" .. version .. "/" .. slotId .. ".lua"
  local fs = SD.persistenceFs()
  local ok, data = pcall(require("src.core.SaveSafety").loadBest, fs, main, main .. ".bak", nil)
  if ok and type(data) == "table" and tonumber(data.zone) then return data, slotId end
  return nil, slotId
end

-- Write a story table into a slot (atomic, the previous copy kept). ok, err.
function Saves.write(version, slotId, tbl)
  assert(GameVersion.isOras(version), "not an ORAS version")
  if type(tbl) ~= "table" then return false, "no story table" end
  slotId = slotId or Saves.activeSlot(version)
  if not slotId then return false, "no save slot" end
  -- the stamp SaveSafety.looksLikeSave accepts (a save, not a stray table)
  tbl.oras = { version = version, format = Saves.FORMAT }
  tbl.savedAt = os.time()
  return SaveData().writeSlot(version, slotId, tbl)
end

-- The game's own DELETE prompt (Up + B + X on the title): the slot is
-- moved to saves/<version>/deleted/ like the launcher's Delete, and a fresh
-- empty slot takes its place as the active one.
function Saves.erase(version, slotId)
  local SD = SaveData()
  slotId = slotId or SD.activeSlot(version)
  if not slotId then return true end
  local ok, err = SD.deleteSlot(version, slotId)
  if not ok then return false, err end
  local id = SD.createSlot(version)
  if id then SD.setActiveSlot(version, id) end
  return true
end

-- the old flat story file, read as plain data (no globals)
local function readLegacy(path)
  if not (love.filesystem.getInfo(path)) then return nil end
  local src = love.filesystem.read(path)
  if not src then return nil end
  local fn = (loadstring or load)(src)
  if not fn then return nil end
  if setfenv then setfenv(fn, {}) end
  local ok, st = pcall(fn)
  if ok and type(st) == "table" and tonumber(st.zone) then return st end
  return nil
end

-- Once per game: the old oras_story_<version>.lua into the active slot
-- when that slot is empty; the old file stays as .bak. Returns the slot's
-- story when it moved one, else nil.
function Saves.migrate(version)
  local path = Saves.LEGACY:format(tostring(version))
  local st = readLegacy(path)
  if not st then return nil end
  local slot = Saves.activeSlot(version)
  if Saves.load(version, slot) then return nil end
  local ok = Saves.write(version, slot, st)
  if not ok then return nil end
  local src = love.filesystem.read(path)
  if src and love.filesystem.write(path .. ".bak", src) then love.filesystem.remove(path) end
  return st
end

return Saves
