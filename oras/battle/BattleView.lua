-- ORAS BATTLE SCREEN (step 7): the 3D stage and a plain HUD over
-- oras/battle/Battle.lua. The runtime (oras/Runtime.lua) opens it when a
-- script asks for a battle, feeds it input, and closes it when the core
-- says done.
--
-- The port's own drawing, following what the Terrarium mod found about
-- ORAS fights (its lib/ORASArenaStage.lua; nothing of the mod is loaded):
--   the stage    oras/battle/Arena.lua: tex0 x vertex colour x the
--                material constant (kc), cut-out / solid per material,
--                opaque meshes first, then blended, additive last, texture
--                scroll animations at 30 fps; the bases lifted 3 cm
--   the Pokemon  oras/battle/Actor.lua: the species' own battle motions,
--                skinned frame by frame at 30 fps (idle = motion 0), the
--                motion's visibility animation (alternate parts), flame
--                meshes additive after the body, battle size
--   the camera   behind and right of the player's Pokemon (eye -269, 215,
--                -663 cm; looking at 13, 40, 0; 30 degrees)
--
--   local v = View.new(host, data, party, request)   -- request from Events
--   v:load()          -- in the runtime's loading coroutine (yields)
--   v:update(dt, input) ; v:draw3D(...) ; v:drawHud(...) ; v.battle.done

local Battle = require("oras.battle.Battle")
local Actor = require("oras.battle.Actor")
local Arena = require("oras.battle.Arena")
local MoveFx = require("oras.battle.MoveFx")

local V = {}
V.__index = V

V.ENV = "kusa"                    -- grass: Route 101 (zone -> stage map later)
-- the singles shot: eye 269 cm to the side, 663 behind the middle, 215 up;
-- looking 13 cm across, 40 cm up
V.EYE = { -269, 215, -663 }
V.FOCUS = { 13, 40, 0 }
V.FOV = math.rad(30)
V.BASE_LIFT = 3                   -- bases clear of the floor's depth
V.ANIM_FPS = 30
V.FORMAT = {
  { "VertexPosition", "float", 3 },
  { "VertexTexCoord", "float", 2 },
  { "VertexColor", "float", 4 },
}

-- tex0 x vertex colour x kc, alpha test, live texture matrix
V.SHADER = [[
uniform mat4 vp;
uniform mat4 model;
uniform vec4 kc;
uniform float cutout;
uniform float solid;
uniform vec4 uvA;
uniform vec2 uvB;
#ifdef VERTEX
vec4 position(mat4 t, vec4 p) { return vp * (model * p); }
#endif
#ifdef PIXEL
vec4 effect(vec4 color, Image tex, vec2 uv, vec2 sc) {
  vec2 t = vec2(uv.x * uvA.x + uv.y * uvA.z + uvB.x, uv.x * uvA.y + uv.y * uvA.w + uvB.y);
  vec4 c = Texel(tex, t) * color * kc;
  if (c.a <= cutout + 0.004) discard;
  c.a = mix(c.a, 1.0, solid);
  return c;
}
#endif
]]
local IDENT_A, IDENT_B = { 1, 0, 0, 1 }, { 0, 0 }
local WHITE = { 1, 1, 1, 1 }
-- PICA wrap modes
local WRAP_PICA = { [0] = "clamp", [1] = "clampzero", [2] = "repeat", [3] = "mirroredrepeat" }

function V.new(host, data, party, req)
  local self = setmetatable({}, V)
  self.host, self.data, self.party, self.req = host, data, party, req
  self.env = req.env or V.ENV
  local tr = req.trainer and data.trainers and data.trainers[req.trainer]
  if tr then
    self.battle = Battle.new(data, party, nil, { noRun = true, canLose = req.canLose,
      trainer = { name = tr.name, className = tr.className, team = Battle.trainerTeam(data, tr) } })
  else
    local foe = Battle.newMon(data, req.species, req.level, { form = req.form })
    self.battle = Battle.new(data, party, foe, { noRun = req.noRun, canLose = req.canLose })
  end
  self.t = 0
  self.log = {}
  self.playing = {}            -- side -> { slot, start, hold, mon }
  return self
