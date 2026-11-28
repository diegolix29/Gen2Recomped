-- ORAS DEMO PLAYER: plays one of the game's cutscene sequences (GARC a/1/6/2,
-- oras/demo/Seq.lua) the way its sequence player does -- the cameras, set
-- models, Pokemon, trainers, layouts and fades the file schedules, frame by
-- frame at 30 fps, from the resources of GARC a/1/5/2.
--
-- Played: cameras (CGFX camera animations, oras/ctr/CgfxCam.lua), set
-- models with their texture scrolls, their positions and scales, Pokemon
-- (battle models) with their demo motions (a/1/5/2 GF motion packs) or
-- battle motions, place / turn / scale / show / hide, the player's field
-- model, layouts with their animations (the title logo, the Game Freak
-- logo), fades, particles (0x47, CGFX through the battles' simulator).
-- Not yet: the sets' visibility animations, lights.
--
--   local p = Player.new(host, scene, member, opts)   -- opts.region (layout
--                                                     -- group), opts.charScale
--   p:load()                 -- in a coroutine (yields between resources)
--   p:update(dt) ; p.f ; p:done()
--   p:draw3D(w, h, clear)    -- clear = false: an overlay layer
--   p:drawLayouts(w, h)      -- 2D, top screen
--   p:fade() -> alpha, {r, g, b}

local Seq = require("oras.demo.Seq")
local CgfxCam = require("oras.ctr.CgfxCam")
local Mat4 = require("oras.gfx.Mat4")
local GARC = require("oras.ctr.GARC")

local P = {}
P.__index = P
P.FPS = 30
P.DEMO_MOTION = 200            -- Actor motion slots for demo motions: 200 + member
P.ENGLISH = 5                  -- the layout group of the US / English logo

local u32, s32, f32 = Seq.u32, Seq.s32, Seq.f32

function P.new(host, scene, member, opts)
  local self = setmetatable({}, P)
  self.host, self.scene, self.member = host, scene, member
  self.opts = opts or {}
  self.rom = host.rom
  self.f = 0
  self.cams, self.actors, self.layouts, self.modelKeys = {}, {}, {}, {}
  local g = assert(GARC.open(self.rom, Seq.PATH))
  local bytes = g:member(member)
  local seq, why = Seq.parse(bytes)
  if not seq then error(("demo %d: %s"):format(member, tostring(why)), 0) end
  self.frames, self.recs = seq.frames, seq.records
  -- records by opcode, in file order
  self.byOp = {}
  for _, r in ipairs(self.recs) do
    self.byOp[r.op] = self.byOp[r.op] or {}
    table.insert(self.byOp[r.op], r)
  end
  return self
end

local function ops(self, op) return self.byOp[op] or {} end

-- the skeletal animation (0x08) scheduled with an object: same slot and
-- group, started with it or after it, the latest by frame f
local function skelOf(self, r, f)
  local best
  for _, a in ipairs(ops(self, 0x08)) do
    if a.slot == r.slot and a.group == r.group and a.start >= r.start and a.start <= (f or a.start) then best = a end
  end
  return best
end

-- the animation frame of a skeletal record at demo frame f (word 2 = loop)
function P:animFrame(a, f)
  local t = f - a.start
  local anim = self.scene:skeletal(u32(a.args, 0))
  local n = anim and math.floor(anim.frames or 0) or 0
  if n > 0 then
    if u32(a.args, 2) == 1 then t = t % (n + 1) else t = math.min(t, n) end
  end
  return t
end

-- the material animation scheduled with a model (same slot, same start)
local function modelAnim(self, r)
  for _, op in ipairs({ 0x07, 0x09 }) do
    for _, a in ipairs(ops(self, op)) do
      if a.slot == r.slot and a.start == r.start then return u32(a.args, 0) end
    end
  end
end

-- the layout of a pack member: its first .bclyt
local function layoutOf(rom, member)
  local Darc = require("oras.ctr.Darc")
  local Layout = require("oras.ui.Layout")
  local pack = Darc.load(rom, "a/1/5/2", member)
  if not pack then return nil end
  local name, anims = nil, {}
  for _, n in ipairs(pack.names) do
    local base = n:gsub("^.*/", "")
    if base:match("%.bclyt$") and not name then name = base:gsub("%.bclyt$", "") end
    if base:match("%.bclan$") then anims[#anims + 1] = base:gsub("%.bclan$", "") end
  end
  if not name then return nil end
  table.sort(anims)
  local lay = Layout.load(rom, "a/1/5/2", member, name)
  if lay then lay.animNames = anims end
  return lay
end

-- every resource the demo names, loaded once (heavy: from a coroutine)
function P:load()
  local sc = self.scene
  local Actor = require("oras.battle.Actor")
  local function yield() if coroutine.running() then coroutine.yield() end end
  for _, r in ipairs(ops(self, 0x51)) do
    local m = u32(r.args, 0)
    if self.cams[m] == nil then
      local ok, cam = pcall(CgfxCam.parse, sc:member(m))
      self.cams[m] = (ok and cam) or false
    end
  end
  for _, r in ipairs(ops(self, 0x01)) do
    local m = u32(r.args, 0)
    local key = sc:loadMember(m, modelAnim(self, r))
    self.modelKeys[r] = key
    for _, a in ipairs(ops(self, 0x08)) do
      if a.slot == r.slot then sc:skeletal(u32(a.args, 0)) end
    end
    yield()
  end
  for _, op in ipairs({ 0x15, 0x16, 0x17 }) do
    for _, r in ipairs(ops(self, op)) do
      local dex, form = u32(r.args, 0), u32(r.args, 1)
      local key = dex .. "/" .. form
      if self.actors[key] == nil then
        local ok, a = pcall(Actor.load, self.rom, dex, form)
        if not (ok and a) and form ~= 0 then ok, a = pcall(Actor.load, self.rom, dex, 0) end
        self.actors[key] = (ok and a) or false
        yield()
      end
      local a = self.actors[key]
      local motion = u32(r.args, 4)
      if a and motion > 0 and not a.motions[P.DEMO_MOTION + motion] then
        local bytes = sc:member(motion)
        if bytes then Actor.addMotionPack(a, bytes, P.DEMO_MOTION + motion) end
      end
      -- 0x22 [0, material anim, VISIBILITY anim, material anim, 0]: which
      -- of the model's alternate parts show during the demo motion (Latias'
      -- pm0381_00_BodySkin -- both drawn at once flicker as a double mesh)
      if a and motion > 0 then
        for _, q in ipairs(ops(self, 0x22)) do
          if q.slot == r.slot and q.start == r.start then
            local vm = u32(q.args, 2)
            local vb = vm > 0 and sc:member(vm)
            if vb and vb:sub(1, 4) == "BCH\0" then
              local B, H = require("oras.ctr.Bch"), require("oras.ctr.H3d")
              local ok, list = pcall(function()
                local h = B.header(vb)
                return H.visibilityAnimations(B.relocate(vb, h), h)
              end)
              a.visAnims = a.visAnims or {}
              if ok and list and list[1] then a.visAnims[P.DEMO_MOTION + motion] = list[1] end
            end
          end
        end
      end
    end
  end
  for _, r in ipairs(ops(self, 0x02)) do
    pcall(require("oras.gfx.Character").load, self.rom, u32(r.args, 0))
    for _, a in ipairs(ops(self, 0x08)) do
      if a.slot == r.slot and a.group == r.group then sc:skeletal(u32(a.args, 0)) end
    end
    yield()
  end
  -- the cast in battle quality (0x3A: GARC a/1/3/3 character, Actor.loadTrainer)
  self.trainers = {}
  for _, r in ipairs(ops(self, 0x3A)) do
    local k = u32(r.args, 1)
    if self.trainers[k] == nil and self:castFits(r) then
      local ok, a = pcall(Actor.loadTrainer, self.rom, k)
      self.trainers[k] = (ok and a) or false
      if not (ok and a) then self.trainerError = tostring(a) end
      yield()
    end
  end
  -- particles (0x47 [CGFX member, 0, 1, attach, 0]: a/1/5/2 CGFX files --
  -- the opening's pond ripples, leaf flashes, the trails behind Latios /
  -- Latias, the speed-up lines)
  self.pfx = {}
  for _, r in ipairs(ops(self, 0x47)) do
    local m = u32(r.args, 0)
    if self.pfx[m] == nil then
      local ok, fx = pcall(P.particleFile, sc, m)
      self.pfx[m] = (ok and fx) or false
      yield()
    end
  end
  for _, r in ipairs(ops(self, 0x59)) do
    local m = u32(r.args, 0)
    if self.layouts[m] == nil and (r.group == 0 or r.group == (self.opts.region or P.ENGLISH)) then
      local ok, lay = pcall(layoutOf, self.rom, m)
      self.layouts[m] = (ok and lay) or false
    end
  end
end

-- the player's gender groups: 11 / 17 Brendan's take of a scene, 12 / 18
-- May's (the cast record the other one sees is the rival: demo 8 puts May,
-- character 4, in group 11); other groups (15 / 16 the version's team
-- leader) are not told apart yet and drawn only from group 0
P.MALE_GROUPS, P.FEMALE_GROUPS = { [11] = true, [17] = true }, { [12] = true, [18] = true }
function P:castFits(r)
  local female = self.host.playerFemale and true or false
  if P.MALE_GROUPS[r.group] then return not female end
  if P.FEMALE_GROUPS[r.group] then return female end
  return r.group == 0
