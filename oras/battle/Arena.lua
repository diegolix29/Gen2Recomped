-- ORAS BATTLE STAGES (GARC a/1/3/6): the stage a fight stands in.
--
-- What ORAS keeps there (worked out by the Terrarium mod in its
-- lib/ORASArenas.lua and lib/ORASEffectModels.lua; this is the port's own
-- code):
--   A member is a plain BCH or a "BG" pack (u16 magic, u16 count, count + 1
--   u32 offsets) whose first file is the BCH; its other files carry
--   material animations (texture 0 scroll / rotation, looping). Models:
--     btl_G_<env>     the stage (~32 m: kusa grass, mori forest, city ...)
--     btl_F_<env>     a far backdrop ring (15 outdoor stages)
--     btl_O_<env>_m   the round base a Pokemon stands on
--   Shot from -Z toward +Z: the player's side at -Z, the foe's at +Z, 430 cm
--   apart. Materials: tex0 x vertex colour (combiner stage 0) x a constant
--   colour (stage 1), blend from PICA reg 0x101 (ONE / ZERO opaque, additive,
--   else alpha), alpha test from reg 0x104. Rocks, walls and gates are one
--   mesh per bone modelled at the origin -- placed by their bind pose; the
--   bases' bone is scaled to nothing until their intro animation, so a mesh
--   the bind pose collapses keeps its stored positions.
--
--   local st = Arena.load(rom, "kusa")   -- { stage, backdrop, base }
--   piece = { meshes = { tex, blend, cutout, kc, wrapU, wrapV, v (x y z u v
--             r g b a), idx, anim, uvt, mat }, uv = { [mat] = anim }, images, top }

local GARC = require("oras.ctr.GARC")
local Bch = require("oras.ctr.Bch")
local H3d = require("oras.ctr.H3d")
local Pica = require("oras.ctr.Pica")

local R = {}
R.PATH = "a/1/3/6"
R.SIDE_Z = 215

local function u32(s, p)
  local a, b, c, d = s:byte(p, p + 3)
  return a + b * 256 + c * 65536 + d * 16777216
end