end

-- the battle motion slot each cue plays (oras/battle/Actor.lua), first
-- one the species has
V.MOTIONS = {
  physical = { 8, 9, 10, 11, 12 }, special = { 12, 13, 14, 8 },
  damage = { 16 }, faint = { 17 }, appear = { 3, 6 },
}

-- the stage and both Pokemon, straight from the dump (heavy: called from
-- a coroutine)
function V:load(status)
  local rom = self.host.rom
  if status then status("Loading the battle stage...") end
  coroutine.yield()
  self.arena = Arena.load(rom, self.env)
  self.actors = {}
  local function mon(m)
    if not m or self.actors[m.species] ~= nil then return end
    local sp = self.data.pokemon[m.species]
    if status then status(("Loading %s..."):format(sp and sp.name or "a Pokemon")) end
    coroutine.yield()
    local ok, a, why = pcall(Actor.load, rom, m.species, m.form)
    if not (ok and a) then
      self.log[#self.log + 1] = ("actor #%d failed: %s"):format(m.species, tostring(ok and why or a))
    end
    self.actors[m.species] = (ok and a) or false
  end
  mon(self.battle.foe.mon)
  for _, m in ipairs(self.battle.trainer and self.battle.trainer.team or {}) do mon(m) end
  for _, m in ipairs(self.party) do mon(m) end
end

function V:update(dt, input)
  self.t = self.t + dt
  -- a move's effect plays out before the text goes on (its own timeline)
  if self.fx then
    if not MoveFx.update(self.fx, dt) then self.fx = nil end
  end
  if not self.fx then self.battle:update(input) end
  -- the core's cues start motions: attack, hit, faint (a fainted Pokemon
  -- holds its last frame until it is replaced)
  local cues = self.battle.anims
  while #cues > 0 do
    local c = table.remove(cues, 1)
    local a = c.mon and self.actors and self.actors[c.mon.species]
    -- OPTIONS -> BATTLE EFFECTS off: no move effects (motions still play)
    local effects = not (self.host.options and self.host.options.animations == false)
    if effects and c.move and (c.kind == "physical" or c.kind == "special") then
      local ok, run = pcall(MoveFx.start, self.host.rom, c.move, self:fxHost(c.side))
      self.fx = ok and run or nil
    end
    if a then
      for _, slot in ipairs(V.MOTIONS[c.kind] or {}) do
        if a.motions[slot] then
          self.playing[c.side] = { slot = slot, start = self.t, hold = c.kind == "faint", mon = c.mon }
          break
        end
      end
    end
  end
end