end

-- an overlay layer's "opaque" combiner effects drawn through their alpha
-- (the title's lava ring ed_youganAMT, a/1/5/2 #79: blend ONE / ZERO with
-- its cloud mask as alpha -- drawn opaque it covered Groudon)
function P:maskOpaque()
  for _, key in pairs(self.modelKeys or {}) do
    local list = self.scene.sets[key]
    for _, it in ipairs(type(list) == "table" and list or {}) do
      if it.tev and it.pass == 1 then it.pass, it.blend, it.solid = 2, "alpha", 0 end
    end
  end
end

function P:update(dt)
  self.f = self.f + dt * P.FPS
  if self.opts.loop and self.f >= self.frames then self.f = self.f % math.max(1, self.frames) end
  local ok, why = pcall(self.stepParticles, self)
  if not ok then self.particleError = tostring(why) end
end

-- ------------------------------------------------------------ particles

-- a CGFX particle file of a/1/5/2 with its textures as LOVE images
function P.particleFile(scene, member)
  local Cgfx = require("oras.ctr.Cgfx")
  local bytes = scene:member(member)
  local fx = bytes and Cgfx.parse(bytes)
  if not fx then return nil end
  fx.images = {}
  for _, t in ipairs(fx.textures) do
    local okI, img = pcall(Cgfx.texturePixels, bytes, t)
    if okI and img then
      local okG, gimg = pcall(love.graphics.newImage, img)
      if okG then gimg:setFilter("linear", "linear"); fx.images[t.name] = gimg end
    end
  end
  return fx