-- every BCH of a member, in pack order (a plain BCH is a pack of one)
function R.files(d)
  local out = {}
  if type(d) ~= "string" then return out end
  if d:sub(1, 2) == "BG" and #d >= 12 then
    local n = d:byte(3) + d:byte(4) * 256
    for k = 0, n - 1 do
      local a, b = u32(d, 5 + k * 4), u32(d, 9 + k * 4)
      local f = (b > a and b <= #d) and d:sub(a + 1, b) or ""
      out[#out + 1] = f:sub(1, 4) == "BCH\0" and f or false
    end
  elseif d:sub(1, 4) == "BCH\0" then
    out[1] = d
  end
  return out
end

-- PICA blend (reg 0x101): src rgb bits 16-19, dst rgb bits 20-23
local function blendOf(v)
  if not v then return "alpha" end
  local src, dst = math.floor(v / 0x10000) % 16, math.floor(v / 0x100000) % 16
  if dst == 1 then return "add" end
  if src == 1 and dst == 0 then return "opaque" end
  return "alpha"
end

-- the material's fragment registers: its params hold a (pointer, count) of
-- PICA commands inside the command section (scanned for)
local function fragmentRegs(d, h, paramsAt)
  if not paramsAt or paramsAt <= 0 then return {} end
  for off = 0, 0x1A0, 4 do
    local ptr, cnt = Bch.u32(d, paramsAt + off + 1), Bch.u32(d, paramsAt + off + 5)
    if ptr and cnt and cnt > 0 and cnt < 256 and ptr >= h.commands and ptr < h.commands + h.commandsLen then
      local ok, cmds = pcall(Pica.commands, Pica.words(d, ptr, cnt))
      if ok then
        local regs, found = {}, false
        for _, c in ipairs(cmds) do
          if c.reg >= 0x100 and c.reg <= 0x107 then regs[c.reg] = c.params[1]; found = true
          elseif c.reg >= 0xC0 and c.reg <= 0xFD then regs[c.reg] = c.params[1] end
        end
        if found then return regs end
      end
    end
  end
  return {}
end

-- the combiner's constant colour, when a stage multiplies by it (stage
-- bases 0xC0 0xC8 0xD0 0xD8 0xF0 0xF8: +0 sources, +2 ops, +3 const)
local TEV = { 0xC0, 0xC8, 0xD0, 0xD8, 0xF0, 0xF8 }
local function constColor(regs)
  for _, base in ipairs(TEV) do
    local src, cmb, col = regs[base], regs[base + 2], regs[base + 3]
    if src and cmb and col and cmb % 16 == 1 then
      for k = 0, 2 do
        if math.floor(src / 16 ^ k) % 16 == 14 then
          return { col % 256 / 255, math.floor(col / 256) % 256 / 255,
                   math.floor(col / 65536) % 256 / 255, math.floor(col / 16777216) % 256 / 255 }
        end
      end
    end
  end
  return nil
end

R.fragmentRegs, R.constColor, R.blendOf = fragmentRegs, constColor, blendOf

-- does the texture combiner read the vertex colour (source 0, "primary
-- colour") in any stage? nil when the registers were not found. Grass
-- (enc_grass) carries black vertex colours its material never reads.
function R.usesVertexColor(regs)
  if not regs or next(regs) == nil then return nil end
  local any = false
  for _, base in ipairs(TEV) do
    local src = regs[base]
    if src then
      any = true
      for k = 0, 2 do
        if math.floor(src / 16 ^ k) % 16 == 0 then return true end
      end
    end
  end
  if not any then return nil end
  return false
end

-- THE TEXTURE COMBINER (PICA TEV) of a material, from its fragment
-- registers: six stages at 0xC0 0xC8 0xD0 0xD8 0xF0 0xF8, each +0 sources
-- (rgb 3 x 4 bits, alpha 3 x 4 bits from bit 16), +1 operands (rgb 3 x 4
-- bits, alpha 3 x 3 bits from bit 12), +2 combine (rgb bits 0-3, alpha
-- 16-19), +3 constant colour (RGBA8), +4 scale (rgb bits 0-1, alpha 16-17;
-- x1 x2 x4); 0xE0 bits 8-11 / 12-15 = stage 0-3 writes the combiner buffer
-- (rgb / alpha), 0xFD the buffer's first colour. A stage the commands leave
-- out passes the previous one on. Sources: 0 vertex colour, 1 / 2 fragment
-- lighting (primary / secondary), 3-5 textures 0-2, 13 the buffer, 14 the
-- constant, 15 the previous stage. nil when the material has no stages.
function R.tev(regs)
  if not (regs and regs[0xC0]) then return nil end
  local function b(v, at, n) return math.floor(v / 2 ^ at) % 2 ^ n end
  local function rgba(c)
    return { b(c, 0, 8) / 255, b(c, 8, 8) / 255, b(c, 16, 8) / 255, b(c, 24, 8) / 255 }
  end
  local out = { stages = {} }
  for i, base in ipairs(TEV) do
    local src = regs[base] or 0x000F000F
    local opd = regs[base + 1] or 0
    local cmb = regs[base + 2] or 0
    local col = regs[base + 3] or 0
    local scl = regs[base + 4] or 0
    out.stages[i] = {
      srcRgb = { b(src, 0, 4), b(src, 4, 4), b(src, 8, 4) },
      srcA = { b(src, 16, 4), b(src, 20, 4), b(src, 24, 4) },
      opRgb = { b(opd, 0, 4), b(opd, 4, 4), b(opd, 8, 4) },
      opA = { b(opd, 12, 3), b(opd, 15, 3), b(opd, 18, 3) },
      cmbRgb = b(cmb, 0, 4), cmbA = b(cmb, 16, 4),
      const = rgba(col),
      scaleRgb = 2 ^ b(scl, 0, 2), scaleA = 2 ^ b(scl, 16, 2),
    }
  end
  local e0 = regs[0xE0] or 0
  out.bufRgb, out.bufA = {}, {}
  for i = 0, 3 do out.bufRgb[i + 1], out.bufA[i + 1] = b(e0, 8 + i, 1), b(e0, 12 + i, 1) end
  out.buffer = rgba(regs[0xFD] or 0)
  return out
end

-- does a combiner read texture unit 1 or 2 (sources 4 / 5)?
function R.tevUsesUnits(tev)
  if not tev then return false end
  for _, st in ipairs(tev.stages) do
    for k = 1, 3 do
      local a, c = st.srcRgb[k], st.srcA[k]
      if a == 4 or a == 5 or c == 4 or c == 5 then return true end
    end
  end
  return false
end

-- the looping texture animations in a pack's other files:
-- { [material] = { frames, x, y, r } } or nil
local function packUV(files)
  local mats, any = {}, false
  for k = 2, #files do
    local f = files[k]
    if f then
      local ok, anims = pcall(function()
        local h = Bch.header(f)
        return H3d.materialAnimations(Bch.relocate(f, h), h)
      end)
      for _, a in ipairs(ok and anims or {}) do
        for _, el in ipairs(a.elements) do
          local m = el.material
          if m and el.target == H3d.TARGET.texCoord0Trans and (el.x ~= nil or el.y ~= nil) then
            mats[m] = mats[m] or {}
            mats[m].x, mats[m].y = el.x, el.y
            mats[m].frames = math.max(mats[m].frames or 0, tonumber(a.frames) or 0)
            any = true
          elseif m and (el.target == H3d.TARGET.texCoord1Trans or el.target == H3d.TARGET.texCoord2Trans)
              and (el.x ~= nil or el.y ~= nil) then
            -- units 1 / 2 (the demos' masks sliding along a trail)
            mats[m] = mats[m] or {}
            local key = el.target == H3d.TARGET.texCoord1Trans and "u1" or "u2"
            mats[m][key] = { x = el.x, y = el.y }
            mats[m].frames = math.max(mats[m].frames or 0, tonumber(a.frames) or 0)
            any = true
          elseif m and el.target == H3d.TARGET.emission and el.rgba then
            -- the emission colour (the demo effects' fade in / out: the
            -- opening's splash columns and ripples, the speed-up lines)
            mats[m] = mats[m] or {}
            mats[m].em = el.rgba
            mats[m].frames = math.max(mats[m].frames or 0, tonumber(a.frames) or 0)
            any = true
          elseif m and el.target == H3d.TARGET.texCoord0Rot and el.v ~= nil then
            mats[m] = mats[m] or {}
            mats[m].r = el.v
            mats[m].frames = math.max(mats[m].frames or 0, tonumber(a.frames) or 0)
            any = true
          end
        end
      end
    end
  end
  return any and mats or nil
end

-- one stage BCH (+ its animation files) -> a piece; opts.tev = combiner
-- materials (units 1 / 2) for the demos' sets (battle stages keep the
-- single-texture path for now)
function R.piece(files, opts)
  local raw = files[1]
  local h, why = Bch.header(raw)
  if not h then return nil, why end
  local d = Bch.relocate(raw, h)
  local models = H3d.models(d, h)
  if not models[1] then return nil, "no model" end
  local textures = H3d.textures(d, h)
  local uvAnims = packUV(files)
  local images = {}
  local function texKey(name)
    if not name then return nil end
    if images[name] ~= nil then return images[name] and name or nil end
    local t = textures[name]
    images[name] = false
    if t and t.width > 0 and t.height > 0 then
      local ok, img = pcall(Pica.decodeTexture, d, t.address, t.width, t.height, t.format)
      if ok and img then images[name] = img end
    end
    return images[name] and name or nil
  end
  local out = { name = models[1].name, meshes = {}, images = images, uv = nil }
  local used = {}
  local top = -math.huge
  for _, model in ipairs(models) do
    local mats = {}
    for i, mt in ipairs(model.materials) do
      local regs = fragmentRegs(d, h, mt.paramsAt)
      local at = regs[0x104]
      local u = mt.uvTransform
      local tev = R.tev(regs)
      local multi = opts and opts.tev and R.tevUsesUnits(tev) or false
      local units = mt.units or {}
      local function unitUvt(k)
        local t = units[k] and units[k].uvTransform
        return t and { t.kind, t.sx, t.sy, t.rot, t.tx, t.ty } or nil
      end
      mats[i] = {
        tev = multi and tev or nil,
        tex1 = multi and texKey(mt.textures[2]) or nil, tex2 = multi and texKey(mt.textures[3]) or nil,
        wrap1 = units[2] and { units[2].wrapU, units[2].wrapV } or nil,
        wrap2 = units[3] and { units[3].wrapU, units[3].wrapV } or nil,
        uvt1 = multi and unitUvt(2) or nil, uvt2 = multi and unitUvt(3) or nil,
        tex = texKey(mt.textures[1]), blend = blendOf(regs[0x101]),
        cutout = at and at % 2 == 1 and (math.floor(at / 256) % 256) / 255 or nil,
        wrapU = mt.wrapU, wrapV = mt.wrapV, mat = mt.name,
        uvt = u and { u.kind, u.sx, u.sy, u.rot, u.tx, u.ty } or nil,
        kc = constColor(regs),
      }
    end
    for _, mesh in ipairs(model.meshes) do
      local mat = mats[mesh.materialIndex + 1]
      if mat and mat.tex and model.nodeVisible[mesh.nodeIndex] ~= false then
        local bind = H3d.bindPose(model, mesh)
        -- a mesh its bone collapses (the bases) keeps its stored positions
        local function span(get)
          local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
          for i = 1, #bind do
            local q = get(i)
            for a = 1, 3 do
              if q[a] < lo[a] then lo[a] = q[a] end
              if q[a] > hi[a] then hi[a] = q[a] end
            end
          end
          return math.max(hi[1] - lo[1], hi[2] - lo[2], hi[3] - lo[3], 0)
        end
        local useRaw = span(function(i) return bind[i].position end)
          < span(function(i) return mesh.vertices[i].position or bind[i].position end) * 1e-3
        -- an animated material keeps raw uvs (the shader applies the live
        -- matrix); others get the material's matrix and v flipped for LOVE
        local anim = uvAnims and mat.mat and mat.uvt and uvAnims[mat.mat] and true or nil
        if mat.tev then anim = true end
        if anim and uvAnims and uvAnims[mat.mat] then used[mat.mat] = uvAnims[mat.mat] end
        local t = (not anim) and mat.uvt and H3d.uvMatrix(mat.uvt[1], mat.uvt[2], mat.uvt[3], mat.uvt[4], mat.uvt[5], mat.uvt[6]) or nil
        local v, idx = {}, {}
        -- a combiner mesh's second uv set (raw: units 1 / 2 read it)
        local uv1 = (mat.tev and mesh.vertices[1] and mesh.vertices[1].uv1) and {} or nil
        for i, b in ipairs(bind) do
          local vx = mesh.vertices[i]
          if uv1 then local q = vx.uv1 or { 0, 0 }; uv1[#uv1 + 1], uv1[#uv1 + 2] = q[1] or 0, q[2] or 0 end
          local p = useRaw and vx.position or b.position
          local uv = vx.uv0 or { 0, 0 }
          uv = { uv[1] or 0, uv[2] or 0 }
          if t then uv = H3d.applyUV(t, uv) end
          v[#v + 1], v[#v + 2], v[#v + 3] = p[1], p[2], p[3]
          if anim then v[#v + 1], v[#v + 2] = uv[1], uv[2]
          else v[#v + 1], v[#v + 2] = uv[1], 1 - uv[2] end
          local c = vx.color or { 1, 1, 1, 1 }
          for k = 1, 4 do v[#v + 1] = math.max(0, math.min(1, c[k] or 1)) end
          if p[2] > top then top = p[2] end
        end
        for _, sm in ipairs(mesh.submeshes) do
          for _, ix in ipairs(sm.indices) do idx[#idx + 1] = ix + 1 end
        end
        if #idx >= 3 then
          out.meshes[#out.meshes + 1] = {
            tex = mat.tex, blend = mat.blend, cutout = mat.cutout, wrapU = mat.wrapU, wrapV = mat.wrapV,
            mat = mat.mat, kc = mat.kc, v = v, idx = idx, anim = anim,
            uvt = anim and (mat.uvt or { 0, 1, 1, 0, 0, 0 }) or nil,
            tev = mat.tev, tex1 = mat.tex1, tex2 = mat.tex2, wrap1 = mat.wrap1, wrap2 = mat.wrap2,
            uvt1 = mat.uvt1, uvt2 = mat.uvt2, uv1 = uv1,
            -- for skeletal animation (oras/demo): the source mesh, its model
            src = mesh, model = model, raw = useRaw or nil,
          }
        end
      end
    end
  end
  if #out.meshes == 0 then return nil, "no visible textured mesh" end
  if next(used) then out.uv = used end
  out.top = top > -math.huge and top or 0
  return out
end

-- model name -> member, scanned once per dump
local indexes = setmetatable({}, { __mode = "k" })
function R.index(rom)
  local st = indexes[rom]
  if st then return st end
  local g = assert(GARC.open(rom, R.PATH))
  st = { garc = g, byName = {} }
  for i = 0, g.count - 1 do
    local ok, d = pcall(g.member, g, i)
    local bch = ok and R.files(d)[1]
    if bch then
      local okH, h = pcall(Bch.header, bch)
      if okH and h then
        local okM, ms = pcall(H3d.models, Bch.relocate(bch, h), h)
        local name = okM and ms and ms[1] and ms[1].name
        if name then st.byName[name] = i end
      end
    end
  end
  indexes[rom] = st
  return st
end

-- { stage, backdrop, base } of environment `env`; missing pieces are nil
function R.load(rom, env)
  local st = R.index(rom)
  local out = {}
  for key, name in pairs({ stage = "btl_G_" .. env, backdrop = "btl_F_" .. env, base = "btl_O_" .. env .. "_m" }) do
    local i = st.byName[name]
    if i then
      local ok, p = pcall(function() return R.piece(R.files(st.garc:member(i))) end)
      if ok and p then out[key] = p end
    end
  end
  return out
end

return R
