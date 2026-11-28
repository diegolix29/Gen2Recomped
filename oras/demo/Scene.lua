-- ORAS CUTSCENE SCENES: the "ad" demos' 3D sets (GARC a/1/5/2), drawn for
-- the port's title screen and new-game intro (oras/demo/Boot.lua).
--
-- What a/1/5/2 holds (read from the dump, 2026-11-25): per demo, a run of
-- BCH files named ad<NN>_*: models with their own textures, each usually
-- preceded by its material animation (texture scroll); skeletal and
-- visibility animations; CGFX particle files; per Pokemon a material /
-- visibility / skeletal motion set (+ one GF data file) for the species'
-- battle model (a/0/0/8). The demos found so far:
--   ad00  the opening movie (rs_opening_A / B backdrops, Beautifly)
--   ad01  the title screen: r = Omega Ruby (Groudon pm0383, lava ground,
--         jewel), s = Alpha Sapphire (Kyogre pm0382, sea, jewel)
--   ad02  the title's battle (r / s backdrops 44 / 63 m)
--   ad10  the new-game intro: Birch's meadow (kusa_bg_c01-c03 cuts, moving
--         grass, trees), Tropius pm0357 (its locator and shadow: the
--         "this is what we call a Pokemon"), Taillow pm0276 flying, Lairon
--         pm0305, the PokeNav, the moving truck inside (ad10_truck_in:
--         boxes, shelf, the Azurill doll, doors + door light) and outside
--         (ad10_truck_out), white / black fades, flare
--   ad15  the truck driving into Littleroot (t101 textures, field scale)
--   ad20  the rival's room (boy / girl)
-- The demos' choreography (cuts, cameras, timing) is the game's native code,
-- not data: Boot.lua writes it; the sets, models and words are the game's.
-- Skeletal / visibility animations of the sets are not played yet (bind
-- pose); material scrolls are.
--
--   local sc = Scene.new(host)
--   sc:load("ad10_truck_in")            -- in a coroutine (yields)
--   sc:begin(eye, focus, fov, w, h)     -- shader + view for a frame
--   sc:model("ad10_truck_in", matrix)   -- every pass, see draw()
--   sc:character(member, matrix, slot, frame) ; sc:actor(a, matrix, slot, f)

local GARC = require("oras.ctr.GARC")
local Arena = require("oras.battle.Arena")
local Bch = require("oras.ctr.Bch")
local H3d = require("oras.ctr.H3d")

local S = {}
S.__index = S
S.PATH = "a/1/5/2"

-- model name -> its member in the cartridge (Omega Ruby Rev 2 and the
-- Alpha Sapphire dump have the same RomFS order); checked by name, a miss
-- scans the archive once
S.HINT = {
  ad01_r_title_effect_groundM = 79, ad01_r_title_effect_jewelM = 81,
  ad01_s_title_effect_jewelM = 95, ad01_s_title_effect_seaM = 97,
  ad02_r_title_battle_bg = 109, ad02_r_title_battle_cap_BG = 112, ad02_s_title_battle_bg = 131,
  ad10_BG_ugokukusa = 147, ad10_bg_ugokokusa_b = 151,
  ad10_kusa_bg_c01 = 163, ad10_kusa_bg_c02 = 164, ad10_kusa_bg_c03 = 165,
  ad10_pokenavi = 181, ad10_rs_effect_doorlightM = 188, ad10_rs_effect_doorlightM2 = 191,
  ad10_rs_effect_flareM = 196, ad10_tree_bg2 = 213, ad10_tree_bg_c02 = 216,
  ad10_truck_in = 222, ad10_truck_out = 223,
  ad15_rs_truck_BG = 229, ad15_rs_truck_TRUCK_DUMMY = 231, ad15_rs_truck_cloud_up = 233,
}