end

-- where a particle record emits now: 0x4E [model slot, bone name] = a bone
-- of that set model (the locator Latios / Latias fly along) with the
-- record's scale; else 0x48 [x y z] place x 0x4C [s s s] scale
P.LOOP_SPAN = 120   -- records longer than this re-run their emitters (guess:
                    -- the leaf flashes / trails emit once in 9-14 frames)
function P:particleMatrix(r, f)
  local function pick(op)
    local best
    for _, q in ipairs(ops(self, op)) do
      if q.slot == r.slot and q.start <= f and q.start >= r.start then best = q end
    end
    return best
  end
  local sx, sy, sz = 1, 1, 1
  local s = pick(0x4C)
  if s then sx, sy, sz = f32(s.args, 0), f32(s.args, 1), f32(s.args, 2) end
  local at = pick(0x4E)
  if at then
    local mslot = u32(at.args, 0)
    local name = at.args:sub(5, 20):gsub("%z.*$", "")
    local mr = self:modelOn(mslot, f)
    local sk = mr and skelOf(self, mr, f)
    local bw = mr and sk and self.scene:bone(self.modelKeys[mr], u32(sk.args, 0), self:animFrame(sk, f), name)
    if bw then return Mat4.mul(Mat4.mul(self:placeMatrix(mslot, f), bw), Mat4.scale(sx, sy, sz)) end
    return Mat4.mul(self:placeMatrix(mslot, f), Mat4.scale(sx, sy, sz))
  end
  local x, y, z = 0, 0, 0
  local p = pick(0x48)
  if p then x, y, z = f32(p.args, 0), f32(p.args, 1), f32(p.args, 2) end
  return Mat4.mul(Mat4.translate(x, y, z), Mat4.scale(sx, sy, sz))
