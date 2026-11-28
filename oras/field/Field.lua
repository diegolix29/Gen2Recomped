-- ORAS FIELD LOGIC: where the player is, what they can walk on, which zone
-- they are in, warps and wild encounters. No graphics: oras/Runtime.lua
-- draws it, and the offline checks drive it headless.
--
--   local f = Field.new({ zones, encounters, pokemon, places }, loadMatrix)
--   f:start(6)                 -- Littleroot Town, at the zone's centre
--   f:update(dt, input)        -- input = { up, down, left, right, run, a }
--
-- loadMatrix(id) returns a baked matrix (oras/gfx/Terrain.matrix). When the
-- runtime wants to bake across frames it passes no loader and serves
-- f.pending = { matrix, zone, gx, gz } itself, then calls f:place(...).
--
-- RULES, as far as step 5 goes (oras/README.md):
--   * a tile is walkable when its permission has bit 0 clear, it is not
--     water (kind 0x18) and the terrain has ground under it, and the ground
--     does not jump by more than STEP_MAX (cliffs);
--   * the zone is the one of this matrix whose centre (header words 23 / 25,
--     fine units) is nearest -- interiors are one zone per matrix anyway;
--   * a warp fires when a step ends on it, or when the player walks into a
--     solid tile that has one (doors); it lands on the destination zone's
--     warp and the player must step off before it can fire again;
--   * tall grass (kind 0x0C) rolls ENCOUNTER_RATE per step from the zone's
--     grass slots, with Gen 6's slot weights.

local T = require("oras.gfx.Terrain")

local F = {}
F.__index = F

F.WALK_TPS, F.RUN_TPS = 4, 8          -- tiles per second
F.STEP_MAX = 30                        -- units of ground change one step may climb
F.ENCOUNTER_RATE = 1 / 12
F.GRASS_WEIGHTS = { 10, 10, 10, 10, 10, 10, 10, 10, 10, 5, 4, 1 }
F.DIRS = { up = { 0, -1 }, down = { 0, 1 }, left = { -1, 0 }, right = { 1, 0 } }
-- a person's facing word (index 7), read with Gen 4 / 5's order; 1 (down)
-- is the most common value, as standing townsfolk face the camera. Other
-- values (6 seen once) face down.
F.FACING = { [0] = "up", [1] = "down", [2] = "left", [3] = "right" }

function F.new(data, loadMatrix, rng)
  local self = setmetatable({}, F)
  self.data = data
  self.loadMatrix = loadMatrix
  self.rng = rng or math.random
  self.facing = "down"
  self.log = {}
  return self
end

local function centre(zone)
  local w = zone.words
  return (w[23] or 0) / T.TILE, (w[25] or 0) / T.TILE
end

function F:zoneName(z)
  local zone = self.data.zones[z]
  local places = self.data.places
  return zone and (zone.placeName or (places and places[zone.place])) or ("zone " .. tostring(z))
end

function F:speciesName(id)
  local p = self.data.pokemon and self.data.pokemon[id]
  return p and p.name or ("#" .. tostring(id))
end

-- ------------------------------------------------------------ placing

function F:start(zoneId)
  local zone = assert(self.data.zones[zoneId], "no zone " .. tostring(zoneId))
  local cx, cz = centre(zone)
  self:go(zoneId, math.floor(cx), math.floor(cz))
end

-- go to (gx, gz) in zone's matrix, loading it first when needed
function F:go(zoneId, gx, gz, arrivedOnWarp)
  local zone = self.data.zones[zoneId]
  if not zone then return end
  if not self.mat or self.mat.id ~= zone.matrix then
    if self.loadMatrix then
      self:setMatrix(self.loadMatrix(zone.matrix), zoneId)
    else
      self.pending = { matrix = zone.matrix, zone = zoneId, gx = gx, gz = gz, warp = arrivedOnWarp }
      return
    end
  elseif self.onlyZone and self.onlyZone ~= zoneId then
    -- another room on the same one-cell map (Pokemon Center to Pokemon
    -- Center): that room's people, warps and triggers instead
    self:setMatrix(self.mat, zoneId)
  end
  self:place(zoneId, gx, gz, arrivedOnWarp)
end

