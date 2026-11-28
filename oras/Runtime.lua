-- THE ORAS RUNTIME: what runs when the player presses Play on Omega Ruby /
-- Alpha Sapphire (engine "oras"). main.lua's bootGame hands the version here
-- the way it hands Zelda to src/zelda/ZeldaRuntime.lua, and forwards every
-- LOVE callback to the object `boot` returns.
--
-- Step 5 (oras/README.md): the field in 3D -- the zone's map matrix baked
-- from the player's dump (oras/gfx/Terrain.lua), the player walking on it
-- (oras/field/Field.lua), warps between zones and matrices, the zone name,
-- and wild encounters rolled from the real tables (shown as a message until
-- battles exist, step 7). No scripts, people, menus or saves yet.
--
-- Controls: the engine's own Input bindings (arrows / D-pad move, B held
-- runs, A closes a message), Escape or the guide button back to the launcher.

local Input = require("src.core.Input")
local GameVersion = require("src.core.GameVersion")

local R = {}
local Host = {}
Host.__index = Host
-- the callbacks main.lua forwards that this runtime does not need: named
-- no-ops. NOT a catch-all __index: main.lua probes optional fields
-- (Game.capturePath, Game.speedOverride ...) and must get nil for them, and
-- the host's own data fields (self.field) must read nil until set.
for _, k in ipairs({ "load", "resize", "focus", "visible", "wheelmoved",
                     "mousereleased", "mousemoved", "touchmoved",
                     "touchreleased", "joystickadded", "joystickremoved", "restartWithMods",
                     "onResume", "recenterLookPointer" }) do
  Host[k] = function() end
end

R.DT = 1 / 60
R.START_ZONE = 6                   -- Littleroot Town
R.FOV = math.rad(30)
R.PITCH = math.rad(48)
R.DIST = 420
-- camera modes, stepped with V / SELECT like the Gen 4 / 5 VOXEL key
-- (overhead -> 1ST -> 3RD): the ORAS overhead camera, the eye in the
-- player's head, a boom behind them. In 1ST / 3RD, Q / E or the right stick
-- turn the view and the D-pad walks relative to it.
-- The same ladder as the Gen 4 / 5 VOXEL key (Terrarium mod VoxelState
-- HOTKEY_ORDER: OFF, 15, 35, 50, 75, 1ST, 3RD): here "overhead" is ORAS's
-- own camera, then the orbit tilted 15 / 35 / 50 / 75 degrees back from
-- straight down, then the eye (1ST) and the boom (3RD).
R.CAM_ORDER = { "overhead", "tilt15", "tilt35", "tilt50", "tilt75", "first", "third" }
R.TILT = { tilt15 = 15, tilt35 = 35, tilt50 = 50, tilt75 = 75 }
-- 1ST / 3RD look, the mod's FirstPerson numbers: pitch below horizontal
-- (positive looks down), mouse / stick rates
R.PITCH_DOWN, R.PITCH_UP, R.PITCH_DEFAULT = math.rad(70), -math.rad(50), math.rad(10)
R.MOUSE_SENS, R.STICK_YAW, R.STICK_PITCH = 0.0032, 3.5, 2.4
R.THIRD_DIST, R.THIRD_HEIGHT, R.EYE_HEIGHT = 120, 70, 30
R.YAW = { down = 0, right = math.pi / 2, up = math.pi, left = -math.pi / 2 }
R.CARDINAL = { [0] = "down", "right", "up", "left" }
R.WRAP = { [0] = "clamp", [1] = "clampzero", [2] = "repeat", [3] = "mirroredrepeat" }
R.FORMAT = {
  { "VertexPosition", "float", 3 },
  { "VertexTexCoord", "float", 2 },
  { "VertexColor", "float", 4 },
}

local SHADER = [[
uniform mat4 vp;
uniform mat4 model;
#ifdef VERTEX
vec4 position(mat4 t, vec4 p) { return vp * (model * p); }
#endif
#ifdef PIXEL
vec4 effect(vec4 color, Image tex, vec2 uv, vec2 sc) {
  vec4 c = Texel(tex, uv) * color;
  if (c.a < 0.5) discard;
  return vec4(c.rgb, 1.0);
}
#endif
]]
R.SHADER = SHADER

local function mat4() return require("oras.gfx.Mat4") end

-- ------------------------------------------------------------ cache

local function cacheRead(version, rel)
  local CacheFs = require("src.import.CacheFs")
  local saved = CacheFs.prefix
  CacheFs.prefix = GameVersion.cachePrefix(version)
  local ok, s = pcall(CacheFs.read, rel)
  CacheFs.prefix = saved
  return ok and s or nil
end

local function cacheTable(version, name)
  local s = cacheRead(version, "data/generated/" .. name .. ".lua")
  if not s then return nil end
  local chunk = loadstring(s)
  return chunk and chunk() or nil
end

-- ------------------------------------------------------------ boot

function R.boot(version)
  local self = setmetatable({}, Host)
  self.FORMAT = R.FORMAT
  self.version = version
  self.info = GameVersion.info(version) or {}
  self.acc = 0
  GameVersion.set(version)
  Input:init()
  pcall(function()
    local opts = require("src.core.SaveData").loadOptions and require("src.core.SaveData").loadOptions()
    if opts and opts.bindings then Input:applyBindings(opts.bindings) end
  end)
  Input:setButtonMode(1)
  pcall(function() love.window.setTitle((self.info.displayName or version) .. " (RetroRecomped, ORAS pre-alpha)") end)
  self.font = love.graphics.newFont(16)
  self.small = love.graphics.newFont(12)
  self.status = "Opening the dump..."
  -- the first load draws black (Host:_drawTop), like the other games' Play
  self.firstLoad = true
  self.job = coroutine.create(function() self:_load(); self.firstLoad = nil end)
  return self
end

function Host:_fail(what, err)
  self.error = ("ORAS %s failed:\n%s"):format(what, tostring(err))
  print(self.error)
end