end

-- new particles are baked into world space where they are born, so a
-- moving emitter leaves its trail behind it
local function bake(m)
  local k = (math.sqrt(m[1] * m[1] + m[5] * m[5] + m[9] * m[9])
           + math.sqrt(m[2] * m[2] + m[6] * m[6] + m[10] * m[10])
           + math.sqrt(m[3] * m[3] + m[7] * m[7] + m[11] * m[11])) / 3
  return function(p)
    local x, y, z = p.x, p.y, p.z
    p.x = m[1] * x + m[2] * y + m[3] * z + m[4]
    p.y = m[5] * x + m[6] * y + m[7] * z + m[8]
    p.z = m[9] * x + m[10] * y + m[11] * z + m[12]
    local vx, vy, vz = p.vx, p.vy, p.vz
    p.vx = m[1] * vx + m[2] * vy + m[3] * vz
    p.vy = m[5] * vx + m[6] * vy + m[7] * vz
    p.vz = m[9] * vx + m[10] * vy + m[11] * vz
    if p.ax then
      local ax, ay, az = p.ax, p.ay, p.az
      p.ax = m[1] * ax + m[2] * ay + m[3] * az
      p.ay = m[5] * ax + m[6] * ay + m[7] * az
      p.az = m[9] * ax + m[10] * ay + m[11] * az
    end
    p.k = k
  end
end

-- the emitters' window (frames) of a particle file
local function window(fx)
  local n = 1
  for _, em in ipairs(fx.emitters or {}) do n = math.max(n, (em.delay or 0) + (em.duration or 1)) end
  return n
end

-- run the particle records frame by frame up to the demo's frame
function P:stepParticles()
  if not self.pfx then return end
  local Sim = require("oras.battle.Particles")
  local now = math.floor(self.f)
  if self.pf == nil or now < self.pf then self.pf, self.plive = -1, {} end
  if now - self.pf > 90 then self.pf = now - 90 end
  for fr = self.pf + 1, now do
    for _, r in ipairs(ops(self, 0x47)) do
      local fx = self.pfx[u32(r.args, 0)]
      if fx and r.start == fr then
        local attached = false
        for _, q in ipairs(ops(self, 0x4E)) do
          if q.slot == r.slot and q.start >= r.start and q.start <= math.max(r.finish, r.start) then attached = true end
        end
        local span = math.max(r.finish, r.start) - r.start
        self.plive[#self.plive + 1] = {
          rec = r, fx = fx, sim = Sim.new(fx, { seed = 7 + r.start * 31 + r.slot }),
          loop = attached or span > P.LOOP_SPAN, window = window(fx), maxQuad = 1e9,
        }
      end
    end
    for i = #self.plive, 1, -1 do
      local l = self.plive[i]
      local r = l.rec
      local stop = fr > math.max(r.finish, r.start)
      for _, q in ipairs(ops(self, 0x4F)) do
        if q.slot == r.slot and q.start == fr then stop = true end
      end
      if stop then Sim.stopEmitting(l.sim) end
      if not l.sim.stopped then
        if l.loop and l.sim.frame >= l.window then l.sim.frame = 0 end
        l.sim.onSpawn = bake(self:particleMatrix(r, fr))
      end
      Sim.step(l.sim)
      l.age = (l.age or 0) + 1
      if Sim.done(l.sim) or l.age > 2000 then table.remove(self.plive, i) end
    end
  end
  self.pf = now