-- field characters in the demos: the field models are in field units, the
-- ad10 sets in cm (the PokeNav is 24 cm across, the truck's door 5 m): the
-- same 4.3 the Terrarium mod found between field and battle trainers
S.FIELD_TO_CM = 4.3

local function modelName(d)
  if type(d) ~= "string" or d:sub(1, 4) ~= "BCH\0" then return nil end
  local ok, name = pcall(function()
    local h = Bch.header(d)
    local ms = H3d.models(Bch.relocate(d, h), h)
    return ms[1] and ms[1].name
  end)
  return ok and name or nil
end

local index = setmetatable({}, { __mode = "k" })

-- name -> member (the hint when it holds that model, else a one-time scan)
function S.find(rom, name)
  local st = index[rom]
  if not st then
    st = { garc = assert(GARC.open(rom, S.PATH)), byName = nil }
    index[rom] = st
  end
  local hint = S.HINT[name]
  if hint and hint < st.garc.count then
    local ok, d = pcall(st.garc.member, st.garc, hint)
    if ok and modelName(d) == name then return hint, d, st.garc end
  end
  if not st.byName then
    st.byName = {}
    for i = 0, st.garc.count - 1 do
      local ok, d = pcall(st.garc.member, st.garc, i)
      local n = ok and modelName(d)
      if n and st.byName[n] == nil then st.byName[n] = i end
      if i % 40 == 0 and coroutine.running() then coroutine.yield() end
    end
  end
  local m = st.byName[name]
  if not m then return nil end
  return m, st.garc:member(m), st.garc
end

function S.new(host)
  local self = setmetatable({}, S)
  self.host = host
  self.rom = host.rom
  self.sets = {}          -- name -> draw list (BattleView.buildPiece) or false
  self.raw = {}           -- name -> Arena piece (bounds)
  self.t = 0
  return self
end

-- one set model and the material animation file before it (texture scroll)
function S:load(name)
  if self.sets[name] ~= nil then return self.sets[name] or nil end
  self.sets[name] = false
  local m, d, garc = S.find(self.rom, name)
  if not d then return nil end
  local files = { d }
  if m > 0 then
    local ok, prev = pcall(garc.member, garc, m - 1)
    if ok and type(prev) == "string" and prev:sub(1, 4) == "BCH\0" then files[2] = prev end
  end
  local ok, piece = pcall(Arena.piece, files, { tev = true })
  if not (ok and piece) then return nil end
  self.raw[name] = piece
  local okB, list = pcall(require("oras.battle.BattleView").buildPiece, piece)
  self.sets[name] = (okB and list) or false
  return self.sets[name] or nil
end

-- a set model by its a/1/5/2 member (the demo sequences name members),
-- with the material animation file `anim` (a member, or nil); key "m<n>"
function S:loadMember(member, anim)
  local key = "m" .. member .. (anim and ("|" .. anim) or "")
  if self.sets[key] ~= nil then return key, self.sets[key] or nil end
  self.sets[key] = false
  local st = index[self.rom]
  if not st then
    st = { garc = assert(GARC.open(self.rom, S.PATH)) }
    index[self.rom] = st
  end
  local ok, d = pcall(st.garc.member, st.garc, member)
  if not (ok and type(d) == "string" and d:sub(1, 4) == "BCH\0") then return key, nil end
  local files = { d }
  if anim then
    local okA, a = pcall(st.garc.member, st.garc, anim)
    if okA and type(a) == "string" and a:sub(1, 4) == "BCH\0" then files[2] = a end
  end
  return self:loadFiles(key, files)
end

-- a set from BCH files of any archive (the field's map objects, a/0/2/3)
-- under `key`; drawn with S:models like the a/1/5/2 sets
function S:loadFiles(key, files)
  if self.sets[key] then return key, self.sets[key] end
  self.sets[key] = false
  local okP, piece = pcall(Arena.piece, files, { tev = true })
  if not (okP and piece) then return key, nil end
  self.raw[key] = piece
  local okB, list = pcall(require("oras.battle.BattleView").buildPiece, piece)
  self.sets[key] = (okB and list) or false
  return key, self.sets[key] or nil
end

-- ------------------------------------------------------------ skeletal

-- the first skeletal animation of an a/1/5/2 member (cached)
function S:skeletal(member)
  self.anims = self.anims or {}
  local c = self.anims[member]
  if c ~= nil then return c or nil end
  self.anims[member] = false
  local d = self:member(member)
  if not (d and d:sub(1, 4) == "BCH\0") then return nil end
  local ok, list = pcall(function()
    local h = Bch.header(d)
    return H3d.skeletalAnimations(Bch.relocate(d, h), h)
  end)
  self.anims[member] = (ok and list and list[1]) or false
  return self.anims[member] or nil
end

local WRAP = { [0] = "clamp", [1] = "clampzero", [2] = "repeat", [3] = "mirroredrepeat" }
local function newImage(data, wu, wv)
  local ok, img = pcall(love.graphics.newImage, data)
  if not ok then return nil end
  img:setFilter("linear", "linear")
  pcall(img.setWrap, img, WRAP[wu] or "repeat", WRAP[wv] or "repeat")
  return img
end

local function copyVerts(v)
  local verts = {}
  for i = 0, #v / 9 - 1 do
    local o = i * 9
    verts[#verts + 1] = { v[o + 1], v[o + 2], v[o + 3], v[o + 4], v[o + 5], v[o + 6], v[o + 7], v[o + 8], v[o + 9] }
  end
  return verts
end

-- a set model posed by a skeletal animation at frame f: a draw list for
-- S:models (dynamic meshes, re-skinned when the frame changes)
function S:posed(key, animMember, f)
  local piece = self.raw[key]
  local anim = animMember and self:skeletal(animMember)
  if not (piece and anim) then return nil end
  self.dyn = self.dyn or {}
  local dk = key .. "@" .. animMember
  local dyn = self.dyn[dk]
  if dyn == nil then
    local View = require("oras.battle.BattleView")
    dyn = { items = View.buildPiece(piece, true) or {}, posers = {} }
    self.dyn[dk] = dyn
  end
  local fi = math.floor(f)
  if dyn.frame ~= fi then
    dyn.frame = fi
    local poses = {}
    for _, it in ipairs(dyn.items) do
      if it.src and it.model and not it.raw then
        local pose = poses[it.model]
        if pose == nil then
          dyn.posers[it.model] = dyn.posers[it.model] or H3d.skeletalPoser(it.model, anim)
          local ok, skin, world = pcall(dyn.posers[it.model], fi)
          pose = ok and { skin, world } or false
          poses[it.model] = pose
        end
        if pose then
          it.skin = it.skin or H3d.skinning(it.model, it.src)
          local verts = it.verts
          for i, rec in ipairs(it.skin) do
            local v = verts[i]
            if v then v[1], v[2], v[3] = H3d.skinPoint(rec, pose[1], pose[2]) end
          end
          it.mesh:setVertices(verts)
        end
      end
    end
  end
  return dyn.items
end

-- the model of a member (a locator model has no drawn mesh: read directly)
function S:modelOf(key)
  local piece = self.raw[key]
  local model = piece and piece.meshes[1] and piece.meshes[1].model
  if model then return model end
  self.models_ = self.models_ or {}
  if self.models_[key] ~= nil then return self.models_[key] or nil end
  self.models_[key] = false
  local m = tonumber(tostring(key):match("^m(%d+)"))
  local d = m and self:member(m)
  if d and d:sub(1, 4) == "BCH\0" then
    local ok, ms = pcall(function() local h = Bch.header(d); return H3d.models(Bch.relocate(d, h), h) end)
    self.models_[key] = ok and ms and ms[1] or false
  end
  return self.models_[key] or nil
end

-- the world matrix of bone `name` of a set model posed at frame f (a
-- locator a Pokemon rides), or nil
function S:bone(key, animMember, f, name)
  local anim = animMember and self:skeletal(animMember)
  local model = self:modelOf(key)
  if not (model and anim) then return nil end
  self.bonePosers = self.bonePosers or {}
  local pk = key .. "@" .. animMember
  self.bonePosers[pk] = self.bonePosers[pk] or H3d.skeletalPoser(model, anim)
  local ok, _, world = pcall(self.bonePosers[pk], math.floor(f))
  if not ok then return nil end
  for i, b in ipairs(model.bones) do
    if b.name == name then return world[i] end
  end
  return world[#world]
end

-- a field character (a/0/2/1 member) posed by a demo's skeletal animation
-- (an a/1/5/2 member), drawn with the field shader at matrix
function S:characterPosed(member, animMember, matrix, f)
  local Char = require("oras.gfx.Character")
  local anim = animMember and self:skeletal(animMember)
  if not anim then return self:character(member, matrix, 0, math.floor(f)) end
  local ok, c = pcall(Char.load, self.rom, member)
  if not (ok and c) then return end
  self.chars = self.chars or {}
  local ck = member .. "@" .. animMember
  local cd = self.chars[ck]
  if not cd then
    cd = { items = {}, poser = H3d.skeletalPoser(c.model, anim) }
    local View = require("oras.battle.BattleView")
    for _, ms in ipairs(c.meshes) do
      local data = c.textures[ms.tex]
      local verts = copyVerts(ms.v)
      local img = data and newImage(data, ms.wrapU, ms.wrapV)
      if img and #verts >= 3 then
        local okM, mesh = pcall(love.graphics.newMesh, View.FORMAT, verts, "triangles", "dynamic")
        if okM then
          pcall(mesh.setVertexMap, mesh, ms.idx)
          mesh:setTexture(img)
          cd.items[#cd.items + 1] = { mesh = mesh, verts = verts, skin = H3d.skinning(c.model, ms.src) }
        end
      end
    end
    self.chars[ck] = cd
  end
  local fi = math.floor(f)
  if cd.frame ~= fi then
    cd.frame = fi
    local okP, skin, world = pcall(cd.poser, fi)
    if okP then
      for _, it in ipairs(cd.items) do
        for i, rec in ipairs(it.skin) do
          local v = it.verts[i]
          if v then v[1], v[2], v[3] = H3d.skinPoint(rec, skin, world) end
        end
        it.mesh:setVertices(it.verts)
      end
    end
  end
  local g = love.graphics
  local sh = self.host:fieldShader()
  if not sh then return end
  g.setShader(sh)
  sh:send("vp", "row", self.vp)
  sh:send("model", "row", matrix)
  g.setDepthMode("lequal", true)
  g.setBlendMode("alpha", "alphamultiply")
  for _, it in ipairs(cd.items) do g.draw(it.mesh) end
  g.setShader()
end


-- raw bytes of an a/1/5/2 member
function S:member(member)
  local st = index[self.rom]
  if not st then
    st = { garc = assert(GARC.open(self.rom, S.PATH)) }
    index[self.rom] = st
  end
  local ok, d = pcall(st.garc.member, st.garc, member)
  return ok and d or nil
end

-- the set model's vertex bounds { lo = {x,y,z}, hi = {x,y,z} } (cameras)
function S:bounds(name)
  local p = self.raw[name]
  if not p then return nil end
  if p.bounds then return p.bounds end
  local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
  for _, ms in ipairs(p.meshes) do
    for i = 0, #ms.v / 9 - 1 do
      for a = 1, 3 do
        local x = ms.v[i * 9 + a]
        if x < lo[a] then lo[a] = x end
        if x > hi[a] then hi[a] = x end
      end
    end
  end
  p.bounds = { lo = lo, hi = hi }
  return p.bounds
end

function S:center(name)
  local b = self:bounds(name)
  if not b then return { 0, 0, 0 } end
  return { (b.lo[1] + b.hi[1]) / 2, (b.lo[2] + b.hi[2]) / 2, (b.lo[3] + b.hi[3]) / 2 }
end

-- ------------------------------------------------------------ drawing

local function Mat4() return require("oras.gfx.Mat4") end

-- the frame's view: clear, projection, the stage shader
function S:begin(eye, focus, fov, w, h, clear, up, near, far)
  local g = love.graphics
  local View = require("oras.battle.BattleView")
  if self.shader == nil then
    local ok, sh = pcall(g.newShader, View.SHADER)
    self.shader = ok and sh or false
    if not ok then error("cutscene shader: " .. tostring(sh), 0) end
  end
  local M = Mat4()
  local proj = M.mul(M.scale(1, -1, 1), M.perspective(fov or math.rad(30), w / h, near or 5, far or 60000))
  self.vp = M.mul(proj, M.lookAt(eye, focus, up or { 0, 1, 0 }))
  -- clear = false: an overlay layer (depth only)
  if clear == false then
    g.clear(false, false, true)
  else
    local c = clear or { 0.55, 0.75, 0.95, 1 }
    g.clear(c[1], c[2], c[3], c[4] or 1, true, 1)
  end
  g.setMeshCullMode("none")
  g.setColor(1, 1, 1, 1)
  self.drawn = {}
end

-- draw into a view someone else set up (the field's 3D pass: the truck at
-- Littleroot, oras/field/Truck.lua): the stage shader, no clear
function S:useView(vp)
  local g = love.graphics
  if self.shader == nil then
    local ok, sh = pcall(g.newShader, require("oras.battle.BattleView").SHADER)
    self.shader = ok and sh or false
  end
  self.vp = vp
end

-- set models in three passes (opaque, blended, additive), like the battle
-- stage: list = { { name, matrix }, ... }
function S:models(list)
  local g = love.graphics
  local View = require("oras.battle.BattleView")
  local sh = self.shader
  if not sh then return end
  g.setShader(sh)
  sh:send("vp", "row", self.vp)
  View.EMISSION = true
  for pass = 1, 3 do
    g.setDepthMode("lequal", pass == 1)
    for _, it in ipairs(list) do
      -- { key, matrix [, posed draw list] [, animation time] }
      local dl = it[3] or self.sets[it[1]]
      if dl then View.drawPiece(sh, dl, it[2] or Mat4().translate(0, 0, 0), pass, it[4] or self.t) end
    end
  end
  View.EMISSION = false
  g.setDepthMode("lequal", true)
  g.setBlendMode("alpha", "alphamultiply")
  g.setShader()
end

-- a field character (oras/gfx/Character.lua member) through the runtime's
-- field meshes and shader: matrix places it (scale included)
function S:character(member, matrix, slot, frame)
  local host = self.host
  local g = love.graphics
  local sh = host:fieldShader()
  if not sh then return end
  g.setShader(sh)
  sh:send("vp", "row", self.vp)
  g.setDepthMode("lequal", true)
  host.shader = sh
  host:_drawCharacter(member, matrix, nil, slot, frame)
  g.setShader()
end

-- a battle Pokemon (oras/battle/Actor.lua) playing motion `slot` frame f at
-- matrix (its battle model is in real cm)
function S:actor(a, matrix, slot, f)
  if not a then return end
  local g = love.graphics
  local View = require("oras.battle.BattleView")
  local Actor = require("oras.battle.Actor")
  local sh = self.shader
  g.setShader(sh)
  sh:send("vp", "row", self.vp)
  View.actorMeshes(nil, a)
  if a.motions[slot] == nil then slot = Actor.IDLE end
  View.poseActor(nil, a, slot, f)
  sh:send("model", "row", matrix)
  sh:send("kc", { 1, 1, 1, 1 })
  sh:send("useTev", 0)
  sh:send("uvA", { 1, 0, 0, 1 })
  sh:send("uvB", { 0, 0 })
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
  g.setShader()
end

-- world point -> canvas pixel (labels over the 3D), nil behind the eye
function S:project(x, y, z, w, h)
  local m = self.vp
  if not m then return nil end
  local cw = m[13] * x + m[14] * y + m[15] * z + m[16]
  if cw < 1 then return nil end
  local cx = m[1] * x + m[2] * y + m[3] * z + m[4]
  local cy = m[5] * x + m[6] * y + m[7] * z + m[8]
  return (cx / cw * 0.5 + 0.5) * w, (cy / cw * 0.5 + 0.5) * h
end

return S