-- body points of the two Pokemon for a move's effect (oras/battle/MoveFx.lua):
-- on the base, at fractions of the standing height (the game reads them off
-- the model's own points -- approximated until those are read)
V.POINTS = { origin = { 0, 0 }, center = { 0.5, 0 }, chest = { 0.55, 0.15 },
             mouth = { 0.7, 0.3 }, eye = { 0.8, 0.2 } }
function V:fxHost(attackerSide)
  local view = self
  local function sideOf(role)
    if role == "attacker" then return attackerSide end
    return attackerSide == "player" and "foe" or "player"
  end
  local function zOf(side) return side == "player" and -Arena.SIDE_Z or Arena.SIDE_Z end
  return {
    forward = function(role) return { 0, 0, zOf(sideOf(role)) < 0 and 1 or -1 } end,
    point = function(role, slot)
      local side = sideOf(role)
      local b = view.battle
      local mon = side == "player" and b.player.mon or b.foe.mon
      local a = mon and view.actors[mon.species]
      local h = a and Actor.battleHeight(a.dex, a.size.height, a.size.span) or 60
      local pt = V.POINTS[slot] or V.POINTS.center
      local z = zOf(side)
      local fwd = z < 0 and 1 or -1
      return { 0, (view.baseTop or 0) + h * pt[1], z + fwd * h * pt[2] }
    end,
  }
end

-- the motion and frame a side's Pokemon shows now: a cue's motion while it
-- plays (a faint holds its end; nil = gone), else the idle loop
function V:motionOf(sideKey, a, mon)
  local p = self.playing[sideKey]
  if p and p.mon == mon then
    local n = Actor.frames(a, p.slot)
    local f = math.floor((self.t - p.start) * Actor.FPS)
    if f < n then return p.slot, f end
    if p.hold then return p.slot, n - 1, true end
    self.playing[sideKey] = nil
  end
  return Actor.IDLE, math.floor(self.t * Actor.FPS) % Actor.frames(a, Actor.IDLE)
end

-- ------------------------------------------------------------ stage

local function newImage(data, wu, wv, map)
  local ok, img = pcall(love.graphics.newImage, data)
  if not ok then return nil end
  img:setFilter("linear", "linear")
  pcall(img.setWrap, img, map[wu] or "repeat", map[wv] or "repeat")
  return img
end

-- one finished stage model as LOVE meshes (lib/ORASArenaStage.lua piece)
function V:piece(key, m)
  self.pieces = self.pieces or {}
  if self.pieces[key] ~= nil then return self.pieces[key] or nil end
  local list = {}
  local imgs = {}
  for _, ms in ipairs(m.meshes or {}) do
    local verts = {}
    for i = 0, #ms.v / 9 - 1 do
      local o = i * 9
      verts[#verts + 1] = { ms.v[o + 1], ms.v[o + 2], ms.v[o + 3], ms.v[o + 4], ms.v[o + 5],
                            ms.v[o + 6], ms.v[o + 7], ms.v[o + 8], ms.v[o + 9] }
    end
    local data = ms.tex and m.images and m.images[ms.tex]
    local ik = tostring(ms.tex) .. "|" .. tostring(ms.wrapU) .. "|" .. tostring(ms.wrapV)
    if data and imgs[ik] == nil then imgs[ik] = newImage(data, ms.wrapU, ms.wrapV, WRAP_PICA) or false end
    local tex = imgs[ik]
    if #verts >= 3 and tex then
      local ok, mesh = pcall(love.graphics.newMesh, V.FORMAT, verts, "triangles", "static")
      if ok and mesh then
        pcall(mesh.setVertexMap, mesh, ms.idx)
        mesh:setTexture(tex)
        local blend = ms.blend or "alpha"
        local solid = blend == "opaque"
        list[#list + 1] = {
          mesh = mesh, blend = blend, solid = solid and 1 or 0,
          cutout = ms.cutout or (solid and -1 or 0), kc = ms.kc or WHITE,
          uvt = ms.anim and ms.uvt or nil, uv = ms.anim and m.uv and m.uv[ms.mat] or nil,
          pass = blend == "opaque" and 1 or (blend == "add" and 3 or 2),
        }
      end
    end
  end
  self.pieces[key] = #list > 0 and list or false
  return self.pieces[key] or nil
end

-- the live texture matrix of an animated mesh (lib/ORASArenaStage.lua animUV)
local function animUV(it, now)
  local H = require("oras.ctr.H3d")
  local t, a = it.uvt, it.uv
  local f = 0
  if (a.frames or 0) > 0 then f = (now * V.ANIM_FPS) % a.frames end
  local rot = tonumber(H.sampleCurve(a.r, f)) or t[4]
  local tx = tonumber(H.sampleCurve(a.x, f)) or t[5]
  local ty = tonumber(H.sampleCurve(a.y, f)) or t[6]
  local m = H.uvMatrix(t[1], t[2], t[3], rot, tx, ty)
  return { m.m11, -m.m12, m.m21, -m.m22 }, { m.m41, 1 - m.m42 }
end

local function drawPiece(sh, list, matrix, pass, now)
  if not list then return end
  local g = love.graphics
  sh:send("model", "row", matrix)
  for _, it in ipairs(list) do
    if it.pass == pass then
      sh:send("kc", it.kc)
      sh:send("cutout", it.cutout)
      sh:send("solid", it.solid)
      local ua, ub = IDENT_A, IDENT_B
      if it.uvt and it.uv then
        local ok, a, b = pcall(animUV, it, now)
        if ok then ua, ub = a, b end
      end
      sh:send("uvA", ua)
      sh:send("uvB", ub)
      if it.blend == "add" then g.setBlendMode("add", "alphamultiply")
      else g.setBlendMode("alpha", "alphamultiply") end
      g.draw(it.mesh)
    end
  end
end

-- ------------------------------------------------------------ Pokemon

-- the actor's LOVE meshes: one streamed mesh a group, rewritten per frame
function V:actorMeshes(a)
  if a.gpu then return a.gpu end
  a.gpu = {}
  for mi, ms in ipairs(a.meshes) do
    local verts = {}
    local o = a.origin
    for k = 0, #ms.v / 5 - 1 do
      local b = k * 5
      verts[k + 1] = { ms.v[b + 1] - o[1], ms.v[b + 2] - o[2], ms.v[b + 3] - o[3], ms.v[b + 4], ms.v[b + 5], 1, 1, 1, 1 }
    end
    local ok, mesh = pcall(love.graphics.newMesh, V.FORMAT, verts, "triangles", "stream")
    local tex = newImage(ms.image, ms.wrapU, ms.wrapV, WRAP_PICA)
    if ok and mesh and tex then
      pcall(mesh.setVertexMap, mesh, ms.idx)
      mesh:setTexture(tex)
      a.gpu[mi] = { mesh = mesh, verts = verts }
    end
  end
  return a.gpu
end

-- the game's frame of motion `slot` (30 fps), skinned (oras/battle/Actor.lua)
function V:poseActor(a, slot, f)
  local key = slot .. "|" .. f
  if a.posedKey == key then return end
  a.posedKey = key
  local frame = Actor.frame(a, slot, f)
  if not frame then return end
  for mi, gm in pairs(a.gpu) do
    local pos = frame[mi]
    if pos then
      local verts = gm.verts
      for k = 1, #verts do
        local v = verts[k]
        v[1], v[2], v[3] = pos[k * 3 - 2], pos[k * 3 - 1], pos[k * 3]
      end
      gm.mesh:setVertices(verts)
    end
  end
end

-- one Pokemon standing at (0, y, z) facing yaw, playing its current motion
function V:drawActor(sh, Mat4, sideKey, mon, z, yaw, y)
  local a = mon and self.actors[mon.species]
  if not a then return end
  local g = love.graphics
  self:actorMeshes(a)
  local slot, f, ended = self:motionOf(sideKey, a, mon)
  -- fainted and its faint motion over: gone from the stage
  if mon.hp <= 0 and (ended or not a.motions[17]) then return end
  self:poseActor(a, slot, f)
  local s = Actor.scale(a)
  sh:send("model", "row", Mat4.mul(Mat4.translate(0, y, z), Mat4.mul(Mat4.rotateY(yaw), Mat4.scale(s, s, s))))
  sh:send("kc", WHITE)
  sh:send("uvA", IDENT_A)
  sh:send("uvB", IDENT_B)
  -- the body (alpha-tested, depth written), then flames (additive)
  for pass = 1, 2 do
    for mi, ms in ipairs(a.meshes) do
      local gm = a.gpu[mi]
      if gm and (ms.glow and 2 or 1) == pass and Actor.visible(a, ms, slot, f) then
        sh:send("cutout", ms.glow and 0 or 0.5)
        sh:send("solid", ms.glow and 0 or 1)
        if ms.glow then g.setBlendMode("add", "alphamultiply"); g.setDepthMode("lequal", false)
        else g.setBlendMode("alpha", "alphamultiply"); g.setDepthMode("lequal", true) end
        g.draw(gm.mesh)
      end
    end
  end
  g.setDepthMode("lequal", true)
  g.setBlendMode("alpha", "alphamultiply")
end

-- ------------------------------------------------------------ frame

function V:draw3D(_, Mat4, w, h)
  local g = love.graphics
  if self.shader == nil then
    local ok, sh = pcall(g.newShader, V.SHADER)
    self.shader = ok and sh or false
    if not ok then error("battle shader: " .. tostring(sh), 0) end
  end
  local sh = self.shader
  local proj = Mat4.mul(Mat4.scale(1, -1, 1), Mat4.perspective(V.FOV, w / h, 10, 40000))
  local vp = Mat4.mul(proj, Mat4.lookAt(V.EYE, V.FOCUS, { 0, 1, 0 }))
  g.clear(0.55, 0.75, 0.95, 1, true, 1)
  g.setMeshCullMode("none")
  g.setShader(sh)
  sh:send("vp", "row", vp)
  g.setColor(1, 1, 1, 1)
  local a = self.arena or {}
  local I = Mat4.translate(0, 0, 0)
  local stage = a.stage and self:piece("stage", a.stage)
  local back = a.backdrop and self:piece("backdrop", a.backdrop)
  local base = a.base and self:piece("base", a.base)
  local lift = V.BASE_LIFT
  local baseTop = (a.base and a.base.top or 0) + lift
  local function pieces(pass)
    drawPiece(sh, back, I, pass, self.t)
    drawPiece(sh, stage, I, pass, self.t)
    drawPiece(sh, base, Mat4.translate(0, lift, -Arena.SIDE_Z), pass, self.t)
    drawPiece(sh, base, Mat4.translate(0, lift, Arena.SIDE_Z), pass, self.t)
  end
  -- opaque and cut-out meshes write depth; blended ones go after, without
  g.setDepthMode("lequal", true)
  pieces(1)
  local b = self.battle
  if b.foe.mon then self:drawActor(sh, Mat4, "foe", b.foe.mon, Arena.SIDE_Z, math.pi, baseTop) end
  if b.player.mon then self:drawActor(sh, Mat4, "player", b.player.mon, -Arena.SIDE_Z, 0, baseTop) end
  g.setDepthMode("lequal", false)
  pieces(2)
  pieces(3)
  g.setBlendMode("alpha", "alphamultiply")
  g.setShader()
  g.setDepthMode()
  self.baseTop = baseTop
  -- the move's particles, as screen quads over the frame
  if self.fx then
    local function project(x, y, z)
      local m = vp
      local cw = m[13] * x + m[14] * y + m[15] * z + m[16]
      if cw < 1 then return nil end
      local cx = m[1] * x + m[2] * y + m[3] * z + m[4]
      local cy = m[5] * x + m[6] * y + m[7] * z + m[8]
      return (cx / cw * 0.5 + 0.5) * w, (cy / cw * 0.5 + 0.5) * h
    end
    pcall(MoveFx.draw, self.fx, project, w, h)
  end
end

-- ------------------------------------------------------------ HUD
--
-- The top screen (oras/ui/Text.lua, 400 x 240 scaled): the foe's plate top
-- left, the player's above the talk window right, the talk window. The
-- commands and moves are the BOTTOM screen's, as in ORAS (drawBottom, through
-- the engine's SecondScreen); with 2ND SCREEN = OFF (or SWAP put away) they
-- stand on the top screen's right instead.

local Text = require("oras.ui.Text")

local function plate(x, y, s, data, mon, showHp)
  local w, h = 150 * s, (showHp and 40 or 32) * s
  Text.panel(x, y, w, h, s)
  Text.print(Battle.name(data, mon), x + 8 * s, y + 4 * s, 14 * s, Text.WHITE)
  Text.print("Lv. " .. mon.level, x, y + 4 * s, 12 * s, Text.WHITE, w - 8 * s, "right")
  Text.hp(x + 8 * s, y + 22 * s, w - 16 * s, 6 * s, mon.hp / mon.stats.hp)
  if showHp then
    Text.print(("%d/%d"):format(mon.hp, mon.stats.hp), x, y + 27 * s, 11 * s, Text.WHITE, w - 8 * s, "right")
  end
end

-- the bottom band of the top screen (400 x 240 units): with no bottom
-- screen the commands share it with a smaller talk window -- window left,
-- FIGHT / BAG / POKEMON / RUN as a 2 x 2 grid right; the moves take the
-- whole band. Nothing stands over the field.
V.BAND = { y = 186, h = 48 }
V.BAND_WINDOW = { 8, 186, 214, 48 }
V.BAND_FULL = { 8, 186, 384, 48 }

-- what oras/ui/Ui.battleHud draws for one side
function V:hudMon(mon, withExp)
  if not mon then return nil end
  local v = { name = Battle.name(self.data, mon), level = mon.level, hp = mon.hp, maxHp = mon.stats.hp, gender = mon.gender }
  if withExp then
    local sp = self.data.pokemon[mon.species] or {}
    local a, b = Battle.expFor(sp.growthRate, mon.level), Battle.expFor(sp.growthRate, mon.level + 1)
    v.expFrac = (b > a) and ((mon.exp or a) - a) / (b - a) or 0
  end
  return v
end

function V:drawHud(w, h)
  local b = self.battle
  local data = self.data
  local ox, oy, s = Text.top(w, h)
  local p = b.player.mon
  local Ui = require("oras.ui.Ui")
  -- a window in the top screen's bottom strip (battle text, "What will
  -- ... do?", or the commands band with no bottom screen) lifts the
  -- player's box above it
  local inMenu = not b.text and (b.menu == "commands" or b.menu == "moves")
  local lift = b.text ~= nil or b.menu == "commands" or (inMenu and not self.host.bottomOn)
  -- the game's boxes (btl_up01); the drawn plates when it is missing
  if not Ui.battleHud({ foe = self:hudMon(b.foe.mon), player = self:hudMon(p, true), lift = lift }, w, h) then
    plate(ox + 8 * s, oy + 8 * s, s, data, b.foe.mon, false)
    if p then plate(ox + 242 * s, oy + 140 * s, s, data, p, true) end
  end
  local text = b.text and (self.host.typed and self.host:typed(b.text) or b.text)
  local menu = not b.text and (b.menu == "commands" or b.menu == "moves")
  local here = menu and not self.host.bottomOn
  if here and b.menu == "moves" then
    -- the four moves fill the band
    self:drawCommands(ox + 8 * s, oy + V.BAND.y * s, 384 * s, V.BAND.h * s, s)
    return
  end
  if not text and b.menu == "commands" then text = ("What will %s do?"):format(p and Battle.name(data, p) or "you") end
  if here then
    Text.message(text or "", w, h, V.BAND_WINDOW)
    self:drawCommands(ox + 228 * s, oy + V.BAND.y * s, 164 * s, V.BAND.h * s, s, true)
  elseif text then
    -- the game's battle window (msg_win), else the drawn band
    if not Ui.battleMessage(text, w, h) then Text.message(text, w, h, V.BAND_FULL) end
  end
end

-- the commands / moves in a box (x, y, w, h) at scale s
V.COMMAND_COLOURS = { FIGHT = { 0.85, 0.25, 0.2 }, BAG = { 0.95, 0.65, 0.15 },
                      POKEMON = { 0.3, 0.7, 0.3 }, RUN = { 0.25, 0.45, 0.85 } }
V.COMMAND_LABELS = { FIGHT = "FIGHT", BAG = "BAG", POKEMON = "POKéMON", RUN = "RUN" }
function V:drawCommands(x, y, w, h, s, grid)
  local g = love.graphics
  local b = self.battle
  local data = self.data
  local p = b.player.mon
  if b.menu == "moves" and p then
    local bw, bh = (w - 6 * s) / 2, (h - 6 * s) / 2
    for i = 1, 4 do
      local m = p.moves[i]
      local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
      local bx, by = x + col * (bw + 6 * s), y + row * (bh + 6 * s)
      Text.panel(bx, by, bw, bh, s)
      if m then
        if i == b.moveCursor then Text.row(bx + 3 * s, by + 3 * s, bw - 6 * s, bh - 6 * s, true, s) end
        local mv = data.moves[m.id] or {}
        local big = math.min(13 * s, bh * 0.5)
        Text.print(Battle.moveName(data, m.id), bx + 8 * s, by + (bh - big) / 2, big, Text.WHITE)
        Text.print(("%s  %d/%d"):format(Battle.TYPES[mv.typeId or 0] or "?", m.pp, m.maxPp), bx, by + (bh - big * 0.8) / 2,
          big * 0.8, { 0.85, 0.9, 1, 1 }, bw - 8 * s, "right")
      end
    end
    return
  end
  local n = #Battle.COMMANDS
  local gap = (grid and 3 or 5) * s
  local cols = grid and 2 or 1
  local rows = math.ceil(n / cols)
  local bw_ = (w - (cols - 1) * gap) / cols
  local bh = (h - (rows - 1) * gap) / rows
  for i, c in ipairs(Battle.COMMANDS) do
    local col, row = (i - 1) % cols, math.floor((i - 1) / cols)
    local x = x + col * (bw_ + gap)
    local w = bw_
    local by = y + row * (bh + gap)
    local col = V.COMMAND_COLOURS[c] or { 0.4, 0.4, 0.5 }
    g.setColor(col[1] * 0.55, col[2] * 0.55, col[3] * 0.55, 0.95)
    g.rectangle("fill", x, by, w, bh, 8 * s, 8 * s)
    g.setColor(col[1], col[2], col[3], 1)
    g.rectangle("fill", x + 2 * s, by + 2 * s, w - 4 * s, bh - 4 * s, 7 * s, 7 * s)
    if i == b.cursor then
      g.setColor(1, 1, 1, 0.9)
      g.setLineWidth(math.max(1, 2.5 * s))
      g.rectangle("line", x + 1 * s, by + 1 * s, w - 2 * s, bh - 2 * s, 8 * s, 8 * s)
    end
    g.setColor(1, 1, 1, 1)
    local size = math.min(16 * s, bh * 0.6)
    Text.print(V.COMMAND_LABELS[c] or c, x, by + bh / 2 - size / 2, size, Text.WHITE, w, "center")
  end
end

-- the bottom screen (256 x 192, SecondScreen space): the commands / moves,
-- else the field behind a plain backdrop
function V:drawBottom(w, h)
  local g = love.graphics
  g.setColor(0.10, 0.16, 0.28, 1)
  g.rectangle("fill", 0, 0, w, h)
  g.setColor(1, 1, 1, 1)
  local b = self.battle
  local s = math.min(w / Text.BOTTOM_W, h / Text.BOTTOM_H)
  local Ui = require("oras.ui.Ui")
  self.layoutBottom = false
  if (b.menu == "commands" or b.menu == "moves") and not b.text then
    -- the game's action_select / waza_select, else the drawn buttons
    local ok
    if b.menu == "moves" then
      local moves = {}
      for i, m in ipairs(b.player.mon and b.player.mon.moves or {}) do
        local mv = self.data.moves[m.id] or {}
        moves[i] = { name = Battle.moveName(self.data, m.id), pp = m.pp, maxPp = m.maxPp, type = Battle.TYPES[mv.typeId or 0] }
      end
      ok = Ui.battleMoves(moves, b.moveCursor, w, h)
    else
      ok = Ui.battleCommands(b.cursor, w, h)
    end
    self.layoutBottom = ok
    if not ok then self:drawCommands(12 * s, 12 * s, w - 24 * s, h - 24 * s, s) end
  end
end

-- a tap on the bottom screen's buttons -> the input the battle core reads
-- (the cursor set on the tapped button, then A; the back button = B)
function V:tapInput(tap, input)
  if not (tap and self.layoutBottom) then return input end
  local b = self.battle
  local hit = require("oras.ui.Ui").hitBattle(tap[1], tap[2])
  if hit == "back" and b.menu == "moves" then return { b = true } end
  if type(hit) == "table" and hit[1] == "command" and b.menu == "commands" then
    b.cursor = hit[2]
    return { a = true }
  end
  if type(hit) == "table" and hit[1] == "move" and b.menu == "moves" then
    b.moveCursor = hit[2]
    return { a = true }
  end
  return input
end

return V