end

-- the live particles over the 3D frame (screen quads, like the battles')
function P:drawParticles(w, h)
  if not (self.plive and self.plive[1]) then return end
  local MoveFx = require("oras.battle.MoveFx")
  local g = love.graphics
  local sc = self.scene
  local function proj(x, y, z) return sc:project(x, y, z, w, h) end
  local function ident(x, y, z) return x, y, z end
  g.push("all")
  g.setShader()
  g.setDepthMode()
  for _, l in ipairs(self.plive) do pcall(MoveFx.drawLive, g, l, ident, proj) end
  g.pop()
end

function P:done() return self.f >= self.frames end

-- the latest record of `op` for `slot` started by now (nil = none)
local function latest(self, op, slot, f)
  local best
  for _, r in ipairs(ops(self, op)) do
    if r.start <= f and (slot == nil or r.slot == slot) then best = r end
  end
  return best
end

local function alive(r, f) return r.start <= f and f <= math.max(r.finish, r.start) end

-- ------------------------------------------------------------ camera

function P:camera()
  local f = self.f
  local cur
  for _, r in ipairs(ops(self, 0x51)) do
    if alive(r, f) then cur = r end
  end
  cur = cur or latest(self, 0x51, nil, f)
  local cam = cur and self.cams[u32(cur.args, 0)]
  if not cam then return nil end
  -- whole frames: the game runs its demos at 30 fps and every pose
  -- (skeletal sets, Pokemon motions) steps per frame; a camera sampled in
  -- between made fast movers (Latios, the truck) jitter against it
  local t = math.floor(f) - cur.start
  local eye, rot, fovy, near, far = CgfxCam.sample(cam, t)
  local focus, up = CgfxCam.aim(eye, rot)
  return eye, focus, fovy, near, far, up
end

-- ------------------------------------------------------------ fades

-- 0x65 fade out (word 1 = 1: to white), 0x66 fade in from black, 0x67
-- fade in from white; the last one begun decides
function P:fade()
  local f = self.f
  local last
  for _, op in ipairs({ 0x65, 0x66, 0x67 }) do
    for _, r in ipairs(ops(self, op)) do
      if r.start <= f and (not last or r.start >= last.start) then last = r end
    end
  end
  if not last then return 0 end
  local t = math.max(0, math.min(1, (f - last.start) / math.max(1, last.finish - last.start)))
  if last.op == 0x65 then
    local white = u32(last.args, 1) == 1
    return t, white and { 1, 1, 1 } or { 0, 0, 0 }
  elseif last.op == 0x66 then
    return 1 - t, { 0, 0, 0 }
  else
    return 1 - t, { 1, 1, 1 }
  end
end

-- ------------------------------------------------------------ drawing

local function vec(r) return f32(r.args, 0), f32(r.args, 1), f32(r.args, 2) end

-- model slot -> its transform from 0x0A (position) / 0x0E (scale)
function P:placeOf(slot, f, group)
  local x, y, z, s1, s2, s3 = 0, 0, 0, 1, 1, 1
  local function pick(op)
    local best
    for _, r in ipairs(ops(self, op)) do
      if r.start <= f and r.slot == slot and (group == nil or r.group == group or r.group == 0) then best = r end
    end
    return best
  end
  local p = pick(0x0A)
  if p then x, y, z = vec(p) end
  local s = pick(0x0E)
  if s then s1, s2, s3 = vec(s) end
  local r = pick(0x0D)
  local rx, ry, rz = 0, 0, 0
  if r then rx, ry, rz = vec(r) end
  return x, y, z, s1, s2, s3, rx, ry, rz
end

-- 0x0D = rotation in DEGREES (demo 7's sky dome: 0, -15, 0); order Y, X, Z
-- is a guess (only Y seen so far)
function P:placeMatrix(slot, f, group)
  local x, y, z, s1, s2, s3, rx, ry, rz = self:placeOf(slot, f, group)
  local m = Mat4.translate(x, y, z)
  if ry ~= 0 then m = Mat4.mul(m, Mat4.rotateY(math.rad(ry))) end
  if rx ~= 0 then m = Mat4.mul(m, Mat4.rotateX(math.rad(rx))) end
  if rz ~= 0 then m = Mat4.mul(m, Mat4.rotateZ(math.rad(rz))) end
  return Mat4.mul(m, Mat4.scale(s1, s2, s3))
end

-- the model object alive on `slot` now (0x01), with its skeletal record
function P:modelOn(slot, f)
  local cur
  for _, r in ipairs(ops(self, 0x01)) do
    if r.slot == slot and alive(r, f) then cur = r end
  end
  return cur
end

function P:draw3D(w, h, clear)
  local sc = self.scene
  local eye, focus, fovy, near, far, up = self:camera()
  if not eye then
    if clear ~= false then love.graphics.clear(0, 0, 0, 1, true, 1) end
    return false
  end
  sc:begin(eye, focus, fovy, w, h, clear == nil and { 0, 0, 0, 1 } or clear, up, near, far)
  local f = self.f
  -- set models alive now
  local list = {}
  for _, r in ipairs(ops(self, 0x01)) do
    if alive(r, f) then
      local key = self.modelKeys[r]
      if key then
        local m = self:placeMatrix(r.slot, f)
        local sk = skelOf(self, r, f)
        local posed = sk and sc:posed(key, u32(sk.args, 0), self:animFrame(sk, f)) or nil
        list[#list + 1] = { key, m, posed, (f - r.start) / P.FPS }
      end
    end
  end
  for _, extra in ipairs(self.opts.extraModels or {}) do list[#list + 1] = extra end
  sc:models(list)
  -- Pokemon
  for _, op in ipairs({ 0x15, 0x16, 0x17 }) do
    for _, r in ipairs(ops(self, op)) do
      if alive(r, f) then self:drawMon(r, f) end
    end
  end
  -- field characters (0x02: an a/0/2/1 member -- the opening's Skitty, the
  -- player as Brendan (group 11) or May (group 12)) with their own
  -- skeletal animations, places and scales
  local female = self.host.playerFemale and true or false
  for _, r in ipairs(ops(self, 0x02)) do
    local fits = (r.group ~= 11 and r.group ~= 12) or ((r.group == 12) == female)
    if alive(r, f) and fits then
      local sk = skelOf(self, r, f)
      local m = self:placeMatrix(r.slot, f, r.group)
      if self.opts.playerAt and (r.group == 11 or r.group == 12) and not latest(self, 0x0A, r.slot, f) then
        local at = self.opts.playerAt
        m = Mat4.translate(at[1], at[2], at[3])
      end
      sc:characterPosed(u32(r.args, 0), sk and u32(sk.args, 0) or nil, m, sk and self:animFrame(sk, f) or f)
    end
  end
  -- the cast (0x3A) with its demo motion (0x3D, the latest for the slot in
  -- the record's group or group 0) and place (0x3F [x y z])
  for _, r in ipairs(ops(self, 0x3A)) do
    if alive(r, f) and self:castFits(r) then self:drawCast(r, f) end
  end
  self:drawParticles(w, h)
  return true
end

function P:drawCast(r, f)
  local a = self.trainers and self.trainers[u32(r.args, 1)]
  if not a then return end
  local function pick(op)
    local best
    for _, q in ipairs(ops(self, op)) do
      if q.slot == r.slot and q.start <= f and (q.group == r.group or q.group == 0) then best = q end
    end
    return best
  end
  local mo = pick(0x3D)
  local motion, t0 = 0, r.start
  if mo then motion, t0 = u32(mo.args, 0), mo.start end
  local x, y, z = 0, 0, 0
  local at = pick(0x3F)
  if at then x, y, z = vec(at) end
  local t = f - t0
  local n = a.motions[motion] and math.floor(tonumber(a.motions[motion].frames) or 1) or 1
  t = math.min(t, math.max(0, n - 1))
  self.scene:actor(a, Mat4.translate(x, y, z), motion, t)
end

function P:drawMon(r, f)
  local a = self.actors[u32(r.args, 0) .. "/" .. u32(r.args, 1)]
  if not a then return end
  local slot = r.slot
  -- hidden / shown (0x1E word 0)
  local vis = latest(self, 0x1E, slot, f)
  if vis and vis.start >= r.start and u32(vis.args, 0) == 0 then return end
  local x, y, z = 0, 0, 0
  local p = latest(self, 0x18, slot, f)
  if p and p.start >= r.start then x, y, z = vec(p) end
  -- riding a locator: the locator model's place (its path is a skeletal
  -- animation, not played yet)
  local ride = latest(self, 0x24, slot, f)
  local rideM
  if ride and ride.start >= r.start then
    local mslot = u32(ride.args, 0)
    local name = ride.args:sub(5, 16):gsub("%z.*$", "")
    local mr = self:modelOn(mslot, f)
    local sk = mr and skelOf(self, mr, f)
    local bw = mr and sk and self.scene:bone(self.modelKeys[mr], u32(sk.args, 0), self:animFrame(sk, f), name)
    if bw then rideM = Mat4.mul(self:placeMatrix(mslot, f), bw)
    else x, y, z = self:placeOf(mslot, f) end
  end
  local yaw = 0
  local ro = latest(self, 0x1B, slot, f)
  if ro and ro.start >= r.start then yaw = math.rad(f32(ro.args, 1)) end
  local s = 1
  local sr = latest(self, 0x1C, slot, f)
  if sr and sr.start >= r.start then s = f32(sr.args, 0) end
  -- motion: a battle motion (0x21) started after the Pokemon came in, else
  -- its demo motion, else idle
  local motion, t0 = 0, r.start
  local m21 = latest(self, 0x21, slot, f)
  local demo = u32(r.args, 4)
  if m21 and m21.start >= r.start then motion, t0 = u32(m21.args, 0), m21.start
  elseif demo > 0 and a.motions[P.DEMO_MOTION + demo] then motion = P.DEMO_MOTION + demo end
  local m = Mat4.mul(Mat4.translate(x, y, z), Mat4.mul(Mat4.rotateY(yaw), Mat4.scale(s, s, s)))
  if rideM then m = Mat4.mul(rideM, Mat4.mul(Mat4.rotateY(yaw), Mat4.scale(s, s, s))) end
  self.scene:actor(a, m, motion, f - t0)
end

-- the layouts alive now (group 0 or the region's), at the animation the
-- latest 0x5F names, over the top screen
function P:drawLayouts(w, h)
  local Text = require("oras.ui.Text")
  local ox, oy, s = Text.top(w, h)
  local f = self.f
  for _, r in ipairs(ops(self, 0x59)) do
    local lay = self.layouts[u32(r.args, 0)]
    if lay and alive(r, f) then
      local an = latest(self, 0x5F, r.slot, f)
      local anims
      if an then
        local idx = u32(an.args, 1)
        local name = lay.animNames and lay.animNames[idx + 1]
        local clan = name and lay:anim(name)
        if clan then
          local fr = f - an.start
          if clan.frames and clan.frames > 0 then
            if clan.loop and clan.loop ~= 0 then fr = fr % clan.frames else fr = math.min(fr, clan.frames) end
          end
          anims = { { clan, fr } }
        end
      end
      lay:draw(ox, oy, s, { anims = anims })
    end
  end
end

return P
