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
for _, k in ipairs({ "load", "resize", "textinput", "focus", "visible", "wheelmoved",
                     "mousepressed", "mousereleased", "mousemoved", "touchpressed", "touchmoved",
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

local function mat4() return require("oras.gfx.ModLib").require("Mat4") end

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
  self.job = coroutine.create(function() self:_load() end)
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
  }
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
  -- Brendan by default; ORAS_PLAYER=female for May (no save / choice yet)
  local players = require("oras.gfx.Character").players(self.rom)
  self.playerMember = os.getenv("ORAS_PLAYER") == "female" and players.female or players.male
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
  local banks = {}
  local itemNames
  local female = os.getenv("ORAS_PLAYER") == "female"
  self.field.events = require("oras.script.Events").new({
    log = self.field.log,
    player = { name = female and "May" or "Brendan", female = female },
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
    -- {VAR} fills: item names = game text member 114 (17 = Potion)
    names = function(kind, id)
      if kind ~= "item" or not game then return nil end
      if itemNames == nil then itemNames = Text.bank(game:member(114)) or false end
      return itemNames and itemNames[id] or nil
    end,
  })
  -- new game: the common script's flag setup hides the people of later story
  -- moments (no saves yet, so every session starts here)
  local ng = self.field.events.NEW_GAME
  local common = GARC.open(self.rom, ng.archive)
  local ok, err = pcall(self.field.events.newGame, self.field.events, common and common:member(ng.member))
  if not ok then self.field.log[#self.field.log + 1] = "new game script failed: " .. tostring(err) end
  self.field:start(tonumber(os.getenv("ORAS_ZONE") or "") or R.START_ZONE)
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
  self.field:setMatrix(mat)
  self.field:place(req.zone, req.gx, req.gz, req.warp)
end

function Host:_upload(mat)
  local T = require("oras.gfx.Terrain")
  local g = love.graphics
  -- release the previous matrix
  self.draws, self.images, self.skipped, self.walls = {}, {}, {}, 0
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
  local n = 0
  for i, cell in ipairs(mat.cells) do
    if cell then
      local ox, oz = T.cellOrigin(mat, i)
      local m = Mat4.translate(ox, 0, oz)
      for _, ms in ipairs(cell.model.meshes) do
        local tex = image(ms.tex, ms.wrapU, ms.wrapV)
        if not tex then
          self.skipped = self.skipped or {}
          self.skipped[ms.tex] = (self.skipped[ms.tex] or 0) + 1
        end
        if tex then
          local verts, v = {}, ms.v
          for j = 0, #v / 9 - 1 do
            local o = j * 9
            verts[j + 1] = { v[o + 1], v[o + 2], v[o + 3], v[o + 4], v[o + 5], v[o + 6], v[o + 7], v[o + 8], v[o + 9] }
          end
          local ok, mesh = pcall(g.newMesh, R.FORMAT, verts, "triangles", "static")
          if ok and mesh then
            pcall(mesh.setVertexMap, mesh, ms.idx)
            mesh:setTexture(tex)
            self.draws[#self.draws + 1] = { mesh = mesh, model = m }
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
            self.draws[#self.draws + 1] = { mesh = wall, model = m }
            self.walls = (self.walls or 0) + 1
          end
        end
      end
      n = n + 1
      if n % 3 == 0 then coroutine.yield() end
    end
  end
  self.images = images
end

-- ------------------------------------------------------------ frame

function Host:_resume()
  if not self.job then return end
  local ok, err = coroutine.resume(self.job)
  if not ok then self.job = nil; return self:_fail("loading", debug.traceback(self.job, err)) end
  if coroutine.status(self.job) == "dead" then self.job = nil; self.status = nil end
end

function Host:update(dt)
  if self.error then
    Input:step()
    if Input:wasPressed("a") or Input:wasPressed("start") then self:quit() end
    return
  end
  if self.job then return self:_resume() end
  local f = self.field
  if f and f.pending then
    local req = f.pending
    f.pending = nil
    self.job = coroutine.create(function() self:_bake(req) end)
    return self:_resume()
  end
  self.acc = self.acc + math.min(dt, 0.25)
  while self.acc >= R.DT do
    self.acc = self.acc - R.DT
    Input:step()
    if Input:wasPressed("select") then self:cycleCamera() end
    if f then
      local free = self:_freeCam()
      f:setFree(free)
      local dirs = self:_dirs()
      local step = free and f.freeUpdate or f.update
      local vx, vz = self:_moveVector()
      local ok, err = pcall(step, f, R.DT, {
        vx = vx, vz = vz,
        up = dirs.up, down = dirs.down, left = dirs.left, right = dirs.right,
        run = Input:isDown("b"), a = Input:wasPressed("a"),
        -- script choices (Yes / No, menus): cursor and cancel
        upPressed = Input:wasPressed("up"), downPressed = Input:wasPressed("down"), b = Input:wasPressed("b"),
        -- test aid: hold R (or Tab) to walk through collision
        ghost = Input:isDown("r") or love.keyboard.isDown("tab"),
      })
      if not ok then return self:_fail("field", err) end
      if f.toast then self.toast, self.toastT, f.toast = f.toast, 2.5, nil end
    end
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
  local mode = self.camMode or "overhead"
  if mode == "overhead" then
    return { px, py + R.DIST * math.sin(R.PITCH), pz + R.DIST * math.cos(R.PITCH) }, { px, py + 20, pz }, R.FOV, 20
  end
  local tilt = R.TILT[mode]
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
  local w, h = g.getDimensions()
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

  g.push("all")
  if self.depth then g.setCanvas({ self.canvas, depthstencil = self.depth })
  else g.setCanvas({ self.canvas, depthstencil = true }) end
  g.clear(0.55, 0.75, 0.95, 1, true, 1)
  g.setDepthMode("lequal", true)
  g.setMeshCullMode("none")
  g.setShader(self.shader)
  self.shader:send("vp", "row", vp)
  g.setColor(1, 1, 1, 1)
  for _, d in ipairs(self.draws) do
    self.shader:send("model", "row", d.model)
    g.draw(d.mesh)
  end
  -- the player: a red marker standing on the ground
  if not self.marker then
    self.marker = self:_box(0.85, 0.15, 0.15)
    self.personMarker = self:_box(0.2, 0.4, 0.95)
  end
  local T = require("oras.gfx.Terrain")
  for _, p in ipairs(f.people or {}) do
    if f:present(p) then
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
  local slot, frame = 0, 0
  if f.moving then
    slot = f.running and 4 or 2
    frame = math.floor((love.timer.getTime() - (self.animStart or 0)) * 30)
  else
    self.animStart = love.timer.getTime()
  end
  if self.camMode ~= "first" then
    self:_drawCharacter(self.playerMember, Mat4.mul(Mat4.translate(px, py, pz), Mat4.rotateY(yaw)), self.marker, slot, frame)
  end
  g.pop()
  g.setColor(1, 1, 1, 1)
  g.draw(self.canvas)
end

-- a field character's GPU meshes (oras/gfx/Character.lua) for one frame of
-- one motion (slot nil = bind pose), built once and cached; a box stands in
-- when a model cannot be read
function Host:_character(member, slot, frame)
  self.chars = self.chars or {}
  local Char = require("oras.gfx.Character")
  if not member then return nil end
  local m = Char.member(member)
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
  if f and f.mat then
    w("zone %d %s, matrix %d (%dx%d cells, area %s), tile %d,%d facing %s",
      f.zone or -1, f:zoneName(f.zone), f.mat.id, f.mat.width, f.mat.height, tostring(f.mat.area), f.gx, f.gz, f.facing)
    w("blocked: %s", tostring(f.blocked))
    w("draws %d (back walls %d), people %d, warps %d", #(self.draws or {}), self.walls or 0, #(f.people or {}), #(f.warps or {}))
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
  local ok = love.filesystem.write("oras_debug.txt", table.concat(L, "\n") .. "\n")
  local where = love.filesystem.getSaveDirectory() .. "/oras_debug.txt"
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
  g.push("all")
  g.origin()
  g.clear(0.08, 0.09, 0.12, 1)
  local ok, err = pcall(self._drawWorld, self)
  if not ok then self:_fail("draw", err) end
  g.pop()
  local w, h = g.getDimensions()
  g.setFont(self.font)
  local f = self.field
  if self.error then
    box(g, 20, 20, w - 40, h - 40)
    g.printf(self.error .. "\n\nPress A or Escape to go back to the launcher.", 36, 36, w - 72)
    return
  end
  if self.status then
    box(g, w / 2 - 220, h / 2 - 40, 440, 80)
    g.printf(self.status, w / 2 - 200, h / 2 - 28, 400, "center")
    if self.progress then
      g.setColor(1, 1, 1, 0.3); g.rectangle("fill", w / 2 - 200, h / 2 + 10, 400, 10)
      g.setColor(1, 1, 1, 1); g.rectangle("fill", w / 2 - 200, h / 2 + 10, 400 * self.progress, 10)
    end
    return
  end
  if f and f.mat then
    local name = f:zoneName(f.zone)
    box(g, 12, 12, self.font:getWidth(name) + 24, 32)
    g.print(name, 24, 18)
    g.setFont(self.small)
    local p = require("oras.gfx.Terrain").perm(f.mat, f.gx, f.gz) or 0
    local info = ("zone %d  matrix %d  tile %d,%d  perm %08X"):format(f.zone or -1, f.mat.id, f.gx, f.gz, p)
    local help = "Move: arrows / D-pad   Run: B   Talk: A   Camera: V / SELECT (Q / E turn)   Ghost: R / Tab   Debug: F12   Back: Esc"
    box(g, 12, h - 76, math.max(self.small:getWidth(info), self.small:getWidth(help),
      self.small:getWidth(f.blocked or "")) + 24, 64)
    g.print(info, 24, h - 70)
    g.print(f.blocked or "", 24, h - 52)
    g.print(help, 24, h - 34)
    g.setFont(self.font)
    if self.toastT then
      box(g, w / 2 - 160, 60, 320, 36)
      g.printf(self.toast, w / 2 - 150, 68, 300, "center")
    end
    local msg = f.events and f.events.text or f.message
    if msg then
      box(g, 40, h - 170, w - 80, 100)
      g.printf(msg, 60, h - 155, w - 120)
    end
    -- a script's Yes / No or menu: a list above the box's right end
    local choice = f.events and f.events.choice
    if choice and not choice.done then
      local lh = self.font:getHeight() + 6
      local cw = 0
      for _, o in ipairs(choice.options) do cw = math.max(cw, self.font:getWidth(o[1])) end
      cw = cw + 56
      local ch = #choice.options * lh + 16
      local cx, cy = w - 40 - cw, h - 178 - ch
      box(g, cx, cy, cw, ch)
      for i, o in ipairs(choice.options) do
        g.print((i == choice.cursor and "> " or "  ") .. o[1], cx + 16, cy + 8 + (i - 1) * lh)
      end
    end
  end
end

-- ------------------------------------------------------------ input / exit

function Host:quit()
  if self.quitting then return end
  self.quitting = true
  pcall(love.mouse.setVisible, true)
  if self.src and self.src.close then pcall(self.src.close) end
  require("src.core.HostShell").toLauncher()
end

function Host:keypressed(key)
  if key == "escape" then return self:quit() end
  if key == "f12" then return pcall(self.debugDump, self) end
  if key == "v" then return self:cycleCamera() end
  if (key == "q" or key == "e") and self:_freeCam() then
    self.camYawGoal = (self.camYawGoal or self.camYaw or 0) + (key == "q" and 1 or -1) * math.pi / 2
    return
  end
  if self.error and (key == "return" or key == "space" or key == "z") then return self:quit() end
  Input:keypressed(key)
end
function Host:keyreleased(key) Input:keyreleased(key) end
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