function Host:_load()
  local Import = require("oras.Import")
  local path = Import.dumpPath(self.version) or os.getenv("ORAS_DUMP")
  if not path then error("no dump path in the cache: re-import the game", 0) end
  local Rom = require("oras.ctr.Rom")
  local src = assert(Rom.fileSource(path))
  self.src = src
  self.rom = assert(Rom.open(src))
  coroutine.yield()
  self.status = "Reading the zones..."
  local data = {
    zones = cacheTable(self.version, "oras_zones"),
    encounters = cacheTable(self.version, "oras_encounters"),
    pokemon = cacheTable(self.version, "pokemon"),
    moves = cacheTable(self.version, "moves"),
    trainers = cacheTable(self.version, "trainers"),
    items = cacheTable(self.version, "items"),
  }
  self.data = data
  self.party, self.bag, self.box = {}, {}, {}
  -- the engine's options (the shared options file, every generation's keys)
  self:applyOptions(require("oras.ui.Menu").loadOptions())
  local k = cacheTable(self.version, "oras_constants")
  data.places = k and k.places
  if not data.zones then error("the ORAS cache has no zones: re-import the game", 0) end
  -- caches imported before the matrix fix stored header word 1: take word 2
  -- from the raw words they carry, so no re-import is needed
  for _, zone in pairs(data.zones) do
    if zone.words and zone.words[3] then zone.matrix = zone.words[3] end
  end
  coroutine.yield()
  self.status = "Indexing area textures..."
  require("oras.gfx.Terrain").areaIndex(self.rom)
  coroutine.yield()
  -- the game's own font (a/1/6/7) for every window and menu
  self.status = "Reading the font..."
  local okF, font = pcall(require("oras.text.Cfnt").load, self.rom)
  if okF and font then require("oras.ui.Text").setFont(font) end
  -- the game's own UI layouts (step 8: oras/ui/Ui.lua, loaded when shown)
  require("oras.ui.Ui").init(self.rom)
  coroutine.yield()
  -- Brendan by default; OPTIONS -> PLAYER (or ORAS_PLAYER=female) for May
  local players = require("oras.gfx.Character").players(self.rom)
  self.players = players
  self.playerMember = self.playerFemale and players.female or players.male
  self.field = require("oras.field.Field").new(data, nil)
  -- step 6: people's events run from the zone scripts (pack part 2), their
  -- messages from the zone's story bank (header word 3) in English
  local GARC = require("oras.ctr.GARC")
  local Z = require("oras.data.Gen6Zones")
  local Text = require("oras.text.Gen6Text")
  local zonePack = GARC.open(self.rom, "a/0/1/3")
  local gamePath, storyPath = Text.archives("en")
  local story = storyPath and GARC.open(self.rom, storyPath)
  local game = gamePath and GARC.open(self.rom, gamePath)
  -- the OPTIONS screen's own words: game text bank 93 (CONFIRM, QUIT,
  -- TEXT SPEED / SLOW / NORMAL / FAST, BATTLE EFFECTS / ON / OFF, BATTLE
  -- STYLE / SWITCH / SET, each with its description line)
  pcall(function() self.optionText = Text.bank(game:member(93)) end)
  -- the X menu's words (bank 133: POKeMON, POKeDEX, BAG, {player}, SAVE,
  -- OPTIONS)
  pcall(function() self.menuText = Text.bank(game:member(133)) end)
  -- any game text bank, decoded once (the boot / intro: 118 Birch, 38 the
  -- CONTINUE plate, 39 the name entry, 123 PRESS START)
  local gameBanks = {}
  self.gameText = function(bank)
    if not game then return nil end
    if gameBanks[bank] == nil then
      local ok, t = pcall(function() return Text.bank(game:member(bank)) end)
      gameBanks[bank] = (ok and t) or false
    end
    return gameBanks[bank] or nil
  end
  local banks = {}
  local itemNames
  local shared = GARC.open(self.rom, "a/0/2/9")
  local female = self.playerFemale
  self.field.events = require("oras.script.Events").new({
    log = self.field.log,
    player = { name = self.playerName or (female and "May" or "Brendan"), female = female },
    script = function(zoneId)
      local bytes = zonePack and zonePack:member(zoneId)
      local parts = bytes and Z.unpack(bytes)
      return parts and parts[2]
    end,
    lines = function(bank)
      if bank == nil or not story then return nil end
      if banks[bank] == nil then banks[bank] = Text.bank(story:member(bank)) or false end
      return banks[bank] or nil
    end,
    sfx = function(name) self:sfx(name) end,
    -- events no zone main switches on (10591, 10600 ...): shared scripts
    shared = function(m) return shared and shared:member(m) end,
    sharedCount = function() return shared and shared.count or 0 end,
    -- {VAR} fills: item names = game text member 114 (17 = Potion)
    names = function(kind, id)
      if kind ~= "item" or not game then return nil end
      if itemNames == nil then itemNames = Text.bank(game:member(114)) or false end
      return itemNames and itemNames[id] or nil
    end,
    -- step 7: Birch's bag and the party (oras/battle/Battle.lua records)
    speciesName = function(id)
      local sp = data.pokemon and data.pokemon[id]
      return sp and sp.name or nil
    end,
    giveMon = function(species, level)
      if not (data.pokemon and data.moves) then return end
      local mon = require("oras.battle.Battle").newMon(data, species, level)
      self.party[#self.party + 1] = mon
      local sp = data.pokemon[species]
      self.toast, self.toastT = ("%s joined your party!"):format(sp and sp.name or "?"), 2.5
    end,
    -- the bag (oras/ui/Menu.lua): addItem natives, item counts
    addItem = function(id, n) self:addItem(id, n) end,
    itemCount = function(id) return self.bag[id] or 0 end,
    -- where the field camera is now (a script's camera move starts there)
    currentCamera = function() return self.lastCam end,
  })
  self.sharedPack = shared
  -- STORY PROGRESS: saved works / flags + where the player stands, written
  -- after every script that ran (the launcher's active save slot,
  -- oras/Saves.lua); none = a
  -- new game, whose Littleroot scene (work 0x4082 = 0) is the moving truck
  self.field.onEventEnd = function(f) self:autoSave() end
  -- the cartridge's start: title screen, main menu, a new game's intro
  -- (oras/demo/Boot.lua); ORAS_ZONE (a test aid) still drops straight into
  -- the field
  if os.getenv("ORAS_ZONE") then return self:newStory() end
  self.boot = require("oras.demo.Boot").new(self)
end

-- CONTINUE: the saved story (works / flags, party, bag, where the player
-- stood, their name and form)
function Host:continueStory(st)
  st = st or self:loadStory()
  if not st then return self:newStory() end
  do
    if type(st.player) == "table" then self:setPlayer(st.player.name, st.player.female and true or false) end
    self.field.events:setStory(st)
    self.party = type(st.party) == "table" and st.party or {}
    self.bag = type(st.bag) == "table" and st.bag or {}
    self.box = type(st.box) == "table" and st.box or {}
    self.playSeconds = tonumber(st.playSeconds) or 0
    -- a story saved past Birch's bag (work 0x4076 >= 3) with no Pokemon:
    -- the first step-7 build missed the bag's native. Pick now, then the
    -- Poochyena battle the bag leads into.
    local ev = self.field.events
    if #self.party == 0 and (ev.works[0x4076] or 0) >= 3 then
      ev:openStarterPick(function()
        local fb = ev.FIRST_BATTLE
        ev.app = { kind = "battle" }
        ev.battleRequest = { species = fb.species, form = 0, level = fb.level, noRun = true, scripted = true }
      end)
    end
    self.field.log[#self.field.log + 1] = ("story loaded: zone %s at %s,%s"):format(tostring(st.zone), tostring(st.x), tostring(st.z))
    self.field:go(st.zone, st.x, st.z)
  end
end

-- NEW GAME, after Birch's intro: the name and form picked there, a fresh
-- story, Littleroot (whose arrival scene plays from the game's script)
function Host:startNewGame(name, female)
  self:setPlayer(name, female)
  -- the truck (oras/field/Truck.lua) places the player again
  self.truckPlaced, self.truckArrive = nil, nil
  self.playSeconds = 0
  self:newStory()
  self:autoSave()
end

-- the player's name and form: the field model, the scripts' {VAR1}
function Host:setPlayer(name, female)
  if name and name ~= "" then self.playerName = name end
  if female ~= nil and female ~= self.playerFemale then
    self.playerFemale = female
    if self.players then
      self.playerMember = female and self.players.female or self.players.male
      self.chars = {}
    end
  end
  local ev = self.field and self.field.events
  if ev and ev.opts.player then
    ev.opts.player.name = self.playerName or (self.playerFemale and "May" or "Brendan")
    ev.opts.player.female = self.playerFemale
  end
end

-- the field's shader (characters in the intro's sets too)
function Host:fieldShader()
  if self.shader == nil then
    local ok, sh = pcall(love.graphics.newShader, SHADER)
    self.shader = ok and sh or nil
  end
  return self.shader
end

-- heavy work for the boot screens: run in the loading coroutine (queued
-- when one is already running -- Boot.new is called from inside one)
function Host:runJob(fn, status)
  self.jobQueue = self.jobQueue or {}
  self.jobQueue[#self.jobQueue + 1] = { fn = fn, status = status }
end

-- saves: the launcher's save slots (oras/Saves.lua); the old flat
-- oras_story_<version>.lua moves into the active slot once

-- a Lua literal of plain data (numbers, strings, booleans, nested tables):
-- the party in the story file
function R.literal(v, indent)
  local t = type(v)
  if t == "number" then return (v == math.floor(v)) and ("%d"):format(v) or ("%.17g"):format(v) end
  if t == "string" then return ("%q"):format(v) end
  if t == "boolean" then return tostring(v) end
  if t ~= "table" then return "nil" end
  indent = indent or ""
  local inner = indent .. "  "
  local parts, n = {}, #v
  for i = 1, n do parts[#parts + 1] = inner .. R.literal(v[i], inner) end
  local keys = {}
  for k in pairs(v) do
    if not (type(k) == "number" and k >= 1 and k <= n and k == math.floor(k)) then keys[#keys + 1] = k end
  end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  for _, k in ipairs(keys) do
    local key = (type(k) == "string" and k:match("^[%a_][%w_]*$")) and k or ("[" .. R.literal(k) .. "]")
    parts[#parts + 1] = inner .. key .. " = " .. R.literal(v[k], inner)
  end
  if #parts == 0 then return "{}" end
  return "{\n" .. table.concat(parts, ",\n") .. ",\n" .. indent .. "}"
end


-- a new game: clear the story, run the new-game flag setup, start in Littleroot
function Host:newStory()
  local f = self.field
  local ev = f.events
  ev:setStory(nil)
  self.party, self.bag, self.box = {}, {}, {}
  self.battleView, self.menu = nil, nil
  ev.app, ev.battleRequest, ev.choice = nil, nil, nil
  ev.override, ev.vm, ev.stack, ev.pages, ev.text, ev.moves = {}, nil, {}, nil, nil, {}
  local ng = ev.NEW_GAME
  local common = require("oras.ctr.GARC").open(self.rom, ng.archive)
  local ok, err = pcall(ev.newGame, ev, common and common:member(ng.member))
  if not ok then f.log[#f.log + 1] = "new game script failed: " .. tostring(err) end
  f:start(tonumber(os.getenv("ORAS_ZONE") or "") or R.START_ZONE)
end

-- the bag: { [item id] = count }
function Host:addItem(id, n)
  if not id or id <= 0 then return end
  self.bag[id] = math.max(0, (self.bag[id] or 0) + (n or 1))
  if self.bag[id] == 0 then self.bag[id] = nil end
end

function Host:itemName(id)
  local it = self.data and self.data.items and self.data.items[id]
  return it and it.name or ("item " .. tostring(id))
end

Host.NATURES = { [0] = "Hardy", "Lonely", "Brave", "Adamant", "Naughty", "Bold", "Docile", "Relaxed", "Impish",
  "Lax", "Timid", "Hasty", "Serious", "Jolly", "Naive", "Modest", "Mild", "Quiet", "Bashful", "Rash", "Calm",
  "Gentle", "Sassy", "Careful", "Quirky" }
function Host:natureName(n) return Host.NATURES[n or 0] or "?" end

-- the engine's options, as this runtime uses them (OPTIONS screen and boot):
-- game speed, video mode, frame cap, text speed, battle effects, player
Host.TEXT_CPS = { [5] = 30, [3] = 60, [1] = 0 }   -- characters a second; 0 = at once
function Host:applyOptions(opts)
  opts = opts or {}
  self.options = opts
  -- the engine's option rows and SecondScreen read game.save.options
  self.save = self.save or {}
  self.save.options = opts
  -- CAM TILT (the dual-screen camera row): CARTRIDGE = the ORAS camera,
  -- an angle = an overhead view leaned that far, FIRST / THIRD PERSON
  pcall(function()
    local chosen = require("src.render.Gen4Camera").sync(self)
    if chosen == "first" or chosen == "third" then self.camMode = chosen
    elseif type(chosen) == "number" then self.camMode, self.camTiltDeg = "custom", chosen
    elseif chosen == "cartridge" and (self.camMode == "custom") then self.camMode = "overhead" end
  end)
  -- 3D RES: the 3D view rendered at this multiple and drawn down
  pcall(function()
    local scale = require("src.render.Gen4Ground").syncRenderScale(self)
    self.renderScale = tonumber(scale) or 1
  end)
  pcall(function() require("oras.audio.Music").setLevel(opts.musicVol or 7) end)
  pcall(function() require("oras.audio.Sfx").setLevel(opts.sfxVol or 7) end)
  pcall(function() require("oras.audio.Cry").setLevel(opts.sfxVol or 7) end)
  self.speed = tonumber(opts.speed) or 1
  self.textCps = Host.TEXT_CPS[tonumber(opts.textSpeed) or 3] or 60
  pcall(function() require("src.core.VideoMode").applyOptions(opts) end)
  pcall(function() require("src.core.FrameCap").applyOptions(opts) end)
  local female = opts.orasPlayer == "female" or (opts.orasPlayer == nil and os.getenv("ORAS_PLAYER") == "female")
  -- the form picked in Birch's intro (saved in the story) stands until the
  -- PLAYER option itself is changed
  local want = opts.orasPlayer or os.getenv("ORAS_PLAYER") or "male"
  local changed = want ~= self.appliedPlayerOption
  self.appliedPlayerOption = want
  if self.playerName and not changed then female = self.playerFemale end
  if female ~= self.playerFemale then
    self.playerFemale = female
    if self.players then
      self.playerMember = female and self.players.female or self.players.male
      self.chars = {}
    end
    local ev = self.field and self.field.events
    if ev and ev.opts.player then
      ev.opts.player.name, ev.opts.player.female = self.playerName or (female and "May" or "Brendan"), female
    end
  end
end

-- text appears at the TEXT SPEED option's rate (a new line restarts it)
function Host:typed(text)
  if not text then self.typedText = nil return nil end
  if text ~= self.typedText then self.typedText, self.typedT = text, love.timer.getTime() end
  local cps = self.textCps or 60
  if cps <= 0 then return text end
  local n = math.floor((love.timer.getTime() - self.typedT) * cps)
  if n >= #text then return text end
  return text:sub(1, n)
end

-- the story as a plain table (works / flags, where the player stands, the
-- party, bag, box, play time, name and form) -- what a save slot holds
function Host:storyTable()
  local f = self.field
  if not (f and f.events and f.zone) then return nil end
  local st = f.events:story()
  local works = {}
  for k, v in pairs(st.works) do works[k] = v end
  local flags = {}
  for i, v in ipairs(st.flags) do flags[i] = v end
  local seen, dex = {}, 0
  for _, group in ipairs({ self.party or {}, self.box or {} }) do
    for _, mon in pairs(group) do
      if type(mon) == "table" and mon.species and not seen[mon.species] then seen[mon.species], dex = true, dex + 1 end
    end
  end
  return {
    zone = f.zone, x = f.gx or 0, z = f.gz or 0,
    works = works, flags = flags,
    -- the room clock's setting (Events:now)
    clockOffset = st.clockOffset,
    party =self.party or {}, bag = self.bag or {}, box = self.box or {},
    playSeconds = math.floor(self.playSeconds or 0),
    -- the engine's name for it (SaveData.playSeconds: cloud sync, backups)
    playTime = math.floor(self.playSeconds or 0),
    player = { name = self.playerName or (self.playerFemale and "May" or "Brendan"),
               female = self.playerFemale and true or false },
    badges = self.badges or 0,
    -- the launcher's save row (oras/Saves.lua summary)
    summary = { place = f:zoneName(f.zone), dex = dex },
  }
end

-- AUTOSAVES ARE THE PORT'S, NOT THE GAME'S (ORAS saves only from the X
-- menu): after every script, at a new game's start, after a catch and a
-- trainer win. PAUSED while the user tests (2026-11-27): only the menu's
-- SAVE writes the slot. Host.AUTOSAVE = true brings them back.
Host.AUTOSAVE = false
function Host:autoSave()
  if not Host.AUTOSAVE then return false, "autosave paused" end
  return self:saveStory()
end

-- the story into the launcher's ACTIVE save slot (oras/Saves.lua); ok, err
function Host:saveStory()
  local tbl = self:storyTable()
  if not tbl then return false, "nothing to save" end
  local Saves = require("oras.Saves")
  if not self.slot then self.slot = Saves.activeSlot(self.version) end
  local ok, err = Saves.write(self.version, self.slot, tbl)
  if ok then self.lastSavedAt = os.time() else self.saveError = tostring(err) end
  return ok, err
end

-- the active slot's story (nil = an empty slot: NEW GAME only); an old
-- oras_story_<version>.lua moves into an empty slot the first time
function Host:loadStory()
  local Saves = require("oras.Saves")
  if not self.slot then self.slot = Saves.activeSlot(self.version) end
  local st = Saves.load(self.version, self.slot)
  if not st then
    local okM, moved = pcall(Saves.migrate, self.version)
    if okM and moved then st = Saves.load(self.version, self.slot) end
  end
  if st then self.lastSavedAt = tonumber(st.savedAt) end
  return st
end

-- the game's own delete prompt: the active slot to the launcher's deleted
-- folder, a fresh empty slot active instead
function Host:eraseStory()
  local Saves = require("oras.Saves")
  local ok, err = Saves.erase(self.version, self.slot)
  self.slot = nil
  self.lastSavedAt = nil
  return ok, err
end

-- bake a matrix across frames, then build its GPU meshes
function Host:_bake(req)
  local T = require("oras.gfx.Terrain")
  self.status = ("Loading %s..."):format(self.field:zoneName(req.zone))
  self.progress = 0
  local mat = assert(T.matrix(self.rom, req.matrix, function(done, total)
    self.progress = done / total
    coroutine.yield()
  end))
  self:_upload(mat)
  self.field:setMatrix(mat, req.zone)
  self.field:place(req.zone, req.gx, req.gz, req.warp)
end

function Host:_upload(mat)
  local T = require("oras.gfx.Terrain")
  local g = love.graphics
  -- release the previous matrix
  self.draws, self.images, self.skipped, self.walls, self.objects = {}, {}, {}, 0, 0
  collectgarbage("collect")
  local images = {}
  local function image(name, wu, wv)
    local key = name .. "|" .. tostring(wu) .. "|" .. tostring(wv)
    if images[key] ~= nil then return images[key] or nil end
    local t = mat.textures[name]
    images[key] = false
    if t and t.image then
      local ok, img = pcall(g.newImage, t.image)
      if ok then
        img:setFilter("linear", "linear")
        pcall(img.setWrap, img, R.WRAP[wu] or "repeat", R.WRAP[wv] or "repeat")
        images[key] = img
      end
    end
    return images[key] or nil
  end
  local Mat4 = mat4()
  -- one terrain / map-object mesh -> a draw item in the intro's format
  -- (oras/battle/BattleView.drawPiece): blend pass, alpha test, combiner
  local WHITE = { 1, 1, 1, 1 }
  local function item(ms)
    local tex = image(ms.tex, ms.wrapU, ms.wrapV)
    -- a combiner's unit 0 can be the run-time shadow projection: its
    -- colour is multiplied by a zero constant, any image will do
    if not tex and ms.tev then tex = image(ms.tex1 or "", ms.wrapU, ms.wrapV) end
    if not tex then
      self.skipped[ms.tex] = (self.skipped[ms.tex] or 0) + 1
      return nil
    end
    local verts, v = {}, ms.v
    for j = 0, #v / 9 - 1 do
      local o = j * 9
      verts[j + 1] = { v[o + 1], v[o + 2], v[o + 3], v[o + 4], v[o + 5], v[o + 6], v[o + 7], v[o + 8], v[o + 9] }
    end
    local ok, mesh = pcall(g.newMesh, R.FORMAT, verts, "triangles", "static")
    if not (ok and mesh) then return nil end
    if ms.idx then pcall(mesh.setVertexMap, mesh, ms.idx) end
    mesh:setTexture(tex)
    local hasUV1 = 0
    if ms.uv1 and #ms.uv1 >= 2 * #verts then
      local uvs = {}
      for k = 1, #verts do uvs[k] = { ms.uv1[k * 2 - 1], ms.uv1[k * 2] } end
      local okA, am = pcall(g.newMesh, { { "UV1", "float", 2 } }, uvs, "triangles", "static")
      if okA and am and pcall(mesh.attachAttribute, mesh, "UV1", am) then hasUV1 = 1 end
    end
    local blend = ms.blend or "opaque"
    local solid = blend == "opaque"
    local w1, w2 = ms.wrap1 or {}, ms.wrap2 or {}
    return {
      mesh = mesh, blend = blend, solid = solid and 1 or 0,
      -- opaque with no alpha test of its own: still cut out below half
      -- alpha (the field's old rule). -1 here drew the tall grass cards'
      -- clear corners as solid green squares (2026-11-27 regression)
      cutout = ms.cutout or (solid and 0.5 or 0), kc = WHITE,
      pass = solid and 1 or (blend == "add" and 3 or 2),
      uvt = ms.tev and ms.uvt or nil, tev = ms.tev,
      img1 = ms.tex1 and image(ms.tex1, w1[1], w1[2]) or nil,
      img2 = ms.tex2 and image(ms.tex2, w2[1], w2[2]) or nil,
      uvt1 = ms.uvt1, uvt2 = ms.uvt2, hasUV1 = hasUV1,
    }
  end
  local n = 0
  -- the top-view trees (chip_wood_a / _b, in the terrain or Littleroot's
  -- t101_bm_trees): their own draws (skipped in 1ST / 3RD person) and the
  -- spots where oras/field/Backdrop.lua stands its 3D tree clumps
  local Backdrop = require("oras.field.Backdrop")
  local treeSpots = {}
  local seaCells = {}
  local function ground(wx, wz)
    return T.height(mat, math.floor(wx / T.TILE), math.floor(wz / T.TILE))
  end
  -- orbit trees: backs added + the jump-out trees' spots (Backdrop.trees)
  local function treeItems(meshes, mm, into)
    local tms = {}
    for _, ms in ipairs(meshes) do if Backdrop.isTree(ms.tex) then tms[#tms + 1] = ms end end
    if #tms == 0 then return end
    local withBacks, sp = Backdrop.trees(tms, mm, ground)
    for _, p in ipairs(sp) do treeSpots[#treeSpots + 1] = p end
    for _, ms in ipairs(withBacks) do
      local it = item(ms)
      if it then into[#into + 1] = it end
    end
  end
  for i, cell in ipairs(mat.cells) do
    if cell then
      local ox, oz = T.cellOrigin(mat, i)
      local m = Mat4.translate(ox, 0, oz)
      local list, trees = {}, {}
      treeItems(cell.model.meshes, m, trees)
      -- sea cells: no far forest band near them (Backdrop.nearSea)
      for _, ms in ipairs(cell.model.meshes) do
        local tx = tostring(ms.tex)
        -- (and cells with their own far view: no border wall either)
        if tx:find("^chip_sea") or tx:find("enkei") then seaCells[i] = true; break end
      end
      for _, ms in ipairs(cell.model.meshes) do
        if not Backdrop.isTree(ms.tex) then
          local it = item(ms)
          if it then list[#list + 1] = it end
        end
      end
      if #trees > 0 then self.draws[#self.draws + 1] = { list = trees, model = m, topTrees = true } end
      -- map objects placed by the cell (Terrain.placements: border trees,
      -- doors, Littleroot's moving truck), in world units. The truck is
      -- drawn from its own record like the rest (oras/field/Truck.lua's
      -- own loader came up empty: "object nil" in the user's F12). While
      -- the player is inside it the whole town is hidden (Host:_drawWorld)
      for _, o in ipairs(cell.objects or {}) do
        local om = o.model
        local isTruck = tostring(om and om.name or ""):find("truck", 1, true) ~= nil
        if om then
          local olist, otrees = {}, {}
          local mm = Mat4.mul(Mat4.translate(o.x or 0, o.y or 0, o.z or 0),
            Mat4.mul(Mat4.rotateY(math.rad(o.ry or 0)), Mat4.scale(o.sx or 1, o.sy or 1, o.sz or 1)))
          treeItems(om.meshes, mm, otrees)
          for _, ms in ipairs(om.meshes) do
            -- additive door glows stay off (lit by the game at night only?)
            if ms.blend ~= "add" and not Backdrop.isTree(ms.tex) then
              local it = item(ms)
              if it then olist[#olist + 1] = it end
            end
          end
          if #otrees > 0 then self.draws[#self.draws + 1] = { list = otrees, model = mm, topTrees = true } end
          if #olist > 0 then
            self.draws[#self.draws + 1] = { list = olist, model = mm, truck = isTruck or nil }
            self.objects = (self.objects or 0) + 1
          end
        end
      end
      -- back walls for the facades (Terrain.shells: the Gen 4 / 5 method),
      -- textured with the building's own wall texture
      for _, sh in ipairs(cell.shells or {}) do
        local tex = image(sh.tex, sh.wrapU or 2, sh.wrapV or 2)
        if tex and #sh.v >= 27 then
          local verts, vv = {}, sh.v
          for j = 0, #vv / 9 - 1 do
            local o = j * 9
            verts[j + 1] = { vv[o + 1], vv[o + 2], vv[o + 3], vv[o + 4], vv[o + 5], vv[o + 6], vv[o + 7], vv[o + 8], vv[o + 9] }
          end
          local okW, wall = pcall(g.newMesh, R.FORMAT, verts, "triangles", "static")
          if okW then
            wall:setTexture(tex)
            list[#list + 1] = { mesh = wall, blend = "opaque", solid = 1, cutout = -1, kc = WHITE, pass = 1 }
            self.walls = (self.walls or 0) + 1
          end
        end
      end
      if #list > 0 then self.draws[#self.draws + 1] = { list = list, model = m } end
      n = n + 1
      if n % 3 == 0 then coroutine.yield() end
    end
  end
  self.treeSpots = treeSpots
  self.seaCells = seaCells
  self.borderWalls = Backdrop.borderWalls(mat, T, seaCells)
  self.images = images
end

-- ------------------------------------------------------------ frame

function Host:_resume()
  if not self.job then return end
  local ok, err = coroutine.resume(self.job)
  if not ok then self.job = nil; return self:_fail("loading", debug.traceback(self.job, err)) end
  if coroutine.status(self.job) == "dead" then self.job = nil; self.status = nil end
end

-- a sound effect by its archive name (oras/audio/Sfx.lua); never fails
function Host:sfx(name)
  if not self.rom then return end
  local ok, err = pcall(require("oras.audio.Sfx").play, self.rom, name)
  if not ok then self.sfxError = tostring(err) end
end

-- a Pokemon's cry (oras/audio/Cry.lua); never fails
function Host:cry(species, form, opts)
  if not self.rom then return end
  local ok, err = pcall(require("oras.audio.Cry").play, self.rom, species, form, opts)
  if not ok then self.cryError = tostring(err) end
end

function Host:update(dt)
  if self.error then
    Input:step()
    if Input:wasPressed("a") or Input:wasPressed("start") then self:quit() end
    return
  end
  -- music (oras/audio): the stream for where the game is, kept fed
  local okM, errM = pcall(require("oras.audio.Bgm").update, self, dt)
  if not okM then self.musicError = tostring(errM) end
  if self.job then return self:_resume() end
  -- queued boot loads (Host:runJob)
  if self.jobQueue and #self.jobQueue > 0 then
    local j = table.remove(self.jobQueue, 1)
    self.status = j.status or "Loading..."
    self.progress = nil
    self.job = coroutine.create(j.fn)
    return self:_resume()
  end
  -- the title screen / main menu / new game intro (oras/demo/Boot.lua)
  if self.boot then
    self.acc = self.acc + math.min(dt, 0.25)
    while self.acc >= R.DT and self.boot do
      self.acc = self.acc - R.DT
      Input:step()
      local tap = self.taps and table.remove(self.taps, 1)
      local ok, err = pcall(self.boot.update, self.boot, R.DT, {
        a = Input:wasPressed("a"), b = Input:wasPressed("b"), x = Input:wasPressed("x"),
        start = Input:wasPressed("start"), tap = tap,
        held = { up = Input:isDown("up"), b = Input:isDown("b"), x = Input:isDown("x") },
        upPressed = Input:wasPressed("up"), downPressed = Input:wasPressed("down"),
        leftPressed = Input:wasPressed("left"), rightPressed = Input:wasPressed("right"),
      })
      if not ok then self.boot = nil; return self:_fail("title / intro", err) end
    end
    return
  end
  -- play time (the save screen's; kept in the story file)
  self.playSeconds = (self.playSeconds or 0) + math.min(dt, 0.25)
  local f = self.field
  if f and f.pending then
    local req = f.pending
    f.pending = nil
    self.job = coroutine.create(function() self:_bake(req) end)
    return self:_resume()
  end
  -- step 7: a script asked for a battle (oras/battle/BattleView.lua)
  local ev = f and f.events
  if ev and ev.battleRequest and not self.battleView then
    local req = ev.battleRequest
    ev.battleRequest = nil
    if #self.party == 0 then
      -- no Pokemon to fight with: the script goes on as if it was won
      f.log[#f.log + 1] = "battle skipped: empty party"
      ev:appDone("win")
    else
      local View = require("oras.battle.BattleView")
      local view = View.new(self, self.data, self.party, req)
      self.status = "Loading the battle..."
      self.job = coroutine.create(function()
        -- the stage and each Pokemon are read from the dump; the
        -- status says which
        view:load(function(s) self.status = s end)
        self.battleView = view
      end)
      return self:_resume()
    end
  end
  self.acc = self.acc + math.min(dt, 0.25) * (self.speed or 1)
  while self.acc >= R.DT do
    self.acc = self.acc - R.DT
    Input:step()
    local bv = self.battleView
    -- one tap per tick (bottom-screen space, from mouse / touch)
    local tap = self.taps and table.remove(self.taps, 1)
    local menuInput = {
      a = Input:wasPressed("a"), b = Input:wasPressed("b"), x = Input:wasPressed("x"),
      tap = tap,
      upPressed = Input:wasPressed("up"), downPressed = Input:wasPressed("down"),
      leftPressed = Input:wasPressed("left"), rightPressed = Input:wasPressed("right"),
    }
    -- step 8: an open menu takes the input (field START menu, battle BAG /
    -- POKEMON)
    if self.menu then
      if not self.menu:update(menuInput) then self.menu = nil end
      goto continue
    end
    if bv and bv.battle.request and not bv.battle.done then
      self.menu = require("oras.ui.Menu").open(self, bv.battle.request == "bag" and "battleBag" or "battleParty", bv.battle)
      goto continue
    end
    if not bv and f and not f.events:busy() and not f.moving
        and (Input:wasPressed("start") or Input:wasPressed("x")) then
      self.menu = require("oras.ui.Menu").open(self, "field")
      goto continue
    end
    if bv then
      bv:update(R.DT, bv:tapInput(tap, {
        a = Input:wasPressed("a"), b = Input:wasPressed("b"),
        upPressed = Input:wasPressed("up"), downPressed = Input:wasPressed("down"),
        leftPressed = Input:wasPressed("left"), rightPressed = Input:wasPressed("right"),
      }))
      if bv.battle.done then
        local result = bv.battle.result
        self.battleView = nil
        -- a lost battle does not black out yet: the party is healed and
        -- the story carries on
        if result == "lose" then
          for _, m in ipairs(self.party) do
            m.hp = m.stats.hp
            for _, mv in ipairs(m.moves) do mv.pp = mv.maxPp end
          end
        end
        -- caught: into the party, or the box when it is full
        if result == "caught" and bv.battle.caught then
          local mon = bv.battle.caught
          if #self.party < 6 then self.party[#self.party + 1] = mon else self.box[#self.box + 1] = mon end
          self:autoSave()
        end
        -- a beaten trainer stays beaten (Field.trainerBeaten)
        if bv.req.trainer and result == "win" then
          ev.flags[f.TRAINER_FLAG + bv.req.trainer] = true
          self:autoSave()
        end
        f.log[#f.log + 1] = ("battle with %s ended: %s"):format(
          bv.req.trainer and ("trainer " .. bv.req.trainer) or ("#" .. tostring(bv.req.species)), tostring(result))
        ev:appDone(result)
      end
      goto continue
    end
    if Input:wasPressed("select") then self:cycleCamera() end
    if f then
      local free = self:_freeCam()
      f:setFree(free)
      local dirs = self:_dirs()
      local step = free and f.freeUpdate or f.update
      pcall(require("oras.field.Truck").update, self)
      local vx, vz = self:_moveVector()
      local ok, err = pcall(step, f, R.DT, {
        vx = vx, vz = vz,
        up = dirs.up, down = dirs.down, left = dirs.left, right = dirs.right,
        run = Input:isDown("b"), a = Input:wasPressed("a"),
        -- script choices (Yes / No, menus): cursor and cancel
        upPressed = Input:wasPressed("up"), downPressed = Input:wasPressed("down"), b = Input:wasPressed("b"),
        -- a tap on the bottom screen's Yes / No buttons
        pick = tap and self:_tapChoice(tap),
        -- test aid: hold R (or Tab) to walk through collision
        ghost = Input:isDown("r") or love.keyboard.isDown("tab"),
      })
      if not ok then return self:_fail("field", err) end
      if f.toast then self.toast, self.toastT, f.toast = f.toast, 2.5, nil end
    end
    ::continue::
  end
  self:_turn(dt)
  if self.toastT then self.toastT = self.toastT - dt; if self.toastT <= 0 then self.toastT = nil end end
end

-- the D-pad as world directions: as-is overhead; relative to the view in
-- 1ST / 3RD (forward = the cardinal nearest the camera's yaw)
function Host:_dirs()
  local raw = { up = Input:isDown("up"), down = Input:isDown("down"),
                left = Input:isDown("left"), right = Input:isDown("right") }
  if not self:_freeCam() then return raw end
  local k = math.floor((self.camYaw or 0) / (math.pi / 2) + 0.5) % 4
  local C = R.CARDINAL
  return { [C[k]] = raw.up, [C[(k + 2) % 4]] = raw.down,
           [C[(k + 1) % 4]] = raw.left, [C[(k + 3) % 4]] = raw.right }
end

-- 1ST / 3RD free walk: the D-pad and the left stick as a world vector,
-- forward = where the camera looks (FreeMove's camera-space steering)
function Host:_moveVector()
  local fwd, side = 0, 0
  if Input:isDown("up") then fwd = fwd + 1 end
  if Input:isDown("down") then fwd = fwd - 1 end
  if Input:isDown("right") then side = side + 1 end
  if Input:isDown("left") then side = side - 1 end
  pcall(function()
    local j = love.joystick.getJoysticks()[1]
    if j and j:isGamepad() then
      local x, y = j:getGamepadAxis("leftx"), j:getGamepadAxis("lefty")
      if math.abs(x) > 0.25 or math.abs(y) > 0.25 then side, fwd = x, -y end
    end
  end)
  local yaw = self.camYaw or 0
  local dx, dz = math.sin(yaw), math.cos(yaw)
  -- right of forward (dx, dz) is (-dz, dx)
  return dx * fwd - dz * side, dz * fwd + dx * side
end

function Host:_freeCam()
  local m = self.camMode or "overhead"
  return m == "first" or m == "third"
end

-- main.lua hands relative mouse motion here (love.mousemoved); true = taken
function Host:cameraLook(dx, dy)
  if not self:_freeCam() then return false end
  self.camYaw = (self.camYaw or 0) - (dx or 0) * R.MOUSE_SENS
  self.camYawGoal = self.camYaw
  self.camPitch = math.max(R.PITCH_UP, math.min(R.PITCH_DOWN, (self.camPitch or R.PITCH_DEFAULT) + (dy or 0) * R.MOUSE_SENS))
  return true
end

function Host:recenterLookPointer()
  local w, h = love.graphics.getDimensions()
  self.lookWarping = true
  pcall(love.mouse.setPosition, math.floor(w / 2), math.floor(h / 2))
end

function Host:cycleCamera()
  local i = 1
  for k, m in ipairs(R.CAM_ORDER) do if m == (self.camMode or "overhead") then i = k end end
  self.camMode = R.CAM_ORDER[i % #R.CAM_ORDER + 1]
  -- a new 1ST / 3RD view starts looking the way the player faces
  if self.field then self.camYaw = R.YAW[self.field.facing] or 0; self.camYawGoal = self.camYaw end
  if self:_freeCam() then self.camPitch = self.camPitch or R.PITCH_DEFAULT end
  pcall(love.mouse.setVisible, not self:_freeCam())
  local label = R.TILT[self.camMode] and ("Camera: tilt %d"):format(R.TILT[self.camMode])
  self.toast, self.toastT = label or ({ overhead = "Camera: overhead (ORAS)", first = "Camera: 1st person",
                              third = "Camera: 3rd person" })[self.camMode], 1.5
end

-- eye, focus, fov, near plane for the current mode
function Host:_camera(px, py, pz)
  -- a script's camera (Events cameraSet / cameraMove: the arrival's pan)
  local ev = self.field and self.field.events
  local sc = ev and ev.cameraNow and ev:cameraNow()
  if sc then return sc.eye, sc.focus, sc.fov, 20 end
  local eye, focus, fov, near = self:_cameraOwn(px, py, pz)
  eye = self:_fenceEye(px, py, pz, eye)
  self.lastCam = { eye = eye, focus = focus, fov = fov }
  return eye, focus, fov, near
end

-- THE CAMERA STAYS IN THE ROOM: the boom from the player's head to the eye
-- is walked in short steps and stops before the first wall --
--   * inside a new game's truck: the truck's box (oras/field/Truck.camBox:
--     floor, side walls, cab end, roof AND the open back), every mode;
--   * in 3RD person: solid map tiles (houses, fences, trees) below
--     R.WALL_H above the player (the fixed overhead / tilt views look down
--     over the roofs, as the game's camera does, and are left alone)
R.WALL_H = 110
function Host:_fenceEye(px, py, pz, eye)
  local f = self.field
  if not (f and f.mat and eye) then return eye end
  local mode = self.camMode or "overhead"
  local okT, Truck = pcall(require, "oras.field.Truck")
  local box = okT and Truck.active(self) and Truck.inside(f) and Truck.camBox(f)
  if not box and mode ~= "third" then return eye end
  local T = require("oras.gfx.Terrain")
  local sx, sy, sz = px, py + 25, pz
  local dx, dy, dz = eye[1] - sx, eye[2] - sy, eye[3] - sz
  local len = math.sqrt(dx * dx + dy * dy + dz * dz)
  if len < 1 then return eye end
  local steps = math.max(1, math.ceil(len / 3))
  local keep = 1
  for i = 1, steps do
    local t = i / steps
    local x, y, z = sx + dx * t, sy + dy * t, sz + dz * t
    local hit
    if box then
      hit = x < box.x0 or x > box.x1 or z < box.z0 or z > box.z1 or y > box.y1 or y < box.y0
    else
      local gx, gz = math.floor(x / T.TILE), math.floor(z / T.TILE)
      local p = T.perm(f.mat, gx, gz)
      hit = (p == nil or T.solid(p)) and y < py + R.WALL_H
    end
    if hit then
      -- a little short of the wall, so the near plane does not cut it
      keep = math.max(0, (i - 1) / steps - 4 / len)
      break
    end
  end
  if keep >= 1 then return eye end
  if keep * len >= 12 then return { sx + dx * keep, sy + dy * keep, sz + dz * keep } end
  -- backed against a wall: look down from just over the head instead (a
  -- small lean keeps the view direction off straight down)
  local ey = sy + 28
  local ez = sz + (dz >= 0 and -6 or 6)
  if box then
    ey = math.min(ey, box.y1 - 1)
    ez = math.max(box.z0, math.min(box.z1, ez))
  end
  return { sx, ey, ez }
end

function Host:_cameraOwn(px, py, pz)
  local mode = self.camMode or "overhead"
  if mode == "overhead" then
    return { px, py + R.DIST * math.sin(R.PITCH), pz + R.DIST * math.cos(R.PITCH) }, { px, py + 20, pz }, R.FOV, 20
  end
  -- CAM TILT's angles are from the horizon (90 = straight down): the
  -- orbit's lean back from straight down is the rest
  local tilt = R.TILT[mode] or (mode == "custom" and math.max(0, 90 - (self.camTiltDeg or 50)))
  if tilt then
    -- the orbit leaned back from straight down by the rung's angle
    local a = math.rad(tilt)
    return { px, py + R.DIST * math.cos(a), pz + R.DIST * math.sin(a) + 0.01 }, { px, py + 20, pz }, R.FOV, 20
  end
  local yaw = self.camYaw or 0
  local pitch = self.camPitch or R.PITCH_DEFAULT
  local cp, sp = math.cos(pitch), math.sin(pitch)
  local dx, dz = math.sin(yaw), math.cos(yaw)
  if mode == "first" then
    local ex, ey, ez = px + dx * 4, py + R.EYE_HEIGHT, pz + dz * 4
    return { ex, ey, ez }, { ex + dx * cp * 100, ey - sp * 100, ez + dz * cp * 100 }, math.rad(60), 2
  end
  -- 3RD: the boom swings with the pitch (looking down raises it)
  local back = R.THIRD_DIST * cp
  local up = R.THIRD_HEIGHT * 0.4 + R.THIRD_DIST * sp
  return { px - dx * back, py + 25 + up, pz - dz * back },
         { px + dx * 30, py + 25, pz + dz * 30 }, math.rad(50), 4
end

-- Q / E turn a quarter, the right stick turns smoothly (1ST / 3RD only)
function Host:_turn(dt)
  if not self:_freeCam() then return end
  local stick, sy = 0, 0
  pcall(function()
    local j = love.joystick.getJoysticks()[1]
    if j and j:isGamepad() then
      local x, y = j:getGamepadAxis("rightx"), j:getGamepadAxis("righty")
      if math.abs(x) > 0.18 then stick = x * math.abs(x) end
      if math.abs(y) > 0.18 then sy = y * math.abs(y) end
    end
  end)
  if sy ~= 0 then
    self.camPitch = math.max(R.PITCH_UP, math.min(R.PITCH_DOWN, (self.camPitch or R.PITCH_DEFAULT) + sy * R.STICK_PITCH * dt))
  end
  if stick ~= 0 then
    self.camYaw = (self.camYaw or 0) - stick * R.STICK_YAW * dt
    self.camYawGoal = self.camYaw
  elseif self.camYawGoal and self.camYaw then
    local d = self.camYawGoal - self.camYaw
    self.camYaw = self.camYaw + d * math.min(1, dt * 10)
  end
end

function Host:_target(w, h)
  -- 3D RES: the canvas is that multiple of the area, drawn back down
  local rs = math.max(1, math.min(4, self.renderScale or 1))
  self.rs = rs
  w, h = math.floor(w * rs), math.floor(h * rs)
  if self.canvas and self.cw == w and self.ch == h then return end
  local g = love.graphics
  self.canvas = g.newCanvas(w, h)
  self.depth = nil
  for _, fmt in ipairs({ "depth24stencil8", "depth24", "depth32f", "depth16" }) do
    local ok, d = pcall(g.newCanvas, w, h, { format = fmt, readable = false })
    if ok then self.depth = d; break end
  end
  self.cw, self.ch = w, h
end

function Host:_drawWorld()
  local g = love.graphics
  local f = self.field
  if not (f and f.mat and self.draws) then return end
  local w, h = self.mainW or g.getWidth(), self.mainH or g.getHeight()
  self:_target(w, h)
  if not self.shader then
    local ok, sh = pcall(g.newShader, SHADER)
    if not ok then return self:_fail("shader", sh) end
    self.shader = sh
  end
  local Mat4 = mat4()
  local px, py, pz = f:position()
  local eye, focus, fov, near = self:_camera(px, py, pz)
  local proj = Mat4.mul(Mat4.scale(1, -1, 1), Mat4.perspective(fov, w / h, near, 20000))
  local vp = Mat4.mul(proj, Mat4.lookAt(eye, focus, { 0, 1, 0 }))
  -- inside a new game's truck only the truck's inside is drawn (the game
  -- shows the box alone, not the town round it)
  local Truck = require("oras.field.Truck")
  local inTruck = Truck.active(self) and Truck.inside(f)

  g.push("all")
  if self.depth then g.setCanvas({ self.canvas, depthstencil = self.depth })
  else g.setCanvas({ self.canvas, depthstencil = true }) end
  if inTruck then g.clear(0, 0, 0, 1, true, 1) else g.clear(0.55, 0.75, 0.95, 1, true, 1) end
  -- 1ST / 3RD person: the sky dome of the intro's step-out shot
  local Backdrop = require("oras.field.Backdrop")
  local backTrees = false
  if not inTruck then
    local okS, errS = pcall(Backdrop.drawSky, self, vp, eye, py)
    if not okS then self.backdropError = tostring(errS) end
    local okH, here = pcall(Backdrop.treesHere, self)
    backTrees = okH and here or false
    if not okH then self.backdropError = tostring(here) end
  end
  g.setDepthMode("lequal", true)
  g.setMeshCullMode("none")
  g.setColor(1, 1, 1, 1)
  -- the terrain and map objects: the intro's stage shader and passes
  -- (oras/battle/BattleView.drawPiece, as oras/demo/Scene:models) --
  -- opaque with depth writes now, blended / additive after the people
  local View = require("oras.battle.BattleView")
  if self.terrainShader == nil then
    local ok, sh = pcall(g.newShader, View.SHADER)
    self.terrainShader = ok and sh or false
    if not ok then return self:_fail("terrain shader", sh) end
  end
  local tsh = self.terrainShader
  local now = love.timer.getTime()
  -- the movers' truck has driven off once the house's arrival scene is
  -- over (it ends with 0x4082 = 2 and flag 613, the Machokes gone)
  local ev = f.events
  local Truck = require("oras.field.Truck")
  local truckGone = ev and ev.works and (ev.works[Truck.WORK] or 0) >= 2
  local function terrainPass(pass)
    if not tsh or inTruck then return end
    g.setShader(tsh)
    tsh:send("vp", "row", vp)
    g.setDepthMode("lequal", pass == 1)
    for _, d in ipairs(self.draws) do
      if not (d.truck and truckGone) and not (d.topTrees and backTrees) then View.drawPiece(tsh, d.list, d.model, pass, now) end
    end
    g.setDepthMode("lequal", true)
    g.setBlendMode("alpha", "alphamultiply")
  end
  terrainPass(1)
  if not inTruck then
    local okW, errW = pcall(Backdrop.drawBorder, self, vp)
    if not okW then self.backdropError = tostring(errW) end
    g.setDepthMode("lequal", true)
    g.setBlendMode("alpha", "alphamultiply")
  end
  if backTrees then
    local okB, errB = pcall(Backdrop.drawTrees, self, vp, eye)
    if not okB then self.backdropError = tostring(errB) end
    g.setDepthMode("lequal", true)
    g.setBlendMode("alpha", "alphamultiply")
  end
  g.setShader(self.shader)
  self.shader:send("vp", "row", vp)
  -- the player: a red marker standing on the ground
  if not self.marker then
    self.marker = self:_box(0.85, 0.15, 0.15)
    self.personMarker = self:_box(0.2, 0.4, 0.95)
  end
  local T = require("oras.gfx.Terrain")
  for _, p in ipairs(f.people or {}) do
    if f:present(p) and not inTruck then
    -- a script may be walking them (Field:stepActors): between tiles, walk / run cycle
    local tx, tz = f:personPos(p)
    local x, z = tx * T.TILE + T.TILE / 2, tz * T.TILE + T.TILE / 2
    local y = (p.moving and f:groundAt(tx + 0.5, tz + 0.5)) or T.height(f.mat, p.x, p.y) or 0
    local pslot, pframe = 0, 0
    if p.moving then
      pslot = p.running and 4 or 2
      pframe = math.floor(love.timer.getTime() * 30)
    end
    self:_drawCharacter(p.model, Mat4.mul(Mat4.translate(x, y, z), Mat4.rotateY(R.YAW[p.facing] or 0)),
      self.personMarker, pslot, pframe)
    end
  end
  -- the player: Brendan / May (rstr0001 / rstr0002) facing the way they walk
  local yaw = f.free and f.yaw or R.YAW[f.facing] or 0
  -- walk / run cycle at the motions' 30 fps while moving, the stand pose otherwise
  -- the walk / run cycle keeps its phase from tile to tile: between two
  -- grid or scripted steps `moving` drops for a frame, and restarting the
  -- cycle there made the feet hitch every tile (user: "walk pattern a bit
  -- offset", 2026-11-27); it restarts only after a real stop (4+ frames)
  local slot, frame = 0, 0
  local nowT = love.timer.getTime()
  local dtA = math.min(0.1, nowT - (self.animLast or nowT))
  self.animLast = nowT
  if f.moving then
    self.animIdle = 0
    self.animPhase = (self.animPhase or 0) + dtA * 30
  else
    self.animIdle = (self.animIdle or 0) + 1
    if self.animIdle >= 4 then self.animPhase = 0 end
  end
  if f.moving or (self.animIdle or 0) < 4 and (self.animPhase or 0) > 0 then
    slot = f.running and 4 or 2
    frame = math.floor(self.animPhase or 0)
  end
  if self.camMode ~= "first" then
    self:_drawCharacter(self.playerMember, Mat4.mul(Mat4.translate(px, py, pz), Mat4.rotateY(yaw)), self.marker, slot, frame)
  end
  -- a new game's moving truck at Littleroot (oras/field/Truck.lua)
  local okT, errT = pcall(require("oras.field.Truck").draw, self, vp)
  if not okT then self.truckError = tostring(errT) end
  -- soft shadows, grass fringes, edge fades (blended, no depth writes),
  -- then additive
  terrainPass(2)
  terrainPass(3)
  g.setShader(self.shader)
  g.pop()
  g.setColor(1, 1, 1, 1)
  g.draw(self.canvas, 0, 0, 0, 1 / (self.rs or 1), 1 / (self.rs or 1))
end

-- the title / intro sets (oras/demo/Boot.lua), into the same canvas
function Host:_drawBoot()
  local g = love.graphics
  local w, h = self.mainW or g.getWidth(), self.mainH or g.getHeight()
  self:_target(w, h)
  g.push("all")
  if self.depth then g.setCanvas({ self.canvas, depthstencil = self.depth })
  else g.setCanvas({ self.canvas, depthstencil = true }) end
  self.boot:draw3D(self.cw, self.ch)
  g.pop()
  g.setColor(1, 1, 1, 1)
  g.draw(self.canvas, 0, 0, 0, 1 / (self.rs or 1), 1 / (self.rs or 1))
end

-- step 7: the battle stage, into the same canvas as the field
function Host:_drawBattle()
  local g = love.graphics
  local w, h = self.mainW or g.getWidth(), self.mainH or g.getHeight()
  self:_target(w, h)
  if not self.shader then
    local ok, sh = pcall(g.newShader, SHADER)
    if not ok then return self:_fail("shader", sh) end
    self.shader = sh
  end
  g.push("all")
  if self.depth then g.setCanvas({ self.canvas, depthstencil = self.depth })
  else g.setCanvas({ self.canvas, depthstencil = true }) end
  self.battleView:draw3D(self.shader, mat4(), self.cw, self.ch)
  g.pop()
  g.setColor(1, 1, 1, 1)
  g.draw(self.canvas, 0, 0, 0, 1 / (self.rs or 1), 1 / (self.rs or 1))
end

-- a field character's GPU meshes (oras/gfx/Character.lua) for one frame of
-- one motion (slot nil = bind pose), built once and cached; a box stands in
-- when a model cannot be read
function Host:_character(member, slot, frame)
  self.chars = self.chars or {}
  local Char = require("oras.gfx.Character")
  if not member then return nil end
  local m = Char.member(member, self.playerFemale)
  local key = m .. "|" .. tostring(slot) .. "|" .. tostring(frame)
  if self.chars[key] ~= nil then return self.chars[key] or nil end
  self.chars[key] = false
  local ok, c = pcall(Char.load, self.rom, m)
  if not (ok and c) then return nil end
  local posed
  if slot then
    local okM, mo = pcall(Char.motion, c, slot)
    posed = okM and mo and mo[(frame or 0) % mo.frames] or nil
  end
  local g = love.graphics
  self.charImages = self.charImages or {}
  local list = {}
  for mi, ms in ipairs(c.meshes) do
    local data = c.textures[ms.tex]
    if data then
      local key2 = m .. "|" .. ms.tex .. "|" .. tostring(ms.wrapU) .. "|" .. tostring(ms.wrapV)
      if not self.charImages[key2] then
        local img = g.newImage(data)
        img:setFilter("linear", "linear")
        pcall(img.setWrap, img, R.WRAP[ms.wrapU] or "repeat", R.WRAP[ms.wrapV] or "repeat")
        self.charImages[key2] = img
      end
      local verts, v, pos = {}, ms.v, posed and posed[mi]
      for j = 0, #v / 9 - 1 do
        local o = j * 9
        local x, y, z = v[o + 1], v[o + 2], v[o + 3]
        if pos and pos[j * 3 + 3] then x, y, z = pos[j * 3 + 1], pos[j * 3 + 2], pos[j * 3 + 3] end
        verts[j + 1] = { x, y, z, v[o + 4], v[o + 5], v[o + 6], v[o + 7], v[o + 8], v[o + 9] }
      end
      local okM, mesh = pcall(g.newMesh, R.FORMAT, verts, "triangles", "static")
      if okM then
        pcall(mesh.setVertexMap, mesh, ms.idx)
        mesh:setTexture(self.charImages[key2])
        list[#list + 1] = mesh
      end
    end
  end
  self.chars[key] = #list > 0 and list or false
  return self.chars[key] or nil
end

function Host:_drawCharacter(member, matrix, fallback, slot, frame)
  local g = love.graphics
  -- a "dummy" slot (Birch's bag on Route 101, 0x2049 -> member 426) is the
  -- game's placeholder for something drawn another way: nothing to show
  -- (the person is still there to talk to)
  self.dummies = self.dummies or {}
  local m = require("oras.gfx.Character").member(member, self.playerFemale)
  if self.dummies[m] == nil then
    local ok, name = pcall(require("oras.gfx.Character").name, self.rom, m)
    self.dummies[m] = ok and name == "dummy" or false
  end
  if self.dummies[m] then return end
  self.shader:send("model", "row", matrix)
  local list = self:_character(member, slot, frame)
  if not list and slot then list = self:_character(member, nil, nil) end
  if list then
    for _, mesh in ipairs(list) do g.draw(mesh) end
  elseif fallback then
    g.draw(fallback)
  end
end

-- a 12 x 34 unit standing box (player / people until their models load)
function Host:_box(r0, g0, b0)
  local g = love.graphics
  do
    local s, hgt = 6, 34
    local white = love.image.newImageData(1, 1)
    white:setPixel(0, 0, 1, 1, 1, 1)
    local vs = {}
    local function q(a, b, c, d, r, gg, bb)
      for _, p in ipairs({ a, b, c, a, c, d }) do vs[#vs + 1] = { p[1], p[2], p[3], 0, 0, r, gg, bb, 1 } end
    end
    local A, B, C, D = { -s, 0, -s }, { s, 0, -s }, { s, 0, s }, { -s, 0, s }
    local E, F_, G, H = { -s, hgt, -s }, { s, hgt, -s }, { s, hgt, s }, { -s, hgt, s }
    q(A, B, F_, E, r0, g0, b0); q(B, C, G, F_, r0 * 0.8, g0 * 0.8, b0 * 0.8)
    q(C, D, H, G, r0, g0, b0); q(D, A, E, H, r0 * 0.8, g0 * 0.8, b0 * 0.8); q(E, F_, G, H, 1, 1, 1)
    local mesh = g.newMesh(R.FORMAT, vs, "triangles", "static")
    mesh:setTexture(g.newImage(white))
    return mesh
  end
end

-- F12: everything useful about where the player stands, written to the save
-- directory as oras_debug.txt (the path is shown on screen)
function Host:debugDump()
  local T = require("oras.gfx.Terrain")
  local f = self.field
  local L = {}
  local function w(...) L[#L + 1] = string.format(...) end
  w("ORAS debug %s, %s", os.date("%Y-%m-%d %H:%M:%S"), self.version)
  w("player: %s (%s)", tostring(self.playerName), self.playerFemale and "May" or "Brendan")
  if self.boot then
    local b = self.boot
    local p = b.currentDemo and b:currentDemo()
    w("boot: stage %s (%s), demo %s frame %s, loading %s, load error %s", tostring(b.stage), tostring(b.sub),
      tostring(p and p.member), tostring(p and math.floor(p.f)), tostring(b.loading), tostring(b.loadError))
    w("movie: %s", tostring(b.moviePath or b.movieNote))
  end
  do
    local okT, Truck = pcall(require, "oras.field.Truck")
    if okT and f then
      w("truck: active %s, keys %s / %s, object %s at tile %d,%d, error %s", tostring(Truck.active(self)),
        tostring(self.truckKeys and self.truckKeys.inside), tostring(self.truckKeys and self.truckKeys.outside),
        tostring(self.truckKeys and self.truckKeys.object), Truck.OBJ_TILE[1], Truck.OBJ_TILE[2],
        tostring(self.truckError))
    end
  end
  w("backdrop (1st/3rd sky + step-out tree clumps): cam %s, active %s, trees %s, spots %d, keys %s / %s, error %s",
    tostring(self.camMode), tostring(require("oras.field.Backdrop").active(self)),
    tostring(select(2, pcall(require("oras.field.Backdrop").treesHere, self))), #(self.treeSpots or {}),
    tostring(self.backdropKeys and self.backdropKeys.sky), tostring(self.backdropKeys and self.backdropKeys.set), tostring(self.backdropError))
  do
    local okA, Music = pcall(require, "oras.audio.Music")
    if okA then w("music: %s, error %s", tostring(Music.current()), tostring(self.musicError or Music.lastError)) end
    local okS, Sfx = pcall(require, "oras.audio.Sfx")
    if okS then w("sfx: error %s", tostring(self.sfxError or Sfx.lastError)) end
    local okC, Cry = pcall(require, "oras.audio.Cry")
    if okC then w("cry: last %s, error %s", tostring(Cry.last), tostring(self.cryError or Cry.lastError)) end
  end
  do
    local ev = f and f.events
    local cam = ev and ev.cameraNow and ev:cameraNow()
    if cam then
      w("script camera: eye %.0f %.0f %.0f -> %.0f %.0f %.0f fov %.0f%s", cam.eye[1], cam.eye[2], cam.eye[3],
        cam.focus[1], cam.focus[2], cam.focus[3], math.deg(cam.fov), ev.camAnim and " (moving)" or "")
    end
  end
  if f and f.mat then
    w("zone %d %s, matrix %d (%dx%d cells, area %s), tile %d,%d facing %s",
      f.zone or -1, f:zoneName(f.zone), f.mat.id, f.mat.width, f.mat.height, tostring(f.mat.area), f.gx, f.gz, f.facing)
    w("blocked: %s", tostring(f.blocked))
    w("draws %d (back walls %d, map objects %d), people %d, warps %d", #(self.draws or {}), self.walls or 0, self.objects or 0, #(f.people or {}), #(f.warps or {}))
    local sk = {}
    for name, n in pairs(self.skipped or {}) do sk[#sk + 1] = name .. " x" .. n end
    table.sort(sk)
    w("meshes skipped for a missing texture: %d names: %s", #sk, table.concat(sk, ", "))
    w("perm / ground around the player (rows north to south):")
    for gz = f.gz - 4, f.gz + 4 do
      local row = {}
      for gx = f.gx - 4, f.gx + 4 do
        local p, h = T.perm(f.mat, gx, gz), T.height(f.mat, gx, gz)
        local mark = (gx == f.gx and gz == f.gz) and "*" or " "
        row[#row + 1] = (p and ("%08X"):format(p) or "--------") .. "/" .. (h and ("%3d"):format(math.floor(h)) or "  -") .. mark
      end
      w("  %d: %s", gz, table.concat(row, " "))
    end
    for i, wp in ipairs(f.warps or {}) do
      w("warp %d (zone %d) tiles %d..%d, %d..%d -> zone %d warp %d", i, wp.zone, wp.x0, wp.x1, wp.z0, wp.z1, wp.dest, wp.destWarp)
    end
  end
  if f and f.events then
    local ev = f.events
    w("events: busy %s, zone %s script %s, works set %d", tostring(ev:busy()), tostring(ev.zone), tostring(ev.script),
      (function() local n = 0; for _ in pairs(ev.works) do n = n + 1 end; return n end)())
    w("unknown natives: %s", table.concat(ev:unknownList(), ", "))
    local hidden = 0
    for _, p in ipairs(f.people or {}) do if not f:present(p) then hidden = hidden + 1 end end
    w("people hidden by flags: %d of %d; triggers %d", hidden, #(f.people or {}), #(f.triggers or {}))
    for _, t in ipairs(f.triggers or {}) do
      w("trigger zone %d #%d script %d when work %d = %d (now %d) tiles %d..%d, %d..%d", t.zone, t.index, t.script,
        t.work, t.value, ev.works[t.work] or 0, t.x0, t.x1, t.z0, t.z1)
    end
  end
  for i = math.max(1, #(f and f.log or {}) - 20), #(f and f.log or {}) do w("log: %s", f.log[i]) end
  -- every press keeps its own file (oras_debug_1.txt, _2 ...); the latest
  -- is also oras_debug.txt
  -- numbered on from the files already there (a new run does not
  -- overwrite the last one), with a screenshot of the same press
  local n = self.debugCount or 0
  repeat n = n + 1 until not love.filesystem.getInfo(("oras_debug_%d.txt"):format(n))
  self.debugCount = n
  local name = ("oras_debug_%d.txt"):format(n)
  pcall(love.graphics.captureScreenshot, ("oras_debug_%d.png"):format(n))
  local body = table.concat(L, "\n") .. "\n"
  local ok = love.filesystem.write(name, body)
  love.filesystem.write("oras_debug.txt", body)
  local where = love.filesystem.getSaveDirectory() .. "/" .. name
  self.toast, self.toastT = ok and ("Saved " .. where) or "Could not write oras_debug.txt", 5
  print("ORAS debug written to " .. where)
end

local function box(g, x, y, w, h)
  g.setColor(0, 0, 0, 0.7)
  g.rectangle("fill", x, y, w, h, 8, 8)
  g.setColor(1, 1, 1, 1)
end

function Host:draw()
  local g = love.graphics
  local W, H = g.getDimensions()
  local SS = require("src.ui.SecondScreen")
  local Text = require("oras.ui.Text")
  -- the top screen's area: the whole window, or its half when the bottom
  -- screen shares it (2ND SCREEN = TOP/BOTTOM / SIDE BY SIDE)
  local okM, mw, mh = pcall(SS.mainSize, self, W, H)
  if not okM then mw, mh = W, H end
  self.mainW, self.mainH = mw, mh
  g.push("all")
  g.origin()
  -- a boot load in progress: plain black, nothing half-loaded on screen
  local bootLoad = self.status and (self.boot or self.firstLoad) and not self.error
  g.clear(bootLoad and 0 or 0.08, bootLoad and 0 or 0.09, bootLoad and 0 or 0.12, 1)
  if not bootLoad then
    local ok, err = pcall((self.boot and self._drawBoot) or (self.battleView and self._drawBattle) or self._drawWorld, self)
    if not ok then self:_fail("draw", err) end
  end
  g.pop()
  local w, h = mw, mh
  g.push("all")
  g.setScissor(0, 0, w, h)
  self:_drawTop(w, h, Text)
  g.pop()
  -- the bottom screen (PokeNav Plus in the field, the commands in battle)
  local okB, errB = pcall(self._drawBottomScreen, self, SS, W, H)
  if not okB then self.bottomError = tostring(errB) end
  if self.menu and not self.menuOnBottom then
    g.push("all"); g.setScissor(0, 0, w, h)
    pcall(self.menu.draw, self.menu, w, h, self.font, self.small)
    g.pop()
  end
end

-- the bottom screen through the engine's SecondScreen (the same modes Gen 4 /
-- Gen 5 offer: SWAP, CORNER, DEVICE, TOP/BOTTOM, SIDE BY SIDE, OFF)
function Host:_drawBottomScreen(SS, W, H)
  local mode = SS.mode(self)
  self.bottomOn = mode ~= "off" and (mode ~= "swap" or SS.raised(self))
  self.menuOnBottom = self.menu and self.bottomOn
    and (self.options or {}).gen4StartMenuStyle == "bottom" and self.menu.mode == "field" or false
  if not self.bottomOn then return end
  if mode == "inset" then SS.drawFrame(self) end
  SS.draw(self, function()
    local bw, bh = 256, 192
    if self.boot then return self.boot:drawBottom(bw, bh) end
    local f = self.field
    local choice = f and f.events and f.events.choice
    local Ui = require("oras.ui.Ui")
    if self.battleView then
      -- an open battle BAG / POKEMON takes the bottom screen (the game's
      -- item_category ... / poke_list), else the commands
      if not (self.menu and self.menu:drawBottom(bw, bh)) then self.battleView:drawBottom(bw, bh) end
    elseif choice and not choice.done and #choice.options == 2
        and Ui.yesno(choice.options, choice.cursor, bw, bh) then
      -- the game's Yes / No buttons
    else self:_drawPokeNav(bw, bh) end
    -- the X menu's buttons (ORAS's own bottom-screen menu)
    if self.menu and self.menu.mode == "field" then self.menu:drawBottom(bw, bh) end
    if self.menuOnBottom then self.menu:draw(bw, bh, self.font, self.small) end
  end)
  SS.composeWindow(self)
  pcall(SS.flush, self)
end

-- the field's bottom screen: the PokeNav Plus's place -- where you are, the
-- time, and the party
function Host:_drawPokeNav(w, h)
  local g = love.graphics
  local Text = require("oras.ui.Text")
  g.setColor(0.13, 0.30, 0.52, 1); g.rectangle("fill", 0, 0, w, h)
  g.setColor(0.18, 0.42, 0.70, 1); g.rectangle("fill", 0, 0, w, 26)
  local f = self.field
  Text.print("PokéNav Plus", 8, 5, 15, Text.WHITE)
  Text.print(os.date("%H:%M"), 0, 5, 15, Text.WHITE, w - 8, "right")
  if f and f.zone then Text.print(f:zoneName(f.zone), 8, 32, 14, { 0.85, 0.92, 1, 1 }) end
  for i, mon in ipairs(self.party or {}) do
    local x, y = 8 + ((i - 1) % 2) * 124, 54 + math.floor((i - 1) / 2) * 44
    Text.panel(x, y, 116, 38, 0.6)
    local sp = self.data.pokemon[mon.species]
    Text.print(sp and sp.name or "?", x + 6, y + 3, 12, Text.WHITE)
    Text.print("Lv. " .. mon.level, x, y + 3, 11, Text.WHITE, 110, "right")
    Text.hp(x + 6, y + 22, 104, 7, mon.hp / mon.stats.hp)
  end
  if #(self.party or {}) == 0 then Text.print("No Pokémon yet.", 8, 60, 14, Text.WHITE) end
end

-- the top screen's 2D: loading / error, the place name, the talk window,
-- choices, toasts (and the battle's HUD in a battle)
function Host:_drawTop(w, h, Text)
  local g = love.graphics
  if self.boot and not self.error and not self.status then
    local okB, errB = pcall(self.boot.drawTop, self.boot, w, h)
    if not okB then self:_fail("title / intro draw", errB) end
    return
  end
  if self.battleView and not self.error then
    local okH, errH = pcall(self.battleView.drawHud, self.battleView, w, h, self.font, self.small)
    if not okH then self:_fail("battle hud", errH) end
    return
  end
  local ox, oy, s = Text.top(w, h)
  local f = self.field
  if self.error then
    Text.window(20, 20, w - 40, h - 40)
    Text.print(self.error .. "\n\nPress A or Escape to go back to the launcher.", 36, 36, 18, Text.INK, w - 72)
    return
  end
  -- BOOT LOADS ARE SILENT, like every other game's Play: the first load
  -- (dump, zones, font) and the title / intro sets loading behind the boot
  -- stages show black, no status window. Zone loads in play keep theirs.
  if self.status and (self.boot or self.firstLoad) then return end
  if self.status then
    Text.window(w / 2 - 220, h / 2 - 40, 440, 80)
    Text.print(self.status, w / 2 - 200, h / 2 - 26, 18, Text.INK, 400, "center")
    if self.progress then
      g.setColor(0.8, 0.8, 0.82, 1); g.rectangle("fill", w / 2 - 200, h / 2 + 10, 400, 8, 4, 4)
      g.setColor(0.3, 0.6, 0.95, 1); g.rectangle("fill", w / 2 - 200, h / 2 + 10, 400 * self.progress, 8, 4, 4)
      g.setColor(1, 1, 1, 1)
    end
    return
  end
  if not (f and f.mat) then return end
  -- debug lines (F1)
  if self.showDebug then
    g.setFont(self.small)
    local p = require("oras.gfx.Terrain").perm(f.mat, f.gx, f.gz) or 0
    local info = ("zone %d  matrix %d  tile %d,%d  perm %08X  %s"):format(f.zone or -1, f.mat.id, f.gx, f.gz, p, f.blocked or "")
    local help = "Run: B   Talk: A   Menu: START   Camera: V / SELECT (Q / E turn)   Bottom screen: H   Ghost: R / Tab   Debug: F12   New story: F5   Back: Esc"
    g.setColor(0, 0, 0, 0.6); g.rectangle("fill", 8, h - 48, math.max(self.small:getWidth(info), self.small:getWidth(help)) + 16, 42, 6, 6)
    g.setColor(1, 1, 1, 1)
    g.print(info, 16, h - 44); g.print(help, 16, h - 26)
  end
  if self.toastT then
    local tw = Text.width(self.toast, 15 * s) + 28 * s
    Text.panel(w / 2 - tw / 2, oy + 10 * s, tw, 26 * s, s)
    Text.print(self.toast, w / 2 - tw / 2, oy + 15 * s, 15 * s, Text.WHITE, tw, "center")
  end
  local msg = self:typed(f.events and f.events.text or f.message)
  if msg then Text.message(msg, w, h) end
  -- a script's Yes / No or menu: a list above the window's right end
  local choice = f.events and f.events.choice
  local Ui = require("oras.ui.Ui")
  -- Yes / No goes to the bottom screen's buttons when it is shown (as in
  -- the game); other menus use the game's list window on the top screen
  if choice and not choice.done and self.bottomOn and #choice.options == 2 and Ui.get("yesno") then
    choice = nil
  end
  if choice and not choice.done and Ui.list(choice.options, choice.cursor, w, h) then
    choice = nil
  end
  -- the room clock's setting screen (Events:openClock): HH:MM, the part
  -- being set marked, up / down arrows on it
  local clock = f.events and f.events.clock
  if clock then
    local size = 30 * s
    local cw, ch = 220 * s, 110 * s
    local cx, cy = w / 2 - cw / 2, oy + 30 * s
    Text.panel(cx, cy, cw, ch, s)
    Text.print("Set the clock", cx, cy + 8 * s, 15 * s, Text.WHITE, cw, "center")
    local hh, mm = ("%02d"):format(clock.h), ("%02d"):format(clock.m)
    local fw = Text.width("00", size)
    local colon = Text.width(":", size)
    local x0 = w / 2 - (fw * 2 + colon) / 2
    local ty = cy + 40 * s
    for i, part in ipairs({ { hh, x0 }, { mm, x0 + fw + colon } }) do
      if clock.field == i then
        Text.row(part[2] - 6 * s, ty - 4 * s, fw + 12 * s, size + 10 * s, true, s)
        Text.print("^", part[2], ty - 20 * s, 14 * s, Text.WHITE, fw, "center")
        Text.print("v", part[2], ty + size + 4 * s, 14 * s, Text.WHITE, fw, "center")
      end
      Text.print(part[1], part[2], ty, size, Text.WHITE, fw, "center")
    end
    Text.print(":", x0 + fw, ty, size, Text.WHITE, colon, "center")
  end
  if choice and not choice.done then
    local size = 15 * s
    local cw = 0
    for _, o in ipairs(choice.options) do cw = math.max(cw, Text.width(o[1], size)) end
    cw = cw + 40 * s
    local lh = 24 * s
    local ch = #choice.options * lh + 12 * s
    local cx, cy = ox + 392 * s - cw, oy + 172 * s - ch
    Text.panel(cx, cy, cw, ch, s)
    for i, o in ipairs(choice.options) do
      local ry = cy + 6 * s + (i - 1) * lh
      Text.row(cx + 6 * s, ry, cw - 12 * s, lh - 2 * s, i == choice.cursor, s)
      Text.print(o[1], cx + 18 * s, ry + 3 * s, size, Text.WHITE)
    end
  end
end

-- ------------------------------------------------------------ input / exit

function Host:quit()
  if self.quitting then return end
  self.quitting = true
  pcall(love.mouse.setVisible, true)
  pcall(function() require("oras.audio.Music").stop() end)
  if self.src and self.src.close then pcall(self.src.close) end
  require("src.core.HostShell").toLauncher()
end

function Host:keypressed(key)
  if key == "escape" then return self:quit() end
  -- the name entry takes the PC keyboard: letters arrive as text input,
  -- Backspace / Enter edit and confirm; the arrows still move the sheet's
  -- cursor
  if self.boot and self.boot:wantsText() then
    if self.boot:key(key) then return end
    -- a key bound to a game button (A, B, the D-pad, START ...) is that
    -- button on the on-screen keyboard, as the other generations' naming
    -- screens work; its text input is dropped. Unbound letters type.
    if Input.keyBindings and Input.keyBindings[key] then
      if #key == 1 then self.boot.skipText = key end
    elseif #key == 1 or key == "space" then
      return
    end
  end
  if key == "f12" then return pcall(self.debugDump, self) end
  if key == "f1" then self.showDebug = not self.showDebug return end
  -- H: show / hide the bottom screen (2ND SCREEN = SWAP / CORNER), as L
  -- does on the Gen 4 / Gen 5 ports
  if key == "h" then pcall(require("src.ui.SecondScreen").toggle, self) return end
  -- F5: start the story over (the saved progress is replaced)
  if key == "f5" and self.field and self.field.events and not self.boot then
    pcall(self.newStory, self)
    self.toast, self.toastT = "New story", 2.5
    return
  end
  if key == "v" then return self:cycleCamera() end
  if (key == "q" or key == "e") and self:_freeCam() then
    self.camYawGoal = (self.camYawGoal or self.camYaw or 0) + (key == "q" and 1 or -1) * math.pi / 2
    return
  end
  if self.error and (key == "return" or key == "space" or key == "z") then return self:quit() end
  Input:keypressed(key)
end
function Host:keyreleased(key) Input:keyreleased(key) end
function Host:textinput(t) if self.boot then self.boot:textinput(t) end end

-- TOUCH: a tap (mouse click or touch) on the bottom screen, in its own
-- 256 x 192 space (SecondScreen.toLocal: SWAP / CORNER / TOP-BOTTOM /
-- SIDE BY SIDE in the window, DEVICE through injectTouch); the update loop
-- hands one per tick to the menus and script choices
function Host:_tap(x, y)
  if not self.bottomOn then return end
  local ok, lx, ly = pcall(require("src.ui.SecondScreen").toLocal, self, x, y)
  if not (ok and lx) then return end
  self.taps = self.taps or {}
  if #self.taps < 4 then self.taps[#self.taps + 1] = { lx, ly } end
end

function Host:mousepressed(x, y, button, istouch)
  if button == 1 and not istouch then self:_tap(x, y) end
end

function Host:touchpressed(id, x, y) self:_tap(x, y) end

-- a tap on the Yes / No buttons of the bottom screen -> option index
function Host:_tapChoice(tap)
  local f = self.field
  local c = f and f.events and f.events.choice
  if not c or c.done or #c.options ~= 2 then return nil end
  return require("oras.ui.Ui").hitYesNo(tap[1], tap[2])
end
function Host:gamepadpressed(j, b)
  if b == "guide" then return self:quit() end
  Input:gamepadpressed(j, b)
end
function Host:gamepadreleased(j, b) Input:gamepadreleased(j, b) end
function Host:gamepadaxis(j, a, v) Input:gamepadaxis(j, a, v) end
function Host:joystickpressed(j, b) Input:joystickpressed(j, b) end
function Host:joystickreleased(j, b) Input:joystickreleased(j, b) end
function Host:joystickaxis(j, a, v) Input:joystickaxis(j, a, v) end
function Host:joystickhat(j, h, d) Input:joystickhat(j, h, d) end
function Host:hasPointerScreen() return false end

return R
