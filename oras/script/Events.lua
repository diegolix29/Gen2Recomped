-- ORAS FIELD EVENTS: runs a zone's AMX script (oras/script/Vm.lua) for a
-- person the player talks to, frame by frame, and gives the scripts the
-- natives found so far. No graphics: the field holds one of these and the
-- runtime draws `events.text` as the message box.
--
--   local ev = Events.new({ script = fn(zoneId) -> AMX bytes,
--                           lines = fn(bank) -> { [i] = text },
--                           player = { name = "Brendan", female = false },
--                           log = field.log })
--   ev:talk(zoneId, bank, scriptNumber, person)   -- true if it started
--   while ev:busy() do ev:update(dt, { a = pressed }) end
--
-- NATIVES ARE HASHES (oras/script/Amx.lua); the names below come from
-- oras/tools/event_trace.lua on Littleroot / Oldale / Route 101 (README step
-- 6). Unknown natives return 0 and are counted in ev.unknown for F12.
--
-- SLEEP: the scripts' wait helper calls `wait`(n) and then HALT 12 (Pawn's
-- AMX_ERR_SLEEP); every wait loop -- message, movement, fades -- polls its
-- native and sleeps one frame while it says "not yet". So one resume per
-- frame, and a poll that never finishes is cut off after STUCK frames.

local Vm = require("oras.script.Vm")
local A = require("oras.script.Amx")

local E = {}
E.__index = E

E.STUCK = 90                -- frames an event may wait with nothing on screen
E.STEPS = 200000            -- VM steps per resume
E.POLL_DONE = 20            -- idle frames before an unnamed poll counts as done
E.STUCK_WAIT = 900          -- frames of plain wait(1) pauses (no poll) before giving up

