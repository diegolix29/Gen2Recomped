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
  -- to tile (x, y), mode 3 walks up to the player. The field plays the
  -- queues (oras/field/Field.lua stepActors); moveDone polls them.
  ["8E23B028"] = "moveTo",
  ["D7D30480"] = "hidePerson",    -- (person) leaves now (Birch / May after their scene)
  ["D7D3CEEE"] = "showPerson",    -- (person) comes in now (Mom out of the house)
  ["4114A564"] = "placePerson",   -- (x, ?, y, person)
  -- TEXT VARS: slot k fills {VAR k+1}
  ["B25ED5E2"] = "playerVar",     -- (1, slot, 0) the player's name
  ["2654DE74"] = "itemVar",       -- (slot, item, count)
  ["B5F607FA"] = "pocketVar",     -- (slot, pocket)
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

function E:busy() return self.vm ~= nil or self.pages ~= nil or next(self.moves) ~= nil end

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
  s = s:gsub("{CMD [^}]*}", ""):gsub("  +", " ")
  return s
end

function E:showLine(line, shared)
  local text = self.lines and self.lines[line]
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

function E:native(idx, args)
  local nat = self.h.natives[idx + 1]
  local hash = ("%08X"):format(nat and nat.hash or 0)
  local name = E.NAMES[hash]
  if name == "wait" then self.sleepFor = math.max(1, args[1] or 1); return 0
  elseif name == "getWork" then return self.works[args[1]] or 0
  elseif name == "setWork" then self.works[args[1]] = args[2] or 0; return 0
  elseif name == "message" then self:showLine(args[1], args[6]); return 0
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
    return 0
  elseif name == "playerVar" then
    self.vars[(args[2] or 0) + 1] = (self.opts.player or {}).name or "Brendan"; return 0
  elseif name == "itemVar" then
    local item = self.opts.names and self.opts.names("item", args[2])
    self.vars[(args[1] or 0) + 1] = item or ("item " .. tostring(args[2])); return 0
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
  self.vm = Vm.new(h, function(idx, args) return self:native(idx, args) end)
  return self:_after(self.vm:event(script, E.STEPS))
end

function E:_after(r, why)
  if why == "sleep" then return true end
  if r == nil then
    self.log[#self.log + 1] = ("event zone %d script %d stopped: %s"):format(self.zone, self.script, tostring(why))
  end
  self.vm = nil
  -- a box still up when the event ends stays until A (busy() says so)
  return self.shown > 0
end

function E:update(dt, input)
  local c = self.choice
  if c and not c.done then
    input = input or {}
    if input.upPressed then c.cursor = (c.cursor - 2) % #c.options + 1 end
    if input.downPressed then c.cursor = c.cursor % #c.options + 1 end
    local pick = input.a and c.cursor or (input.b and c.cancel) or nil
    if pick then c.done, c.value = true, c.options[pick][2] end
    if not c.done then self.idle = 0; return end
  end
  if self.pages then
    if input and input.a then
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
  if self.movesTicked then self.idle = 0 else self.idle = self.idle + 1 end
  self.movesTicked = nil
  if self.idle > E.STUCK then
    self.moves = {}
    local top, n = "-", 0
    for k, v in pairs(self.unknown) do if v > n then top, n = k, v end end
    self.log[#self.log + 1] = ("event zone %d script %d cut off: waiting on %s"):format(self.zone, self.script, top)
    self.vm = nil
    return
  end
  local before = self.shown
  self:_after(self.vm:resume(E.STEPS))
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