-- onlyZone: on a one-cell matrix only that zone's people / warps / triggers.
-- Every town's Pokemon Center is the same room (matrix 169): loading all its
-- zones stood 141 people (61 present) in one Center, the nurse buried under
-- other towns' (user, 2026-11-28)
function F:setMatrix(mat, onlyZone)
  self.mat = mat
  self.pending = nil
  local single = onlyZone and (mat.width or 1) * (mat.height or 1) <= 1
  self.onlyZone = single and onlyZone or nil
  -- the zones and warps of this matrix
  self.zonesHere, self.warps = {}, {}
  for z, zone in pairs(self.data.zones) do
    if zone.matrix == mat.id and (not single or z == onlyZone) then
      local cx, cz = centre(zone)
      self.zonesHere[#self.zonesHere + 1] = { id = z, cx = cx, cz = cz }
      for i, w in ipairs(zone.entities and zone.entities.warps or {}) do
        local half = math.max(0, ((w.words and w.words[8]) or 1) - 1) / 2
        local halfZ = math.max(0, ((w.words and w.words[9]) or 1) - 1) / 2
        self.warps[#self.warps + 1] = {
          zone = z, index = i, dest = w.zone, destWarp = w.warp,
          x0 = math.floor(w.fx / T.TILE - half), x1 = math.floor(w.fx / T.TILE + half),
          z0 = math.floor(w.fy / T.TILE - halfZ), z1 = math.floor(w.fy / T.TILE + halfZ),
        }
      end
    end
  end
  table.sort(self.zonesHere, function(a, b) return a.id < b.id end)
  -- the people of every zone in this matrix (step 6: shown, solid, and A
  -- names their script until the VM runs it)
  self.people, self.byId, self.triggers, self.furniture = {}, {}, {}, {}
  -- scripted add / remove / walk state belongs to the matrix the scripts ran on
  if self.events then self.events.override, self.events.moves, self.events.placements = {}, {}, {} end
  for _, zh in ipairs(self.zonesHere) do
    local zone = self.data.zones[zh.id]
    for i, p in ipairs(zone.entities and zone.entities.people or {}) do
      local rec = { zone = zh.id, index = i, id = p.id, model = p.model, script = p.script, x = p.x, y = p.y,
                    flag = p.words and p.words[5] or 0,
                    facing = F.FACING[p.words and p.words[7] or 1] or "down",
                    sight = p.words and p.words[8] or 0 }
      self.people[#self.people + 1] = rec
      -- several people of different story moments can share a tile: keep
      -- them all, personAtTile picks the one that is there now
      self.byId[zh.id .. "/" .. p.id] = rec
    end
    -- TRIGGERS (cutscenes): words = script, value, story work, 0, 0, 0, x,
    -- y, width, height; stepping inside runs the script while the work
    -- holds the value (Littleroot's north exit: work 0x4070 = 0 -> script 10)
    -- FURNITURE (signs, the clock, the TV, dolls): words = script, ?, ?, ?,
    -- x, y, width, height; A on a covered tile runs the script (room 224:
    -- the clock 10582 at 10,6 sets the time and brings Mom up)
    for i, fu in ipairs(zone.entities and zone.entities.furniture or {}) do
      local w = fu.words or {}
      if (w[1] or 0) > 0 then
        self.furniture[#self.furniture + 1] = { zone = zh.id, index = i, script = w[1],
          x0 = w[5] or 0, z0 = w[6] or 0,
          x1 = (w[5] or 0) + math.max(1, w[7] or 1) - 1, z1 = (w[6] or 0) + math.max(1, w[8] or 1) - 1 }
      end
    end
    for i, t in ipairs(zone.entities and zone.entities.triggers or {}) do
      local w = t.words or {}
      self.triggers[#self.triggers + 1] = { zone = zh.id, index = i, script = w[1], value = w[2], work = w[3],
        x0 = t.x, z0 = t.y, x1 = t.x + math.max(1, t.width or 1) - 1, z1 = t.y + math.max(1, t.height or 1) - 1 }
    end
  end
end

-- a trigger scene that left its work unchanged is a "you can't go there"
-- stop (the kid at Littleroot's exit, the sketch guy): in the game someone
-- walks the player back; the scripts' movement is not run yet, so step back
-- to the cell the player came from
function F:afterEvent()
  local a = self.afterTrigger
  self.afterTrigger = nil
  if not (a and a.x and self.events) then return end
  if (self.events.works[a.trigger.work] or 0) ~= a.trigger.value then return end
  -- the scene's own movement already walked the player off the trigger
  local t = a.trigger
  if not (self.gx >= t.x0 and self.gx <= t.x1 and self.gz >= t.z0 and self.gz <= t.z1) then return end
  self.gx, self.gz = a.x, a.z
  self.fromX, self.fromZ, self.t, self.moving = a.x, a.z, 1, false
  if self.free then self.fx, self.fz = a.x + 0.5, a.z + 0.5 end
end

-- one frame of a running event: walk its actors, step its script, and
-- take a warp the script asked for (the script ends there)
function F:eventFrame(dt, input)
  local ev = self.events
  self.wasBusy = true
  self:stepActors(dt)
  ev:update(dt, input)
  local w = ev.warpTo
  if w then
    ev.warpTo = nil
    ev.vm, ev.stack, ev.pages, ev.text, ev.choice = nil, {}, nil, nil, nil
    ev.moves, ev.placements = {}, {}
    self.afterTrigger = nil
    self.log[#self.log + 1] = ("script warp -> zone %s at %s,%s"):format(tostring(w.zone), tostring(w.x), tostring(w.y))
    self:go(w.zone, w.x, w.y)
  end
end

-- a zone scene (Events:scenes) whose story work holds its value runs when
-- the field is idle in that zone, once per visit
function F:checkScene()
  local ev = self.events
  if not (ev and self.zone) or self.moving then return false end
  local sc = ev:sceneFor(self.zone)
  if not sc then return false end
  -- held back for now (the truck: Mom's welcome once the player is out)
  if self.holdScene and self.holdScene(sc) then return false end
  self.scenesRun = self.scenesRun or {}
  local key = sc.event .. ":" .. sc.work .. ":" .. sc.value
  if self.scenesRun[key] then return false end
  self.scenesRun[key] = true
  local zone = self.data.zones[self.zone]
  local bank = zone and zone.words and zone.words[4]
  self.log[#self.log + 1] = ("scene zone %d event %d (work %X = %d)"):format(self.zone, sc.event, sc.work, sc.value)
  local ok, err = pcall(ev.talk, ev, self.zone, bank, sc.event, nil)
  if not ok then
    ev.vm, ev.pages, ev.text = nil, nil, nil
    self.log[#self.log + 1] = ("scene failed: %s"):format(tostring(err))
  end
  return true
end

-- a person is there unless their spawn flag (record word 5) is set
function F:present(p)
  local o = self.events and self.events.override[p.zone .. "/" .. p.id]
  if o ~= nil then return o end
  return not (self.events and p.flag and p.flag ~= 0 and self.events:flag(p.flag))
end

-- run the first trigger under (gx, gz) whose work holds its value
function F:checkTriggers(gx, gz)
  if not self.events then return false end
  for _, t in ipairs(self.triggers or {}) do
    if gx >= t.x0 and gx <= t.x1 and gz >= t.z0 and gz <= t.z1
      and (self.events.works[t.work] or 0) == t.value then
      local zone = self.data.zones[t.zone]
      local bank = zone and zone.words and zone.words[4]
      self.log[#self.log + 1] = ("trigger zone %d #%d: script %d (work %d = %d)"):format(t.zone, t.index, t.script, t.work, t.value)
      self.afterTrigger = { trigger = t, x = self.backX, z = self.backZ }
      local ok, err = pcall(self.events.talk, self.events, t.zone, bank, t.script, nil)
      if not ok then
        self.events.vm, self.events.pages, self.events.text = nil, nil, nil
        self.log[#self.log + 1] = ("trigger script failed: %s"):format(tostring(err))
      end
      return true
    end
  end
  return false
end

function F:personAtTile(gx, gz)
  for _, p in ipairs(self.people or {}) do
    if p.x == gx and p.y == gz and self:present(p) then return p end
  end
  return nil
end

function F:furnitureAt(gx, gz)
  for _, fu in ipairs(self.furniture or {}) do
    if gx >= fu.x0 and gx <= fu.x1 and gz >= fu.z0 and gz <= fu.z1 then return fu end
  end
  return nil
end

-- A on furniture: its script runs like a person's, with no one talked to
function F:useFurniture(fu)
  if not self.events then
    self.message = ("%s furniture %d: script %d."):format(self:zoneName(fu.zone), fu.index, fu.script)
    return
  end
  local zone = self.data.zones[fu.zone]
  local bank = zone and zone.words and zone.words[4]
  self.log[#self.log + 1] = ("furniture zone %d #%d: script %d"):format(fu.zone, fu.index, fu.script)
  local ok, err = pcall(self.events.talk, self.events, fu.zone, bank, fu.script, nil)
  if not ok then
    self.events.vm, self.events.pages, self.events.text = nil, nil, nil
    self.log[#self.log + 1] = ("furniture script failed: %s"):format(tostring(err))
  end
end

-- a person's tile position, smooth while a script walks them
function F:personPos(p)
  if p.mt and p.mt < 1 then
    return p.fromX + (p.x - p.fromX) * p.mt, p.fromY + (p.y - p.fromY) * p.mt
  end
  return p.x, p.y
end

-- ------------------------------------------------------------ scripted movement
--
-- oras/script/Events.lua queues what the scripts ask (moveBegin .. moveEnd)
-- per person, 255 = the player; this plays the queues a tile at a time.
-- Scripted steps go through walls and people like the game's, and the
-- player's do not run arrivals (no warps / encounters mid-scene).
-- Codes seen: 6 / 232 / 233 / 235 face dir, 7 face the player, 14 / 19 / 20
-- walk slow / walk / run `count` tiles, dir 9 = emote or pause (43 = pause
-- `count` frames).

F.DIR_NAMES = { [0] = "up", "down", "left", "right" }
F.YAW = { down = 0, right = math.pi / 2, up = math.pi, left = -math.pi / 2 }
F.FACE_CODES = { [6] = true, [232] = true, [233] = true, [235] = true }
F.PAUSE_FRAMES = 6         -- a dir-9 step (emote, talk motion) we do not draw

-- the actor a script names: the player, or a person of the script's zone
function F:actor(id)
  if id == 255 then return self end
  local zone = self.events and self.events.zone
  return zone and self.byId and self.byId[zone .. "/" .. id] or nil
end

local function tileOf(self, a)
  if a == self then return self.gx, self.gz end
  return a.x, a.y
end

local function beginStep(self, a, dir, tps)
  local v = F.DIRS[dir]
  if a == self then
    self.fromX, self.fromZ = self.gx, self.gz
    self.gx, self.gz, self.t = self.gx + v[1], self.gz + v[2], 0
  else
    a.fromX, a.fromY = a.x, a.y
    a.x, a.y, a.mt = a.x + v[1], a.y + v[2], 0
  end
  a.moving, a.running = true, tps > F.WALK_TPS
  a.facing = dir
  if a == self and self.free then self.yaw = F.YAW[dir] end
  a.stepTps = tps
end

-- advance a step in flight; true while one was in flight
local function flight(self, a, dt)
  if a == self then
    if not self.moving or (self.t or 1) >= 1 then self.moving = false; return false end
    self.t = math.min(1, self.t + dt * (a.stepTps or F.WALK_TPS))
    if self.free then
      self.fx = self.fromX + (self.gx - self.fromX) * self.t + 0.5
      self.fz = self.fromZ + (self.gz - self.fromZ) * self.t + 0.5
    end
    if self.t >= 1 then self.moving = false end
    return true
  end
  if not a.mt or a.mt >= 1 then a.moving = false; return false end
  a.mt = math.min(1, a.mt + dt * (a.stepTps or F.WALK_TPS))
  if a.mt >= 1 then a.moving = false end
  return true
end

function F:stepActors(dt)
  local ev = self.events
  if not ev then return end
  for _, pl in ipairs(ev.placements) do
    local a = self:actor(pl.id)
    if a and a ~= self then a.x, a.y, a.mt, a.moving = pl.x, pl.y, nil, false
    elseif pl.id == 255 then
      -- the player put on a tile by the script (Littleroot's truck)
      self.gx, self.gz = pl.x, pl.y
      self.fromX, self.fromZ, self.t, self.moving = pl.x, pl.y, 1, false
      if self.free then self.fx, self.fz = pl.x + 0.5, pl.y + 0.5 end
    end
  end
  ev.placements = {}
  for id, q in pairs(ev.moves) do
    local a = self:actor(id)
    if not a then
      self.log[#self.log + 1] = ("move: no person %s in zone %s"):format(tostring(id), tostring(ev.zone))
      ev.moves[id] = nil
    else
      ev.movesTicked = true
      if not flight(self, a, dt) then
        -- the first queued step acts (one action per frame) and falls off
        -- once nothing of it is left to start
        if q[1] then
          self:_beginStep(a, q[1])
          if q[1].done then table.remove(q, 1) end
        end
      end
      if #q == 0 and not a.moving then ev.moves[id] = nil end
    end
  end
end

-- a walk-to path for actor `a` from (ax, ay) to within `near` tiles of
-- (tx, ty) round solid tiles and other people (breadth first, 4 ways):
-- the scripts' moveTo walked x then y in a straight line -- through
-- Littleroot's house and the Machokes on the way from the truck (user,
-- 2026-11-27). The goal tile itself may be solid (a door mat). Returns a
-- list of directions, or nil when nothing connects (the straight walk then)
F.PATH_RADIUS = 48
function F:pathFor(a, ax, ay, tx, ty, near)
  local function free(x, y)
    if x == tx and y == ty then return true end
    if not self:walkable(x, y) then return false end
    local p = self:personAtTile(x, y)
    if p and p ~= a then return false end
    if a ~= self and x == self.gx and y == self.gz then return false end
    return true
  end
  local function goal(x, y) return math.abs(tx - x) + math.abs(ty - y) <= near end
  if goal(ax, ay) then return {} end
  local key = function(x, y) return x * 65536 + y end
  local from = { [key(ax, ay)] = false }
  local queue, head = { { ax, ay } }, 1
  local order = { { "right", 1, 0 }, { "left", -1, 0 }, { "down", 0, 1 }, { "up", 0, -1 } }
  -- toward the goal first: the same straight line when nothing is in the way
  table.sort(order, function(p1, p2)
    local d1 = math.abs(tx - (ax + p1[2])) + math.abs(ty - (ay + p1[3]))
    local d2 = math.abs(tx - (ax + p2[2])) + math.abs(ty - (ay + p2[3]))
    return d1 < d2
  end)
  while queue[head] do
    local c = queue[head]; head = head + 1
    for _, d in ipairs(order) do
      local nx, ny = c[1] + d[2], c[2] + d[3]
      local k = key(nx, ny)
      if from[k] == nil and math.abs(nx - ax) <= F.PATH_RADIUS and math.abs(ny - ay) <= F.PATH_RADIUS and free(nx, ny) then
        from[k] = { c[1], c[2], d[1] }
        if goal(nx, ny) then
          local dirs, x, y = {}, nx, ny
          while from[key(x, y)] do
            local f = from[key(x, y)]
            table.insert(dirs, 1, f[3])
            x, y = f[1], f[2]
          end
          return dirs
        end
        queue[#queue + 1] = { nx, ny }
      end
    end
  end
  return nil
end

-- act on queue step `st` for actor `a`: start a tile step, turn, or pause;
-- st.done once nothing of it is left to start
function F:_beginStep(a, st)
  local ax, ay = tileOf(self, a)
  local code = st.code or 19
  local tps = code >= 20 and F.RUN_TPS or code <= 16 and F.WALK_TPS * 0.75 or F.WALK_TPS
  if st.to then
    -- modes 2 and 3 both walk to tile (x, y) (2026-11-27: the TV scene walks
    -- the PLAYER to 9,14 with mode 3, the truck walks Mom to 101,168 with
    -- 3); other modes, or no tile, walk up to the player
    local tx, ty, near = st.x, st.y, 0
    if not (st.mode == 2 or st.mode == 3) or not (tx and ty) then tx, ty, near = self.gx, self.gz, 1 end
    -- a person headed for the player's own tile stops beside them
    if a ~= self and tx == self.gx and ty == self.gz then near = 1 end
    local dx, dy = tx - ax, ty - ay
    local dir = dx ~= 0 and (dx > 0 and "right" or "left") or (dy > 0 and "down" or "up")
    if math.abs(dx) + math.abs(dy) <= near or (st.steps or 0) > 64 then
      if near == 1 and a ~= self then a.facing = dir end
      st.done = true
      return
    end
    -- round what is in the way (planned on the first step, again when the
    -- path runs out early or the next tile got taken)
    if not st.path or not st.path[1] then st.path = self:pathFor(a, ax, ay, tx, ty, near) or false end
    if st.path and st.path[1] then
      local v = F.DIRS[st.path[1]]
      local nx, ny = ax + v[1], ay + v[2]
      local p = self:personAtTile(nx, ny)
      if p and p ~= a and not (nx == tx and ny == ty) then
        st.path = self:pathFor(a, ax, ay, tx, ty, near) or false
      end
    end
    if st.path and st.path[1] then dir = table.remove(st.path, 1) end
    st.steps = (st.steps or 0) + 1
    return beginStep(self, a, dir, tps)
  end
  if code == 7 then
    if a ~= self then
      local dx, dy = self.gx - ax, self.gz - ay
      a.facing = math.abs(dx) > math.abs(dy) and (dx > 0 and "right" or "left") or (dy > 0 and "down" or "up")
    end
    st.done = true
    return
  end
  local dir = F.DIR_NAMES[st.dir]
  if not dir then
    st.wait = (st.wait or (code == 43 and math.max(1, st.count or 1) or F.PAUSE_FRAMES)) - 1
    if st.wait <= 0 then st.done = true end
    return
  end
  if F.FACE_CODES[code] or (st.count or 0) <= 0 then
    a.facing = dir
    if a == self and self.free then self.yaw = F.YAW[dir] end
    st.done = true
    return
  end
  st.left = (st.left or st.count) - 1
  if st.left <= 0 then st.done = true end
  return beginStep(self, a, dir, tps)
end

-- A on a person: they turn to the player (the scripts' own "face the
-- player" movement is not run yet) and their zone script's event runs
-- through self.events (oras/script/Events.lua, set by the runtime). Script
-- 2000 and friends end without a word, as in the game. Without a runner
-- (headless checks) the person's numbers are shown instead.
-- TRAINERS: a person whose script is 3000 + n is trainer n (Route 102:
-- Calvin 3007, Rick 3008, Tiana 3010, Allen 3301). No zone or shared
-- script switches on those numbers -- the game's own code runs trainers.
-- Record word 8 is how many tiles they see along their facing. Beaten
-- trainers are kept as story flags F.TRAINER_FLAG + n (outside the game's
-- flag range), so they stay beaten across saves.
F.TRAINER_SCRIPT_MIN, F.TRAINER_SCRIPT_MAX = 3000, 3999
F.TRAINER_FLAG = 0x10000

function F:trainerOf(p)
  local s = p and p.script or 0
  if s >= F.TRAINER_SCRIPT_MIN and s <= F.TRAINER_SCRIPT_MAX then return s - F.TRAINER_SCRIPT_MIN end
  return nil
end

function F:trainerBeaten(id)
  return self.events and self.events.flags[F.TRAINER_FLAG + id] == true
end

-- the trainer's battle (oras/Runtime.lua opens it; a win marks them beaten)
function F:trainerBattle(p, id)
  local ev = self.events
  if not ev then return false end
  ev.app = { kind = "battle" }
  ev.battleRequest = { trainer = id, noRun = true, person = p.zone .. "/" .. p.id }
  self.log[#self.log + 1] = ("trainer %d (zone %d person %d) battle"):format(id, p.zone, p.id)
  return true
end

-- a trainer who can see the player from where they stand: the player on
-- their facing line, within their sight, nothing solid or standing between
F.DIR = { up = { 0, -1 }, down = { 0, 1 }, left = { -1, 0 }, right = { 1, 0 } }
function F:checkSight()
  for _, p in ipairs(self.people or {}) do
    local id = (p.sight or 0) > 0 and self:trainerOf(p)
    if id and self:present(p) and not self:trainerBeaten(id) then
      local d = F.DIR[p.facing]
      if d then
        local dx, dz = self.gx - p.x, self.gz - p.y
        local n = d[1] ~= 0 and dx * d[1] or dz * d[2]
        local side = d[1] ~= 0 and dz or dx
        if side == 0 and n >= 1 and n <= p.sight then
          local clear = true
          for k = 1, n - 1 do
            local tx, tz = p.x + d[1] * k, p.y + d[2] * k
            local perm = T.perm(self.mat, tx, tz)
            if (perm and T.solid(perm)) or self:personAtTile(tx, tz) then clear = false; break end
          end
          if clear then
            self.facing = ({ up = "down", down = "up", left = "right", right = "left" })[p.facing] or self.facing
            return self:trainerBattle(p, id)
          end
        end
      end
    end
  end
  return false
end

function F:talkTo(p)
  p.facing = ({ up = "down", down = "up", left = "right", right = "left" })[self.facing] or p.facing
  local tid = self:trainerOf(p)
  if tid and self.events then
    if not self:trainerBeaten(tid) then return self:trainerBattle(p, tid) end
    -- beaten: their after-battle line comes with the trainer text (not
    -- read yet), so nothing is said
    return
  end
  if self.events then
    local zone = self.data.zones[p.zone]
    local bank = zone and zone.words and zone.words[4]
    local ok, err = pcall(self.events.talk, self.events, p.zone, bank, p.script, p)
    if not ok then
      self.events.vm, self.events.pages, self.events.text = nil, nil, nil
      self.log[#self.log + 1] = ("event zone %d script %d failed: %s"):format(p.zone, p.script, tostring(err))
      self.message = "This person's script failed (F12 writes the details)."
    end
    return
  end
  self.message = ("%s person %d (model %d): script %d."):format(self:zoneName(p.zone), p.id, p.model, p.script)
end

-- put the player on the nearest walkable tile to (gx, gz)
function F:place(zoneId, gx, gz, arrivedOnWarp)
  if not self.mat then return end
  local tx, tz = self:nearestWalkable(gx, gz)
  self.gx, self.gz = tx, tz
  self.fromX, self.fromZ, self.t = tx, tz, 1
  self.zone = zoneId
  -- the warp's own zone; only an outdoor matrix re-reads it by position
  -- (interior matrices hold several rooms side by side)
  if self.mat and (self.mat.width or 1) * (self.mat.height or 1) > 1 then
    self.zone = self:zoneAt(tx, tz) or zoneId
  end
  self.bannerName = self:zoneName(self.zone)
  self.onWarp = arrivedOnWarp and self:warpAt(tx, tz) or nil
  self.moving = false
  self.fx, self.fz = tx + 0.5, tz + 0.5
  self.scenesRun = {}     -- each zone scene runs once per visit
  -- the (often solid) door mat a warp put us on: free walk ignores it until
  -- the body has left it
  self.matCell = arrivedOnWarp and { tx, tz } or nil
  self.log[#self.log + 1] = ("enter %s (zone %d, matrix %d) at %d,%d"):format(self:zoneName(self.zone), self.zone, self.mat.id, tx, tz)
end

function F:nearestWalkable(gx, gz)
  if self:walkable(gx, gz) then return gx, gz end
  for r = 1, 12 do
    for dz = -r, r do
      for dx = -r, r do
        if math.max(math.abs(dx), math.abs(dz)) == r and self:walkable(gx + dx, gz + dz) then
          return gx + dx, gz + dz
        end
      end
    end
  end
  return gx, gz
end

-- ------------------------------------------------------------ the map

function F:walkable(gx, gz)
  -- a scene fence (oras/field/Truck.lua: the truck's floor)
  if self.limit and not self.limit(gx, gz) then return false end
  local p = T.perm(self.mat, gx, gz)
  if not p or T.solid(p) or T.kind(p) == T.KIND_WATER then return false end
  return T.height(self.mat, gx, gz) ~= nil
end

function F:canStep(fx, fz, tx, tz)
  if not self:walkable(tx, tz) or self:personAtTile(tx, tz) then return false end
  local a, b = T.height(self.mat, fx, fz), T.height(self.mat, tx, tz)
  return not (a and b) or math.abs(a - b) <= F.STEP_MAX
end

function F:warpAt(gx, gz)
  for _, w in ipairs(self.warps or {}) do
    if gx >= w.x0 and gx <= w.x1 and gz >= w.z0 and gz <= w.z1 then return w end
  end
  return nil
end

function F:zoneAt(gx, gz)
  local best, bd = nil, math.huge
  for _, z in ipairs(self.zonesHere or {}) do
    local d = (z.cx - gx) ^ 2 + (z.cz - gz) ^ 2
    if d < bd then best, bd = z.id, d end
  end
  return best
end

-- world position of the player (smooth between tiles) and the ground there
function F:position()
  if self.free then
    local x, z = self.fx * T.TILE, self.fz * T.TILE
    return x, self:groundAt(self.fx, self.fz), z
  end
  local k = self.t or 1
  local gx = self.fromX + (self.gx - self.fromX) * k
  local gz = self.fromZ + (self.gz - self.fromZ) * k
  local x, z = gx * T.TILE + T.TILE / 2, gz * T.TILE + T.TILE / 2
  local h0 = T.height(self.mat, self.fromX, self.fromZ) or 0
  local h1 = T.height(self.mat, self.gx, self.gz) or h0
  return x, h0 + (h1 - h0) * k, z
end

-- ground under a free position (tile units), blended between the four
-- nearest tile centres so slopes and stairs read smooth
function F:groundAt(fx, fz)
  local x0, z0 = math.floor(fx - 0.5), math.floor(fz - 0.5)
  local ax, az = fx - 0.5 - x0, fz - 0.5 - z0
  local here = T.height(self.mat, math.floor(fx), math.floor(fz)) or 0
  local function h(x, z) return T.height(self.mat, x, z) or here end
  local top = h(x0, z0) * (1 - ax) + h(x0 + 1, z0) * ax
  local bot = h(x0, z0 + 1) * (1 - ax) + h(x0 + 1, z0 + 1) * ax
  return top * (1 - az) + bot * az
end

-- ------------------------------------------------------------ free walk
--
-- The Gen 4 / 5 FreeMove (Terrarium mod lib/FreeMove.lua) for 1ST / 3RD:
-- the position is continuous and steered by the camera, the body is a
-- circle that slides along what it grazes, and THE GRID IS STILL THE GAME --
-- the logical cell follows the body, and every cell crossed runs the same
-- arrival as a grid step (warps, zone, encounters). Leaving free mode snaps
-- back to the cell.

F.FREE_RADIUS = 0.3        -- tiles

function F:setFree(on)
  if on and not self.free and self.mat and not self.moving then
    self.free = true
    self.fx, self.fz = self.gx + 0.5, self.gz + 0.5
    self.yaw = ({ down = 0, right = math.pi / 2, up = math.pi, left = -math.pi / 2 })[self.facing] or 0
  elseif not on and self.free then
    self.free = false
    self.gx, self.gz = math.floor(self.fx), math.floor(self.fz)
    self.fromX, self.fromZ, self.t, self.moving = self.gx, self.gz, 1, false
  end
end

-- can the body's circle stand at (x, z)? every cell it overlaps must be
-- walkable, unoccupied and within a step of the cell it stands in
function F:freeOk(x, z)
  local r = F.FREE_RADIUS
  local cx, cz = math.floor(x), math.floor(z)
  local h0 = T.height(self.mat, cx, cz)
  for _, d in ipairs({ { -r, -r }, { r, -r }, { -r, r }, { r, r }, { 0, 0 } }) do
    local gx, gz = math.floor(x + d[1]), math.floor(z + d[2])
    -- the cell the player stands in never blocks (a warp drops you on a
    -- door mat that is itself solid, like the houses' 15,18; grid steps
    -- only ever test the cell ahead)
    local here = (gx == self.gx and gz == self.gz)
      or (self.matCell and gx == self.matCell[1] and gz == self.matCell[2])
    if not here and (not self:walkable(gx, gz) or self:personAtTile(gx, gz)) then return false, gx, gz end
    local h1 = not here and T.height(self.mat, gx, gz) or nil
    if h0 and h1 and math.abs(h0 - h1) > F.STEP_MAX then return false, gx, gz end
  end
  return true
end

-- input: { vx, vz (world direction, length <= 1), run, a }
function F:freeUpdate(dt, input)
  if self.pending or not self.mat then return end
  if self.events and self.events:busy() then return self:eventFrame(dt, input) end
  if self.wasBusy then self.wasBusy = nil; if self.onEventEnd then self.onEventEnd(self) end end
  if self.afterTrigger then return self:afterEvent() end
  if self:checkScene() then return end
  if self.message then
    if input.a then self.message = nil end
    return
  end
  if input.a then
    local v = F.DIRS[self.facing]
    local p = self:personAtTile(self.gx + v[1], self.gz + v[2])
    if p then return self:talkTo(p) end
    local fu = self:furnitureAt(self.gx + v[1], self.gz + v[2])
    if fu then return self:useFurniture(fu) end
  end
  local vx, vz = input.vx or 0, input.vz or 0
  local len = math.sqrt(vx * vx + vz * vz)
  self.running = input.run and true or false
  if len < 0.1 then self.moving = false; return end
  if len > 1 then vx, vz, len = vx / len, vz / len, 1 end
  self.yaw = math.atan2(vx, vz)
  local a = (self.yaw / (math.pi / 2) + 0.5) % 4
  self.facing = ({ [0] = "down", "right", "up", "left" })[math.floor(a) % 4]
  local speed = (input.run and F.RUN_TPS or F.WALK_TPS) * dt
  local nx, nz = self.fx + vx * speed, self.fz + vz * speed
  local moved = false
  local ok, bx, bz = self:freeOk(nx, self.fz)
  if ok then self.fx, moved = nx, true end
  local ok2, bx2, bz2 = self:freeOk(self.fx, nz)
  if ok2 then self.fz, moved = nz, true end
  -- a door: walking into a solid cell that holds a warp takes it
  for _, b in ipairs({ { ok, bx, bz }, { ok2, bx2, bz2 } }) do
    if not b[1] and b[2] then
      local w = self:warpAt(b[2], b[3])
      -- not the warp just arrived on (that bounced you straight back out),
      -- and only a door AHEAD: the body's back edge still grazes the solid
      -- mat you came in on as you walk away from it
      local ahead = (b[2] - self.gx) * vx + (b[3] - self.gz) * vz > 0
      if w and w ~= self.onWarp and ahead then self.moving = false; return self:useWarp(w) end
    end
  end
  self.moving = moved
  if self.matCell then
    local r, m = F.FREE_RADIUS, self.matCell
    if math.floor(self.fx - r) > m[1] or math.floor(self.fx + r) < m[1]
      or math.floor(self.fz - r) > m[2] or math.floor(self.fz + r) < m[2] then self.matCell = nil end
  end
  local gx, gz = math.floor(self.fx), math.floor(self.fz)
  if gx ~= self.gx or gz ~= self.gz then
    self.backX, self.backZ = self.gx, self.gz
    self.gx, self.gz = gx, gz
    self.fromX, self.fromZ, self.t = gx, gz, 1
    self:arrive()
    self.moving = moved and not self.pending
  end
end

-- ------------------------------------------------------------ moving

function F:useWarp(w)
  local dz = self.data.zones[w.dest]
  local dw = dz and dz.entities and dz.entities.warps and dz.entities.warps[(w.destWarp or 0) + 1]
  if not dw then
    self.message = ("This warp leads to zone %d, which has no warp %d."):format(w.dest, w.destWarp or 0)
    return
  end
  self.log[#self.log + 1] = ("warp to %s (zone %d, warp %d)"):format(self:zoneName(w.dest), w.dest, w.destWarp or 0)
  self:go(w.dest, math.floor(dw.fx / T.TILE), math.floor(dw.fy / T.TILE), true)
end

function F:arrive()
  self.moving = false
  local w = self:warpAt(self.gx, self.gz)
  if w and w ~= self.onWarp then return self:useWarp(w) end
  if not w then self.onWarp = nil end
  -- walking into another zone: only on the big outdoor matrices. Interior
  -- matrices pack several rooms (Poke Center / Mart floors) whose zone
  -- centres sit side by side, and "nearest centre" handed out another
  -- town's room -- its banner, and its scripts. The banner shows when the
  -- place NAME changes (ORAS shows none for buildings).
  local z = (self.mat and (self.mat.width or 1) * (self.mat.height or 1) > 1) and self:zoneAt(self.gx, self.gz) or nil
  if z and z ~= self.zone then
    self.zone = z
    local name = self:zoneName(z)
    if name ~= self.bannerName then self.toast = name end
    self.bannerName = name
  end
  if self:checkTriggers(self.gx, self.gz) then self.moving = false; return end
  if self:checkSight() then self.moving = false; return end
  local p = T.perm(self.mat, self.gx, self.gz)
  if p and T.isGrass(p) and self.rng() < F.ENCOUNTER_RATE then
    self:encounter("grass")
  end
end

function F:encounter(kind)
  local e = self.data.encounters and self.data.encounters[self.zone]
  local list = e and e[kind]
  if not list or #list == 0 then return nil end
  local weights = kind == "grass" and F.GRASS_WEIGHTS or nil
  local total = 0
  for _, s in ipairs(list) do total = total + (weights and weights[s.slot] or 1) end
  local r = self.rng() * total
  local pick = list[#list]
  for _, s in ipairs(list) do
    r = r - (weights and weights[s.slot] or 1)
    if r < 0 then pick = s break end
  end
  local lv = pick.min
  if pick.max > pick.min then lv = pick.min + math.floor(self.rng() * (pick.max - pick.min + 1)) end
  self.lastEncounter = { species = pick.species, form = pick.form, level = lv, kind = kind }
  -- step 7: the battle screen (oras/Runtime.lua opens it; an empty party
  -- skips it, as the game has no wild battles before the starter)
  local ev = self.events
  if ev then
    ev.app = { kind = "battle" }
    ev.battleRequest = { species = pick.species, form = pick.form or 0, level = lv, wild = kind }
  end
  self.log[#self.log + 1] = ("encounter %s Lv%d in %s"):format(self:speciesName(pick.species), lv, self:zoneName(self.zone))
  return self.lastEncounter
end

-- input: { up, down, left, right, run (held), a (pressed) }
function F:update(dt, input)
  if self.pending or not self.mat then return end
  if self.events and self.events:busy() then return self:eventFrame(dt, input) end
  if self.wasBusy then self.wasBusy = nil; if self.onEventEnd then self.onEventEnd(self) end end
  if self.afterTrigger then return self:afterEvent() end
  if self:checkScene() then return end
  if self.message then
    if input.a then self.message = nil end
    return
  end
  if self.moving then
    local tps = input.run and F.RUN_TPS or F.WALK_TPS
    self.running = input.run and true or false
    local raw = self.t + dt * tps
    self.t = math.min(1, raw)
    -- the time past the tile carries into the next step (it was dropped:
    -- a hitch every tile)
    if self.t >= 1 then self.stepCarry = math.min(0.5, raw - 1); self:arrive() end
    if self.moving or self.pending or self.message then return end
  end
  local carry = self.stepCarry or 0
  self.stepCarry = nil
  if input.a then
    local v = F.DIRS[self.facing]
    local p = self:personAtTile(self.gx + v[1], self.gz + v[2])
    if p then return self:talkTo(p) end
    local fu = self:furnitureAt(self.gx + v[1], self.gz + v[2])
    if fu then return self:useFurniture(fu) end
  end
  for _, d in ipairs({ "up", "down", "left", "right" }) do
    if input[d] then
      self.facing = d
      local v = F.DIRS[d]
      local tx, tz = self.gx + v[1], self.gz + v[2]
      local ghost = input.ghost and T.perm(self.mat, tx, tz) ~= nil
      if ghost or self:canStep(self.gx, self.gz, tx, tz) then
        self.blocked = nil
        self.fromX, self.fromZ = self.gx, self.gz
        self.backX, self.backZ = self.gx, self.gz
        self.gx, self.gz, self.t = tx, tz, carry
        self.moving = true
      else
        local w = self:warpAt(tx, tz)
        if w then return self:useWarp(w) end
        -- why, for the HUD (the in-game test reads it back to us)
        local p = T.perm(self.mat, tx, tz)
        local h0, h1 = T.height(self.mat, self.gx, self.gz), T.height(self.mat, tx, tz)
        local why = not p and "off the map" or self:personAtTile(tx, tz) and "a person"
          or T.solid(p) and "solid" or T.kind(p) == T.KIND_WATER and "water"
          or not h1 and "no ground" or "cliff"
        self.blocked = ("blocked %s at %d,%d: perm %08X, ground %s -> %s"):format(why, tx, tz, p or 0,
          h0 and math.floor(h0) or "-", h1 and math.floor(h1) or "-")
      end
      return
    end
  end
end

return F