-- hash -> name. Work ids: 0x4000.. saved (flags / story progress), 0x8000..
-- temporary (0x8011 = the person being talked to, 0x8016 = "talking").
E.NAMES = {
  ["0B13A389"] = "wait",          -- (frames): the script sleeps after it
  ["8E50F765"] = "getWork",       -- (id) -> value
  ["8E55F629"] = "setWork",       -- (id, value)
  ["9ADF1616"] = "message",       -- (line of the zone's story bank, 0, person, ... 19 args)
  ["C8E7FB61"] = "messageDone",   -- () -> 1 once the player closed the box
  ["358B0372"] = "messageClose",  -- ()
  ["194F0128"] = "moveBegin",     -- (person)
  ["F0882C66"] = "moveStep",      -- (code, count, ?, ?) 7 = face the player
  ["7D6B7345"] = "moveEnd",       -- ()
  ["15F86E59"] = "moveDone",      -- (person or -1) -> 1 when finished
  ["AE0AE11E"] = "waitDone",      -- () -> 1 (a wait loop's poll; unnamed yet)
  ["B295378D"] = "waitDone",      -- () polled until non-zero (Oldale guide, Birch)
  ["0AD9D8D8"] = "waitDone",      -- (0, 0) polled until non-zero (Mom's scene)
  ["4190ECEC"] = "busy",          -- () the script sleeps WHILE it is non-zero: 0
  -- FLAGS: a person whose spawn flag (record word 5) is SET is not there.
  -- New game (a/0/2/9 #51, event 9600) sets 311 of them with 13413496;
  -- Birch's rescue ends with ACCBBBD7(602) to send him away; 133DAA6A
  -- clears (brings a person in).
  ["13413496"] = "setFlag",       -- (flag)
  ["ACCBBBD7"] = "setFlag",       -- (flag) -- also the person leaves now?
  ["133DAA6A"] = "clearFlag",     -- (flag)
  -- SCRIPTED MOVEMENT (traced on Littleroot / Oldale / Route 101 cutscenes):
  -- moveBegin(person) .. moveStep(code, dir, count, 1) .. moveEnd() queues a
  -- list for one person (255 = the player); dir 0 up 1 down 2 left 3 right,
  -- 9 = none (emotes / pauses). moveTo(code, x, mode, y, ..): mode 2 walks
  -- to tile (x, y), mode 3 too (TV scene: the player to 9,14). The field plays the
  -- queues (oras/field/Field.lua stepActors); moveDone polls them.
  ["8E23B028"] = "moveTo",
  ["D7D30480"] = "hidePerson",    -- (person) leaves now (Birch / May after their scene)
  ["D7D3CEEE"] = "showPerson",    -- (person) comes in now (Mom out of the house)
  ["4114A564"] = "placePerson",   -- (x, ?, y, person)
  -- TEXT VARS: slot k fills {VAR k+1}
  ["B25ED5E2"] = "playerVar",     -- (1, slot, 0) the player's name
  ["2654DE74"] = "itemVar",       -- (slot, item, count)
  ["B5F607FA"] = "pocketVar",     -- (slot, pocket)
  -- (slot, ?, digits, what): the room clock's "hour hand was set to {VAR1}
  -- and the minute hand to {VAR2}" passes (0, 0, 2, 0) and (1, 0, 2, 2):
  -- what 0 = hour, 2 = minute. ORAS reads the 3DS clock: here the PC's.
  ["6089524B"] = "timeVar",
  -- THE ROOM CLOCK (shared 10582 with work 0x4082 = 2, traced 2026-11-27):
  -- line 34, camera to the clock, 3535660A() = the clock-setting screen,
  -- then 8D711D46() / B5977D74() (read as hour / minute) feed timeVar for
  -- line 74, then Mom comes up (person 2: line 38) and 0x4082 = 3
  ["3535660A"] = "clockSet",
  ["8D711D46"] = "clockHour",
  ["B5977D74"] = "clockMinute",
  -- CHOICES: the pick goes to work 0x8010 (E.ANSWER), the script reads it
  -- after its poll says done. Yes / No: 1 = Yes, 0 = No (the fossils:
  -- 1 takes it, 0 "left the Root Fossil alone"). Menus: menuBegin(x, y,
  -- default, cancel), menuAdd(line of the zone's story bank, value) per
  -- option, then menuShow polled like yesNo (Oldale-style shops, the
  -- Mauville stone seller, "Do you know what?" kids).
  ["0511B06E"] = "yesNo",         -- (0, 0, 0, 0) polled: 1 once answered
  ["75321BA3"] = "menuBegin",     -- (x, y, default, cancel, 0, 0)
  ["7903FD3E"] = "menuAdd",       -- (line, value, 0)
  ["5CB69D67"] = "menuShow",      -- () polled: 1 once picked
}

E.ANSWER = 0x8010

-- SCRIPT CAMERA (traced on Littleroot's arrival, shared event 9880, the
-- new game's first scene): cameraSet(0, eye x, y, z, target x, y, z, fov,
-- roll) places it at once, cameraGoal (same arguments) names where it goes,
-- cameraMove(0, frames, ease, 0) moves there over that many frames (0 = a
-- cut; 360 for the pan over the town), cameraReset() gives the camera back
-- to the field. Numbers are 32-bit floats in game world units (18 a tile,
-- the field's own: the pan ends over tile 100, 172 by the house).
-- D2BE92AB follows each move (an apply; nothing to do here).
E.NAMES["3E91BF6C"] = "cameraSet"
E.NAMES["8AC7E782"] = "cameraGoal"
E.NAMES["C63B48DA"] = "cameraMove"
E.NAMES["D2BE92AB"] = "cameraApply"
E.NAMES["DB16CBCE"] = "cameraReset"
E.CAMERA_FPS = 30

-- a cell's bits as an IEEE single
function E.f32(v)
  v = tonumber(v) or 0
  if v < 0 then v = v + 4294967296 end
  local sign = v >= 2147483648 and -1 or 1
  local e = math.floor(v / 8388608) % 256
  local m = v % 8388608
  if e == 0 then return sign * m * 2 ^ -149 end
  if e == 255 then return 0 end
  return sign * (1 + m / 8388608) * 2 ^ (e - 127)
end

local function camOf(args)
  local f = E.f32
  local fov = f(args[8])
  return { eye = { f(args[2]), f(args[3]), f(args[4]) }, focus = { f(args[5]), f(args[6]), f(args[7]) },
           fov = math.rad((fov > 1 and fov < 120) and fov or 30) }
end

-- the script's camera now (nil = the field's own), advanced by update
function E:cameraNow()
  local a = self.camAnim
  if a then
    local t = math.max(0, math.min(1, a.t / math.max(1, a.frames)))
    if a.ease ~= 0 then t = t * t * (3 - 2 * t) end
    local function mix(p, q) return { p[1] + (q[1] - p[1]) * t, p[2] + (q[2] - p[2]) * t, p[3] + (q[3] - p[3]) * t } end
    local cam = { eye = mix(a.from.eye, a.to.eye), focus = mix(a.from.focus, a.to.focus),
                  fov = a.from.fov + (a.to.fov - a.from.fov) * t }
    if t >= 1 then self.camera, self.camAnim = a.to, nil end
    return cam
  end
  return self.camera
end

-- SCREENS A SCRIPT WAITS ON (step 7): the native pauses the script (like
-- callEvent) and sets self.app; the runtime shows the screen and calls
-- appDone, and the script carries on from the native.
--   starterPick(1, 1)  Birch's bag (Route 101 person 0, an item model,
--                  event 4): the pick goes to work 0x4030 (0 / 1 / 2) --
--                  the script reads it right after
--   firstBattle(pick, 1)  the Poochyena that jumped Birch, fought with the
--                  starter just picked; Birch's "Whew... You saved my
--                  hide" follows. Only Route 101 is known to call it with
--                  1 (another event passes 0): read only there for now.
--   wildBattle(1, species, form, 5, 0, x, y, setup)  a DexNav hidden
--                  Pokemon: the rival's lesson on Route 101 (event 9,
--                  Poochyena 261, "There's a tail sticking out!") and Route
--                  102's (263 / Ralts / 283). The 4th argument is read as
--                  the level (unconfirmed).
-- (AFF52EF1, first taken for the bag, is part of the DexNav lesson.)
-- ITEMS: addItem(item, count) -- Oldale's Potion (17, 1); 8D631FFE the
-- same with another presentation (both seen giving key items / TMs);
-- itemCount(item) answers how many the bag holds (scripts branch on it)
E.NAMES["8D5E8E31"] = "addItem"
E.NAMES["8D631FFE"] = "addItem"
E.NAMES["BF3BFFDD"] = "itemCount"
E.NAMES["43C27227"] = "starterPick"
E.NAMES["1B0B8B06"] = "firstBattle"
E.NAMES["AE0E6742"] = "wildBattle"
E.STARTER_WORK = 0x4030
E.STARTERS = { [0] = 252, 255, 258 }   -- Treecko, Torchic, Mudkip
E.STARTER_LEVEL = 5
E.FIRST_BATTLE = { zone = 23, species = 261, level = 2 }   -- Poochyena Lv. 2

-- the bag's pick as a list (also used to repair a story saved past the
-- bag with no starter: the first build missed the bag's native)
function E:openStarterPick(after)
  local opts = {}
  for i = 0, 2 do
    local sp = E.STARTERS[i]
    opts[#opts + 1] = { (self.opts.speciesName and self.opts.speciesName(sp)) or ("#" .. sp), i }
  end
  self.app = { kind = "starter" }
  self.lastText = "Choose a Pokemon from Professor Birch's Bag!"
  self:openChoice(opts, 0, nil)
  self.choice.onDone = function(i)
    i = i or 0
    self.works[E.STARTER_WORK] = i
    if self.opts.giveMon then self.opts.giveMon(E.STARTERS[i], E.STARTER_LEVEL) end
    self.app = nil
    if after then after(i) end
  end
end

-- the game's clock: the PC's time plus the offset the room clock set
-- (kept in the story, like the cartridge keeps its own clock)
function E:now() return os.time() + (self.clockOffset or 0) end

-- the clock-setting screen (3535660A): hour then minute, up / down to
-- change, A on to the minute / to confirm, B back to the hour
function E:openClock()
  local t = os.date("*t", self:now())
  self.clock = { h = t.hour, m = t.min, field = 1 }
  self.app = { kind = "clock" }
end

function E:updateClock(input)
  local c = self.clock
  input = input or {}
  local was = c.h * 60 + c.m
  if input.upPressed or input.downPressed then
    local d = input.upPressed and 1 or -1
    if c.field == 1 then c.h = (c.h + d) % 24 else c.m = (c.m + d) % 60 end
  end
  if input.rightPressed then c.field = 2 end
  if input.leftPressed then c.field = 1 end
  local sfx = self.opts.sfx
  if input.a and c.field == 1 then
    c.field = 2
    if sfx then sfx("SEQ_SE_DECIDE1") end
  elseif input.a then
    local t = os.date("*t", self:now())
    -- the offset that makes "now" read the time set (seconds from 0)
    self.clockOffset = (self.clockOffset or 0) + ((c.h - t.hour) * 60 + (c.m - t.min)) * 60 - t.sec
    self.clock, self.app = nil, nil
    if sfx then sfx("SEQ_SE_DECIDE1") end
    return
  elseif input.b and c.field == 2 then
    c.field = 1
    if sfx then sfx("SEQ_SE_CANCEL1") end
  elseif sfx and was ~= c.h * 60 + c.m then
    sfx("SEQ_SE_SELECT1")
  end
  self.idle = 0
end

function E:appDone(result)
  self.app = nil
  self.lastBattle = result
end

-- SHARED EVENTS: event numbers a zone's main does not switch on (people
-- 10591, triggers 10600 in the player's house, new game 9600) live in the
-- shared field scripts a/0/2/9 (85 files, each its own set). Zone mains
-- also hand off with callEvent(n) (zone 6 events 1-5 -> 9880-9884).
E.SHARED = "a/0/2/9"
E.NAMES["74D78DAD"] = "callEvent"     -- (event) run it, then come back
-- a shared file's lines: the zone's bank when it has the line (Littleroot's
-- arrival 9880, member 78, speaks from bank 66), else story bank
-- SHARED_TEXT_BASE + member (member 47, the player's / rival's houses ->
-- 253; the house zones' own banks hold blanks for those lines)
E.SHARED_TEXT_BASE = 206
-- 0473BE4E: one coordinate a call; Littleroot's arrival (9880) makes three
-- -- 3123, 100, 1809 = world z, ?, x: the player at tile (100, 173) inside
-- the truck (oras/field/Truck.lua)
E.NAMES["0473BE4E"] = "placePlayer"
E.NAMES["21D6FFB6"] = "warp"          -- (zone, x, ?, y, ?) "H-help me!" -> Route 101 100,154
-- 59008363() -> the player's gender, 0 boy / 1 girl (found 2026-11-27: the
-- new-game script 9600 sets flags 518 605 606 608 999 on 0 and 517 604 607
-- 609 998 on 1 -- whose house / Mom / rival show; 9880 asks it first).
-- Unknown, it returned 0: May got Brendan's side (Mom from the right house)
E.NAMES["59008363"] = "playerGender"

-- Where a scene's people stand when it starts, for scenes whose own script
-- never places them (the game code does). Littleroot arrival 9880: Mom
-- (person 6, record at 100,175) walks 4 toward the player (boy: dir 3 / +x,
-- girl: dir 2 / -x), talks, walks 4 back, then 1 up into the door 9880
-- opens -- C0FE70B5(94,171) boy / (106,171) girl -- so she starts right
-- under HER house door. Left at her record she walked to the rival's house.
E.SCENE_PLACE = {
  [9880] = function(female)
    return { { id = 6, x = female and 106 or 94, y = 172 } }
  end,
  -- the house's TV scene (10583, 0x4082 = 3, after the clock): Mom (person
  -- 7, record by the door 15,18; the arrival left her at 17,16) waits by
  -- the TV -- boy: TV 8,12, the player walked to 9,14, Mom faces right
  -- (3) to him, both step left (2) and face up; girl (mirrored house): TV
  -- 16,12, player 15,14, Mom faces left, both step right
  [10583] = function(female)
    return { { id = 7, x = female and 16 or 8, y = 14 } }
  end,
}

-- message(line, 0, speaker, box, 0, bank): a non-zero 6th arg reads the line
-- from a shared bank -- 170 = story member 260, the "obtained / put in the
-- Pocket" lines (Oldale's Potion gift showed the PC woman's line 0 and the
-- town sign's line 9 from its own bank). Lines the shared bank lacks come
-- from the zone's bank.
E.SHARED_BANKS = { [170] = 260 }
E.POCKETS = { [0] = "Items", "Medicine", "TMs & HMs", "Berries", "Key Items" }

-- the new-game script: common field script a/0/2/9 member 51, whose main
-- switches 9600 / 9601 / 9602 (9600 = flags only; 9601 also sets work
-- 0x4082 and six 27xx flags; 9602 looks like a daily reset)
E.NEW_GAME = { archive = "a/0/2/9", member = 51, event = 9600 }

function E.new(opts)
  local self = setmetatable({}, E)
  self.opts = opts or {}
  self.log = self.opts.log or {}
  self.works = {}
  self.flags = {}
  self.amx = {}
  self.unknown = {}
  self.vars = {}
  self.moves = {}             -- person -> queued steps (the field plays them)
  self.placements = {}        -- { person, x, y } for the field to apply
  self.override = {}          -- "zone/person" -> true (here) / false (gone)
  return self
end

-- (a pick or a battle opened with no script running -- the bag repair --
-- counts too)
function E:busy()
  return self.vm ~= nil or self.pages ~= nil or self.choice ~= nil or self.app ~= nil or next(self.moves) ~= nil
end

-- open a choice list over the last message: options = { {text, value} }
function E:openChoice(options, cursor, cancel)
  self.choice = { options = options, cursor = math.max(1, math.min(#options, (cursor or 0) + 1)),
                  cancel = cancel, done = false }
  -- the question stays on screen under the list
  self.text = self.lastText
end

-- a choice native's poll: 0 while open (opening it on the first call),
-- 1 once picked, with the value in work E.ANSWER
function E:pollChoice(open)
  local c = self.choice
  if not c then
    open()
    return 0
  end
  if not c.done then return 0 end
  self.works[E.ANSWER] = c.value or 0
  self.choice, self.text = nil, nil
  return 1
end

function E:flag(id) return self.flags[id] == true end

-- run the new-game script straight through (it only sets flags and works)
function E:newGame(bytes)
  local h = bytes and A.parse(bytes)
  if not h then return false end
  local saved = self.h
  self.h = h
  local vm = Vm.new(h, function(idx, args) return self:native(idx, args) end)
  local r, why = vm:event(E.NEW_GAME.event, 2000000)
  local n = 0
  while why == "sleep" and n < 100 do n = n + 1; r, why = vm:resume(2000000) end
  self.h = saved
  local count = 0
  for _ in pairs(self.flags) do count = count + 1 end
  self.log[#self.log + 1] = ("new game: %d flags set (%s)"):format(count, tostring(why))
  return true
end

function E:parsed(zoneId)
  local h = self.amx[zoneId]
  if h == nil then
    local bytes = self.opts.script and self.opts.script(zoneId)
    h = bytes and #bytes > 0 and A.parse(bytes) or false
    self.amx[zoneId] = h
  end
  return h or nil
end

-- {VAR1} = the player's name for now (the scripts fill other slots through
-- natives not named yet), {GENDER 255 a|b} = the player's form, the rest
-- of the markup dropped.
function E:resolve(s)
  local p = self.opts.player or {}
  local vars = self.vars or {}
  s = s:gsub("{VAR(%d+)}", function(n)
    n = tonumber(n)
    return vars[n] or (n == 1 and (p.name or "Brendan")) or "..."
  end)
  s = s:gsub("{GENDER (%d+) ([^|}]*)|([^}]*)}", function(slot, a, b)
    return (slot == "255" and p.female) and b or a
  end)
  s = s:gsub("{PLURAL %d+ ([^|}]*)|([^}]*)}", "%2")
  -- numbers: {CMD 02xx slot} (0-based slot, the clock's hour / minute)
  s = s:gsub("{CMD 02%x%x (%d+)[^}]*}", function(slot)
    return vars[tonumber(slot) + 1] or "..."
  end)
  s = s:gsub("{CMD [^}]*}", ""):gsub("  +", " ")
  return s
end

function E:showLine(line, shared, vm)
  local text = self.lines and self.lines[line]
  if (text == nil or text == "") and vm and vm.sharedMember and self.opts.lines then
    local own = self.opts.lines(E.SHARED_TEXT_BASE + vm.sharedMember)
    if own and own[line] and own[line] ~= "" then text = own[line] end
  end
  local bank = shared and E.SHARED_BANKS[shared]
  if bank and self.opts.lines then
    local other = self.opts.lines(bank)
    if other and other[line] and other[line] ~= "" then text = other[line] end
  end
  if not text then
    self.log[#self.log + 1] = ("event: message line %s missing from bank %s"):format(tostring(line), tostring(self.bank))
    text = ("(line %s)"):format(tostring(line))
  end
  text = self:resolve(text)
  -- SCROLL / CLEAR render as a blank line: one page each
  local pages = {}
  for page in (text .. "\n\n"):gmatch("(.-)\n\n+") do
    if page:match("%S") then pages[#pages + 1] = page end
  end
  if #pages == 0 then pages[1] = text end
  self.pages, self.page = pages, 1
  self.text = pages[1]
  self.lastText = pages[#pages]
  self.shown = (self.shown or 0) + 1
end

function E:native(idx, args, vm)
  local h = vm and vm.h or self.h
  local nat = h.natives[idx + 1]
  local hash = ("%08X"):format(nat and nat.hash or 0)
  local name = E.NAMES[hash]
  if name ~= "wait" then self.polled = true end
  if name == "wait" then self.sleepFor = math.max(1, args[1] or 1); return 0
  elseif name == "getWork" then return self.works[args[1]] or 0
  elseif name == "setWork" then self.works[args[1]] = args[2] or 0; return 0
  elseif name == "message" then self:showLine(args[1], args[6], vm); return 0
  elseif name == "messageDone" then return self.pages and 0 or 1
  elseif name == "messageClose" then self.pages, self.text = nil, nil; return 0
  elseif name == "setFlag" then self.flags[args[1]] = true; return 0
  elseif name == "clearFlag" then self.flags[args[1]] = nil; return 0
  elseif name == "moveBegin" then self.moveId, self.queue = args[1], {}; return 0
  elseif name == "moveStep" then
    if self.queue then self.queue[#self.queue + 1] = { code = args[1], dir = args[2], count = args[3] or 1 } end
    return 0
  elseif name == "moveTo" then
    if self.queue then
      self.queue[#self.queue + 1] = { code = args[1], to = true, x = args[2], mode = args[3], y = args[4] }
    end
    return 0
  elseif name == "moveEnd" then
    if self.queue and self.moveId and #self.queue > 0 then
      local q = self.moves[self.moveId] or {}
      for _, st in ipairs(self.queue) do q[#q + 1] = st end
      self.moves[self.moveId] = q
    end
    self.queue = nil
    return 0
  elseif name == "moveDone" then
    local id = args[1]
    if id == nil or id < 0 then return next(self.moves) == nil and 1 or 0 end
    return self.moves[id] == nil and 1 or 0
  elseif name == "hidePerson" then self.override[self.zone .. "/" .. args[1]] = false; return 0
  elseif name == "showPerson" then self.override[self.zone .. "/" .. args[1]] = true; return 0
  elseif name == "placePerson" then
    self.placements[#self.placements + 1] = { id = args[4], x = args[1], y = args[3] }
    -- a person a scene places is there, spawn flag or not (the lab's
    -- arrival, zone 227 event 1: Birch = person 1, flag 600 stays set by
    -- the new game; the scene places him at the door and walks him in --
    -- he never came, user 2026-11-28). 255 = the player.
    if args[4] and args[4] ~= 255 and self.zone then self.override[self.zone .. "/" .. args[4]] = true end
    return 0
  elseif name == "playerVar" then
    self.vars[(args[2] or 0) + 1] = (self.opts.player or {}).name or "Brendan"; return 0
  elseif name == "itemVar" then
    local item = self.opts.names and self.opts.names("item", args[2])
    self.vars[(args[1] or 0) + 1] = item or ("item " .. tostring(args[2])); return 0
  elseif name == "clockSet" then
    self:openClock()
    if vm then vm.yieldNow = true end
    return 0
  elseif name == "clockHour" then return os.date("*t", self:now()).hour
  elseif name == "clockMinute" then return os.date("*t", self:now()).min
  elseif name == "timeVar" then
    local t = os.date("*t", self:now())
    local v = (args[4] == 2) and t.min or (args[4] == 1 and t.sec) or t.hour
    self.vars[(args[1] or 0) + 1] = (args[4] == 2) and ("%02d"):format(v) or tostring(v)
    return 0
  elseif name == "pocketVar" then
    self.vars[(args[1] or 0) + 1] = E.POCKETS[args[2] or 0] or "Items"; return 0
  elseif name == "yesNo" then
    return self:pollChoice(function()
      self:openChoice({ { "Yes", 1 }, { "No", 0 } }, 0, 2)
    end)
  -- menuBegin / menuAdd are polled until non-zero (ready)
  elseif name == "menuBegin" then self.menu = { cursor = args[3] or 0, cancel = args[4] or 0 }; return 1
  elseif name == "menuAdd" then
    if self.menu then
      local text = self.lines and self.lines[args[1]] or ("(line " .. tostring(args[1]) .. ")")
      self.menu[#self.menu + 1] = { self:resolve(text):gsub("\n", " "), args[2] or #self.menu }
    end
    return 0
  elseif name == "menuShow" then
    return self:pollChoice(function()
      local m = self.menu or {}
      self.menu = nil
      local opts = {}
      for i, o in ipairs(m) do opts[i] = o end
      if #opts == 0 then opts[1] = { "OK", 0 } end
      -- B on a cancellable menu takes the last option (the shops' "Quit")
      self:openChoice(opts, m.cursor, m.cancel ~= 0 and #opts or nil)
    end)
  elseif name == "callEvent" then
    if vm then self.pendingCall, vm.yieldNow = args[1], true end
    return 0
  elseif name == "warp" then
    self.warpTo = { zone = args[1], x = args[2], y = args[4] }
    return 0
  elseif name == "playerGender" then
    return (self.opts.player or {}).female and 1 or 0
  elseif name == "placePlayer" then
    self.placeVals = self.placeVals or {}
    local pv = self.placeVals
    pv[#pv + 1] = args[1] or 0
    if #pv == 3 and self.noPlacePlayer then
      self.placeVals = nil
    elseif #pv == 3 then
      local TILE = 18
      self.placements[#self.placements + 1] = { id = 255, x = math.floor(pv[3] / TILE), y = math.floor(pv[1] / TILE) }
      self.placeVals = nil
    end
    return 0
  elseif name == "addItem" then
    if self.opts.addItem then self.opts.addItem(args[1], args[2] or 1) end
    return 1
  elseif name == "itemCount" then
    return self.opts.itemCount and self.opts.itemCount(args[1]) or 0
  elseif name == "starterPick" then
    self:openStarterPick()
    if vm then vm.yieldNow = true end
    return 0
  elseif name == "firstBattle" then
    local fb = E.FIRST_BATTLE
    if self.zone == fb.zone and args[2] == 1 then
      self.app = { kind = "battle" }
      self.battleRequest = { species = fb.species, form = 0, level = fb.level, noRun = true, scripted = true }
      if vm then vm.yieldNow = true end
    end
    return 0
  elseif name == "wildBattle" then
    self.app = { kind = "battle" }
    self.battleRequest = { species = args[2], form = args[3] or 0, level = math.max(1, args[4] or 5),
                           noRun = true, scripted = true }
    if vm then vm.yieldNow = true end
    return 0
  elseif name == "cameraSet" then self.camera, self.camAnim = camOf(args), nil; return 0
  elseif name == "cameraGoal" then self.camGoal = camOf(args); return 0
  elseif name == "cameraMove" then
    local goal = self.camGoal
    if goal then
      local from = self:cameraNow() or (self.opts.currentCamera and self.opts.currentCamera())
      local frames = tonumber(args[2]) or 0
      if frames <= 0 or not from then self.camera, self.camAnim = goal, nil
      else self.camAnim = { from = from, to = goal, frames = frames, t = 0, ease = args[3] or 0 } end
    end
    return 0
  elseif name == "cameraReset" then self.camera, self.camAnim, self.camGoal = nil, nil, nil; return 0
  elseif name == "waitDone" then return 1
  elseif name then return 0
  end
  self.unknown[hash] = (self.unknown[hash] or 0) + 1
  -- an unnamed native still polled after POLL_DONE idle frames is a wait
  -- loop (they all poll until non-zero): say it is done
  if (self.idle or 0) > E.POLL_DONE then return 1 end
  return 0
end

function E:talk(zoneId, bank, script, person)
  local h = self:parsed(zoneId)
  if not h then return false end
  self.h, self.zone, self.bank, self.script = h, zoneId, bank, script
  self.lines = self.opts.lines and self.opts.lines(bank) or nil
  self.pages, self.text, self.shown, self.idle, self.sleepFor = nil, nil, 0, 0, nil
  self.vars, self.queue, self.moves, self.placements = {}, nil, {}, {}
  self.choice, self.menu, self.lastText = nil, nil, nil
  self.works[0x8011] = person and person.id or 0
  self.stack, self.pendingCall, self.warpTo = {}, nil, nil
  self.vm = self:_start(script)
  if not self.vm then return false end
  return self:_after(self.vm:event(script, E.STEPS))
end

-- the main switch's case values of a parsed file (cached on it)
local function cases(h, vm)
  if h.cases then return h.cases end
  h.cases = {}
  local c = h.cip / 4
  for _, ins in ipairs(vm.list) do
    if ins.at >= c and ins.name == "CASETBL" then
      for i = 0, ins.cases - 1 do h.cases[ins.args[3 + 2 * i]] = true end
      break
    end
  end
  return h.cases
end

-- event -> shared file member, built on first use (85 small parses)
function E:sharedMember(event)
  if not self.sharedMap then
    self.sharedMap, self.sharedH = {}, {}
    local count = self.opts.sharedCount and self.opts.sharedCount() or 0
    for m = 0, count - 1 do
      local ok, h = pcall(A.parse, self.opts.shared(m))
      if ok and h then
        local okv, vm = pcall(Vm.new, h)
        if okv then
          self.sharedH[m] = h
          for v in pairs(cases(h, vm)) do
            if v >= 0 and self.sharedMap[v] == nil then self.sharedMap[v] = m end
          end
        end
      end
    end
  end
  local m = self.sharedMap[event]
  return m, m and self.sharedH[m]
end

-- SCENES: a zone script's data section lists (event, work, value) triples
-- ending in -1 -- the zone runs `event` when it is entered (and while the
-- player stands in it) with `work` == `value`. Littleroot: 1 when 0x4082 = 0
-- (a new game: the moving-truck arrival), 2 / 5 / 3 / 4 at 0x4070 = 3 / 7 /
-- 9 / 11, 6-8 at 0x40F7 = 1 / 4 / 7; the player's house: 1 at 0x4082 = 1.
-- Found as the longest run of triples whose events are the main's cases
-- and whose works are saved story works (0x4000..), followed by -1.
function E:scenes(zoneId)
  self.sceneCache = self.sceneCache or {}
  if self.sceneCache[zoneId] then return self.sceneCache[zoneId] end
  local out = {}
  local h = self:parsed(zoneId)
  if h then
    local okv, vm = pcall(Vm.new, h)
    local cs = okv and cases(h, vm) or {}
    local d = {}
    for i = h.codeCells + 1, h.codeCells + (h.dataCells or 0) do d[#d + 1] = h.cells[i] end
    local best = {}
    local i = 1
    while i <= #d do
      local run, j = {}, i
      while j + 2 <= #d and d[j] > 0 and cs[d[j]] and d[j + 1] >= 0x4000 and d[j + 1] < 0x8000
        and d[j + 2] >= 0 and d[j + 2] < 0x10000 do
        run[#run + 1] = { event = d[j], work = d[j + 1], value = d[j + 2] }
        j = j + 3
      end
      if #run > 0 and d[j] == -1 and #run > #best then best = run end
      i = (#run > 0) and j or (i + 1)
    end
    out = best
  end
  self.sceneCache[zoneId] = out
  return out
end

-- the first scene of the zone whose work holds its value
function E:sceneFor(zoneId)
  for _, sc in ipairs(self:scenes(zoneId)) do
    if (self.works[sc.work] or 0) == sc.value then return sc end
  end
  return nil
end

-- story state to save / load (saved works 0x4000.. and flags)
function E:story()
  local works, flags = {}, {}
  for k, v in pairs(self.works) do if k >= 0x4000 and k < 0x8000 and v ~= 0 then works[k] = v end end
  for k in pairs(self.flags) do flags[#flags + 1] = k end
  table.sort(flags)
  return { works = works, flags = flags, clockOffset = self.clockOffset }
end

function E:setStory(st)
  self.works, self.flags = {}, {}
  self.clockOffset = st and tonumber(st.clockOffset) or nil
  for k, v in pairs(st and st.works or {}) do self.works[tonumber(k)] = v end
  for _, f in ipairs(st and st.flags or {}) do self.flags[f] = true end
end

-- a VM for `event`: the zone's own main if it switches on it, else the
-- shared file that does (nil when neither has it)
function E:_start(event)
  local fn = function(idx, args, vm) return self:native(idx, args, vm) end
  local zv = Vm.new(self.h, fn)
  if cases(self.h, zv)[event] or not self.opts.shared then return zv end
  local m, h = self:sharedMember(event)
  if not h then return zv end
  local v = Vm.new(h, fn)
  v.sharedMember = m
  return v
end

function E:_after(r, why)
  -- a callEvent paused this VM: run the called event, come back after
  if why == "sleep" and self.pendingCall then
    local event = self.pendingCall
    self.pendingCall = nil
    local child = self:_start(event)
    local pre = E.SCENE_PLACE[event]
    if pre then
      for _, pl in ipairs(pre((self.opts.player or {}).female)) do
        self.placements[#self.placements + 1] = pl
      end
    end
    if child then
      self.stack[#self.stack + 1] = self.vm
      self.vm = child
      return self:_after(child:event(event, E.STEPS))
    end
    return self:_after(self.vm:resume(E.STEPS))
  end
  if why == "sleep" then return true end
  if r == nil then
    self.log[#self.log + 1] = ("event zone %d script %d stopped: %s"):format(self.zone, self.script, tostring(why))
  end
  if self.stack and #self.stack > 0 then
    self.vm = table.remove(self.stack)
    return self:_after(self.vm:resume(E.STEPS))
  end
  self.vm = nil
  -- the field takes its camera back when the event is over
  self.camera, self.camAnim, self.camGoal = nil, nil, nil
  -- a box still up when the event ends stays until A (busy() says so)
  return self.shown > 0
end

function E:update(dt, input)
  if self.camAnim then self.camAnim.t = self.camAnim.t + (dt or 0) * E.CAMERA_FPS end
  local c = self.choice
  if c and not c.done then
    input = input or {}
    if input.upPressed then c.cursor = (c.cursor - 2) % #c.options + 1 end
    if input.downPressed then c.cursor = c.cursor % #c.options + 1 end
    -- input.pick: a tapped option (the bottom screen's Yes / No)
    if input.pick and c.options[input.pick] then c.cursor = input.pick end
    local was = c.cursor
    local pick = input.pick or (input.a and c.cursor) or (input.b and c.cancel) or nil
    if pick then c.done, c.value = true, c.options[pick][2] end
    if self.opts.sfx then
      if pick then self.opts.sfx(input.b and not input.a and "SEQ_SE_CANCEL1" or "SEQ_SE_DECIDE1")
      elseif c.cursor ~= was then self.opts.sfx("SEQ_SE_SELECT1") end
    end
    if not c.done then self.idle = 0; return end
    -- a screen's own pick (the starter bag): handled here, not polled
    if c.onDone then
      self.choice, self.text = nil, nil
      c.onDone(c.value)
      self.idle = 0
      return
    end
  end
  -- the room clock's setting screen
  if self.clock then return self:updateClock(input) end
  -- a screen is up (the battle): the script waits for appDone
  if self.app then self.idle = 0; return end
  if self.pages then
    if input and input.a then
      if self.opts.sfx then self.opts.sfx("SEQ_SE_MESSAGE") end
      if self.page < #self.pages then
        self.page = self.page + 1
        self.text = self.pages[self.page]
      else
        self.pages, self.text = nil, nil
      end
    end
    if self.pages then return end
  end
  if not self.vm then return end
  if self.sleepFor and self.sleepFor > 1 then self.sleepFor = self.sleepFor - 1; return end
  self.sleepFor = nil
  -- people walking (the field said so this frame) is not being stuck
  -- nor is a scripted pause: a resume that only called wait (house scene's
  -- beat after the movers leave), up to STUCK_WAIT frames
  self.waitFrames = self.onlyWaited and (self.waitFrames or 0) + 1 or 0
  if self.movesTicked or (self.onlyWaited and self.waitFrames < E.STUCK_WAIT) then self.idle = 0
  else self.idle = self.idle + 1 end
  self.movesTicked = nil
  if self.idle > E.STUCK then
    self.stack = {}
    self.moves = {}
    local top, n = "-", 0
    for k, v in pairs(self.unknown) do if v > n then top, n = k, v end end
    self.log[#self.log + 1] = ("event zone %d script %d cut off: waiting on %s"):format(self.zone, self.script, top)
    self.vm = nil
    return
  end
  local before = self.shown
  self.polled = false
  self:_after(self.vm:resume(E.STEPS))
  self.onlyWaited = not self.polled
  if self.shown ~= before then self.idle = 0 end
end

-- the unknown natives seen so far, most called first (F12)
function E:unknownList()
  local out = {}
  for k, v in pairs(self.unknown) do out[#out + 1] = { k, v } end
  table.sort(out, function(a, b) return a[2] > b[2] end)
  for i, e in ipairs(out) do out[i] = e[1] .. " x" .. e[2] end
  return out
end

return E
