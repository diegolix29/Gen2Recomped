-- ORAS extractor: the 3DS counterpart of src/import/RomExtractorGen5.lua.
-- Reads the player's decrypted dump through oras/ctr and writes the private
-- cache the port plays from (data/generated/*.lua under the version's cache
-- prefix). Stages are added one roadmap step at a time (oras/README.md);
-- the launcher does not call this until the port is importable.
--
--   local X = require("oras.Extract")
--   local x = assert(X.new(dumpPath, "alphasapphire", { lang = "en" }))
--   x:run()          -- every stage written so far
--   x:close()
--
-- opts.write(name, value) overrides where a table goes (offline tools write
-- to a folder of their own); the default is LuaWriter under data/generated/,
-- the same call the DS extractors make. opts.progress(stage, total, name)
-- is the launcher's progress hook.

local Rom = require("oras.ctr.Rom")
local GARC = require("oras.ctr.GARC")
local Text = require("oras.text.Gen6Text")
local D = require("oras.data.Gen6Data")

local X = {}
X.__index = X

X.STAGES = { "text", "species", "moves", "items", "trainers", "zones", "constants" }

-- Archives (oras/docs/romfs-census.md; layouts in oras/data/Gen6Data.lua)
X.PATH = {
  personal = "a/1/9/5", learnsets = "a/1/9/1", evolutions = "a/1/9/2",
  megas = "a/1/9/3", eggMoves = "a/1/9/0", moves = "a/1/8/9", items = "a/1/9/7",
  trainerData = "a/0/3/6", trainerClass = "a/0/3/7", trainerParty = "a/0/3/8",
  zones = "a/0/1/3", matrices = "a/0/4/0",
}

-- Game-text banks, found by looking (the same numbers in every language):
-- 98 begins "Bulbasaur", 14 "Pound" (16 its descriptions), 114 "Master
-- Ball" (115 plurals, 117 descriptions), 37 "Stench" (36 descriptions),
-- 51 "Hardy", 18 "Normal" ... "Fairy", 21 "Pokemon Trainer", "Youngster"
-- (280 lines = the class records), 22 the trainers ("Brendan"; 950 lines =
-- trdata), 90 the places ("Littleroot Town" at 170), 6 / 7 the two
-- versions' dex entries, 2 the categories ("Seed Pokemon").
X.BANK = {
  species = 98, dexCategory = 2, dexEntry = { omegaruby = 6, alphasapphire = 7 },
  move = 14, moveDescription = 16, item = 114, itemPlural = 115, itemDescription = 117,
  ability = 37, abilityDescription = 36, nature = 51, typeName = 18,
  trainerClass = 21, trainer = 22, place = 90,
}
X.SPECIES_COUNT = 721

-- What a finished import must have written (RomImporter.requiredFiles).
X.REQUIRED = {
  "data/generated/text.lua", "data/generated/oras_text.lua",
  "data/generated/pokemon.lua", "data/generated/oras_forms.lua",
  "data/generated/moves.lua", "data/generated/items.lua",
  "data/generated/trainers.lua", "data/generated/oras_constants.lua",
  "data/generated/oras_zones.lua", "data/generated/oras_encounters.lua",
  "data/generated/oras_matrices.lua",
}

function X.new(dumpPath, version, opts)
  opts = opts or {}
  local src, err = Rom.fileSource(dumpPath)
  if not src then return nil, err end
  local rom, why = Rom.open(src)
  if not rom then
    if src.close then src.close() end
    return nil, why
  end
  local lang = opts.lang or "en"
  if not Text.archives(lang) then
    if src.close then src.close() end
    return nil, "unknown text language " .. tostring(lang)
  end
  return setmetatable({ src = src, rom = rom, version = version, lang = lang,
    progress = opts.progress, writer = opts.write, stage = 0, wrote = {},
    reports = {}, _garc = {}, _banks = {} }, X)
end

function X:close()
  if self.src and self.src.close then self.src.close() end
  self.src, self.rom = nil, nil
end

function X:beginStage(name)
  self.stage = self.stage + 1
  if self.progress then self.progress(self.stage - 1, #X.STAGES, name, 0, 1) end
end

function X:write(name, value)
  if self.writer then
    self.writer(name, value)
  else
    require("src.import.LuaWriter").write("data/generated/" .. name .. ".lua", value)
  end
  self.wrote[#self.wrote + 1] = name
end

function X:garc(key)
  if self._garc[key] then return self._garc[key] end
  local g = assert(GARC.open(self.rom, X.PATH[key] or key))
  self._garc[key] = g
  return g
end

-- a decoded game-text bank of the chosen language (cached)
function X:bank(n)
  if self._banks[n] ~= nil then return self._banks[n] or nil end
  local gamePath = Text.archives(self.lang)
  local b = Text.bank((self:garc(gamePath):member(n))) or false
  self._banks[n] = b
  return b or nil
end

function X:string(bank, index)
  local b = self:bank(bank)
  return b and b[index]
end

-- TEXT: every bank of the chosen language's game and story archives.
--   oras_text = { lang, game = { [bank] = { [line] = "..." } }, story = {...} }
--   text      = { TEXT_G6S_bbbb_lllll = "...", TEXT_G6T_... = "..." }
-- The flat table is what the engine's text lookups read (the Gen 5 shape).
function X:extractText()
  self:beginStage("text")
  local gamePath, storyPath = Text.archives(self.lang)
  local out = { lang = self.lang, game = {}, story = {} }
  local flat, lines, banks = {}, 0, 0
  for _, which in ipairs({ "game", "story" }) do
    local g = self:garc(which == "game" and gamePath or storyPath)
    for b = 0, g.count - 1 do
      local bank = Text.bank((g:member(b)))
      if bank then
        banks = banks + 1
        out[which][b] = bank
        if which == "game" then self._banks[b] = bank end
        for i, s in pairs(bank) do
          flat[Text.label(which == "game" and "system" or "story", b, i)] = s
          lines = lines + 1
        end
      end
    end
  end
  self:write("oras_text", out)
  self:write("text", flat)
  self.reports.text = { lang = self.lang, banks = banks, lines = lines }
  return out
end

-- SPECIES: personal + learnset + evolutions + Megas + egg moves + names.
-- 1..721 are the species; 722.. the extra forms, reached through each
-- species' formStatsIndex (written to oras_forms, as Gen 5 does).
function X:extractSpecies()
  self:beginStage("species")
  local personal, learn, evo = self:garc("personal"), self:garc("learnsets"), self:garc("evolutions")
  local mega, egg = self:garc("megas"), self:garc("eggMoves")
  local dexBank = X.BANK.dexEntry[self.version] or X.BANK.dexEntry.omegaruby
  local function fill(p, idx)
    if idx < learn.count then p.learnset = D.learnset((learn:member(idx))) end
    if idx < evo.count then p.evolutions = D.evolutions((evo:member(idx))) end
    if idx < mega.count then
      local m = D.megas((mega:member(idx)))
      if #m > 0 then p.megas = m end
    end
    return p
  end
  local out, forms = {}, {}
  for id = 0, X.SPECIES_COUNT do
    local p = D.personal((personal:member(id)))
    if p then
      p.id, p.dex = id, id
      p.name = self:string(X.BANK.species, id)
      p.category = self:string(X.BANK.dexCategory, id)
      p.dexEntry = self:string(dexBank, id)
      if id < egg.count then p.eggMoves = D.eggMoves((egg:member(id))) end
      out[id] = fill(p, id)
    end
  end
  local formRows = 0
  for id = X.SPECIES_COUNT + 1, personal.count - 1 do
    local p = D.personal((personal:member(id)))
    if p then p.id = id; forms[id] = fill(p, id); formRows = formRows + 1 end
  end
  -- which species and form number each form row belongs to
  local owned = 0
  for id, p in pairs(out) do
    if p.formCount > 1 and p.formStatsIndex > 0 then
      for f = 1, p.formCount - 1 do
        local row = forms[p.formStatsIndex + f - 1]
        if row and not row.species then row.species, row.form = id, f; owned = owned + 1 end
      end
    end
  end
  self:write("pokemon", out)
  self:write("oras_forms", forms)
  self._pokemon = out
  self.reports.species = { species = X.SPECIES_COUNT, forms = formRows, formsOwned = owned }
  return out
end

function X:extractMoves()
  self:beginStage("moves")
  local records, n = D.unpackMini((self:garc("moves"):member(0)), "WD")
  assert(records, "the moves pack is not a WD pack")
  local out = {}
  for id = 0, n - 1 do
    local m = D.move(records[id])
    if m then
      m.id = id
      m.name = self:string(X.BANK.move, id)
      m.description = self:string(X.BANK.moveDescription, id)
      out[id] = m
    end
  end
  self:write("moves", out)
  self.reports.moves = { moves = n }
  return out
end

-- ITEMS, and the TM / HM table out of .code stamped as `machine` on the
-- 107 machine items, matched in item-id order (TM01 = 328 ... HM07 = 737)
function X:extractItems()
  self:beginStage("items")
  local arc = self:garc("items")
  local out = {}
  for id = 0, arc.count - 1 do
    local it = D.item((arc:member(id)))
    if it then
      it.id = id
      it.name = self:string(X.BANK.item, id)
      it.plural = self:string(X.BANK.itemPlural, id)
      it.description = self:string(X.BANK.itemDescription, id)
      out[id] = it
    end
  end
  local machineIds = {}
  for id = 0, arc.count - 1 do
    local nm = out[id] and out[id].name
    if nm and nm:match("^[TH]M%d+$") then machineIds[#machineIds + 1] = id end
  end
  local list = D.machines(self.rom:code())
  local placed = 0
  if list and #machineIds == D.MACHINE_COUNT then
    for k, id in ipairs(machineIds) do
      local nm = out[id].name
      out[id].machine = { move = list[k - 1], index = k - 1, hm = nm:sub(1, 2) == "HM" or nil,
                          number = tonumber(nm:match("%d+")) }
      placed = placed + 1
    end
  end
  self:write("items", out)
  self.reports.items = { items = arc.count, machines = placed }
  return out
end

function X:extractTrainers()
  self:beginStage("trainers")
  local data, party = self:garc("trainerData"), self:garc("trainerParty")
  local out = {}
  for id = 0, data.count - 1 do
    local tr = D.trainer((data:member(id)))
    if tr then
      tr.id = id
      tr.name = self:string(X.BANK.trainer, id)
      tr.className = self:string(X.BANK.trainerClass, tr.class)
      tr.party = D.party((party:member(id)), tr)
      out[id] = tr
    end
  end
  self:write("trainers", out)
  self.reports.trainers = { trainers = data.count }
  return out
end

-- ZONES: every zone's header, people / warps / triggers and wild
-- encounters (oras_zones), the encounters again by zone in a flat table
-- (oras_encounters), and the map matrices (oras_matrices).
function X:extractZones()
  self:beginStage("zones")
  local Z = require("oras.data.Gen6Zones")
  local zo, mm = self:garc("zones"), self:garc("matrices")
  local zones, enc, mats = {}, {}, {}
  local counted, consistent, withEnc = 0, 0, 0
  for z = 0, zo.count - 1 do
    local zone = Z.zone((zo:member(z)))
    if zone then
      zone.id = z
      zone.placeName = self:string(X.BANK.place, zone.place)
      zones[z] = zone
      counted = counted + 1
      if zone.entities.consistent then consistent = consistent + 1 end
      if zone.encounters then
        enc[z] = zone.encounters
        enc[z].place, enc[z].placeName = zone.place, zone.placeName
        withEnc = withEnc + 1
      end
    end
  end
  for m = 0, mm.count - 1 do mats[m] = Z.matrix((mm:member(m))) end
  self:write("oras_zones", zones)
  self:write("oras_encounters", enc)
  self:write("oras_matrices", mats)
  self.reports.zones = { zones = counted, consistent = consistent, encounters = withEnc,
                         matrices = mm.count }
  return zones
end

-- CONSTANTS: the name lists the menus and the battle print by index
function X:extractConstants()
  self:beginStage("constants")
  local function list(bank)
    local t = {}
    for i, s in pairs(self:bank(bank) or {}) do t[i] = s end
    return t
  end
  local out = {
    types = D.TYPES, typeNames = list(X.BANK.typeName),
    abilities = list(X.BANK.ability), abilityDescriptions = list(X.BANK.abilityDescription),
    natures = list(X.BANK.nature), places = list(X.BANK.place),
    trainerClasses = list(X.BANK.trainerClass),
  }
  self:write("oras_constants", out)
  return out
end

function X:run()
  self:extractText()
  self:extractSpecies()
  self:extractMoves()
  self:extractItems()
  self:extractTrainers()
  self:extractZones()
  self:extractConstants()
  return self.reports
end

return X
