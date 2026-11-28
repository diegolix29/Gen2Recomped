-- ORAS LAYOUTS: draws the game's own 2D UI screens -- the BCLYT layouts and
-- BCLIM images of the UI packs (oras/ctr/Darc.lua, Clyt.lua, Clim.lua) --
-- the way the NintendoWare CTR layout runtime does, in LOVE:
--
--   * panes form a tree; a pane's translate is relative to its parent's,
--     then rotate (z) and scale; its rectangle sits on the translate point
--     by its origin (left / center / right, top / center / bottom); layout
--     space is y-up with (0, 0) at the screen centre (lyt1 drawFromCenter)
--   * hidden panes hide their children; alpha multiplies down the tree from
--     a parent flagged "influenced alpha"
--   * pictures: 4 vertex colours x texture 0 (UV set 1 through texture
--     matrix 1), wrap / clamp from the material
--   * windows: content inside, frames around it -- 1 frame = the top-left
--     corner mirrored to the other three corners, each corner quad stretched
--     along one side by clamping its edge texel ("around" windows); 4 frames
--     = own texture per corner, same stretch; 8 frames = 4 corners + 4 edges
--   * text boxes: the game font (oras/text/Cfnt.lua via oras/ui/Text.lua);
--     the layout's own strings are placeholders, so a text pane draws only
--     when the caller gives it text (opts.text[pane]), or its own text with
--     opts.ownText
--
--   local lay = Layout.load(rom, "a/0/9/4", 0, "message_win")
--   lay:draw(x, y, scale, { text = { ["28"] = "Hello" }, visible = { d = true } })
--   lay:rect("pane") -> x0, y0, x1, y1 from the last draw (touch)
--
-- opts: text[pane] = string, visible[pane] = bool, alpha[pane], colour[pane]
-- (text), size[pane] = {w, h}, pos[pane] = {tx, ty} (its own translate),
-- at[pane] = {x, y} (its top-left on the layout canvas, y down -- how game
-- code places windows and rows), scale[pane] = {sx, sy} (bars the game
-- scales by code), picture[pane] = Image, ownText,
-- anims = { {lay:anim("menu_bar_menu_open"), frame}, ... } (BCLAN poses,
-- applied in order; the per-pane opts above win over them)
--
-- BCLAN: pane SRT / size (CLPA), visibility (CLVI), vertex colours and
-- pane alpha (CLVC) are applied; materials with real TEV stages also get
-- their texture SRT (CLTS) and colours (CLMC) through Layout:tevQuad (the
-- title logo). Texture patterns are not yet; blends: alpha and additive.
--
-- Rectangles (lay:rect, lay:hit) and opts.at are in the CALLER's space,
-- the coordinates `draw` was called in (e.g. the 256 x 192 bottom screen),
-- whatever transform the caller sits under (SecondScreen's translate and
-- scale in window modes, its canvas in DEVICE mode).

local Darc = require("oras.ctr.Darc")
local Clyt = require("oras.ctr.Clyt")
local Clim = require("oras.ctr.Clim")
local Clan = require("oras.ctr.Clan")
local Text = require("oras.ui.Text")

local Layout = {}
Layout.__index = Layout

-- layout v = 0 is the image's top row as Clim decodes it
Layout.FLIP_V = false
-- materials with real combiner stages (the title logo's colour, shine and
-- flash layers) go through Layout:tevQuad; false = the old one-texture quad
Layout.TEV = true

local WRAP = { [0] = "clamp", "repeat", "mirroredrepeat" }

-- `shared` = { {path, member}, ... }: packs the layout's images may live in
-- when its own pack has none of them (the game keeps a screen's images in
-- another member -- a/0/1/9 0 for the name entry -- and the message windows
-- in the common a/0/9/4 0)
function Layout.load(rom, path, member, name, shared)
  local pack, err = Darc.load(rom, path, member or 0)
  if not pack then return nil, err end
  local bytes = pack.files[name .. ".bclyt"] or pack.files[name]
  if not bytes then return nil, "no layout " .. tostring(name) .. " in " .. path end
  local lyt, err2 = Clyt.parse(bytes)
  if not lyt then return nil, err2 end
  local others = {}
  for _, sp in ipairs(shared or {}) do
    local ok, o = pcall(Darc.load, rom, sp[1], sp[2] or 0)
    if ok and o then others[#others + 1] = o end
  end
  return setmetatable({ pack = pack, lyt = lyt, name = name, images = {}, rects = {}, shared = others }, Layout)
end

-- a layout from an already opened darc pack (Darc.parse of an inflated
-- part: the new-game intro's navi_screen lives in GARC a/2/6/9's "IG" pack)
function Layout.fromPack(pack, name, shared)
  local bytes = pack and (pack.files[name .. ".bclyt"] or pack.files[name])
  if not bytes then return nil, "no layout " .. tostring(name) end
  local lyt, err = Clyt.parse(bytes)
  if not lyt then return nil, err end
  return setmetatable({ pack = pack, lyt = lyt, name = name, images = {}, rects = {}, shared = shared or {} }, Layout)
end

-- a BCLAN of the layout's pack by name ("menu_bar_menu_open"), parsed once
function Layout:anim(name)
  local pack = self.pack
  pack.anims = pack.anims or {}
  local hit = pack.anims[name]
  if hit ~= nil then return hit or nil end
  local bytes = pack.files[name .. ".bclan"] or pack.files[name]
  local ok, an = false, nil
  if bytes then ok, an = pcall(Clan.parse, bytes) end
  pack.anims[name] = (ok and an) or false
  return (ok and an) or nil
end

-- a pane's posed values from opts.anims: { tx, ty, rz, sx, sy, w, h, vis,
-- alpha, colours = { [corner] = { r, g, b, a } } } or nil
local CLPA = { [0] = "tx", "ty", "tz", "rx", "ry", "rz", "sx", "sy", "w", "h" }
local function posed(opts, name)
  local list = opts.anims
  if not list then return nil end
  local out
  for _, a in ipairs(list) do
    local an, frame = a[1], a[2] or 0
    local e = an and an.panes[name]
    if e then
      out = out or {}
      for _, cv in pairs(e.CLPA or {}) do
        local k = CLPA[cv.target]
        if k then out[k] = Clan.sample(cv, frame) end
      end
      for _, cv in pairs(e.CLVI or {}) do out.vis = (Clan.sample(cv, frame) or 1) ~= 0 end
      for _, cv in pairs(e.CLVC or {}) do
        local v = Clan.sample(cv, frame)
        if v then
          if cv.target == 16 then
            out.alpha = v / 255
          elseif cv.target < 16 then
            out.colours = out.colours or {}
            local corner, ch = math.floor(cv.target / 4) + 1, cv.target % 4 + 1
            out.colours[corner] = out.colours[corner] or {}
            out.colours[corner][ch] = v / 255
          end
        end
      end
    end
  end
  return out
end

-- a material's animated buffer colour (CLMC targets 0-3: the combiner
-- buffer colour; 4-27 the six constant colours, not drawn) from opts.anims
local function posedBuffer(opts, matName)
  local list = opts.anims
  if not (list and matName) then return nil end
  local out
  for _, a in ipairs(list) do
    local an, frame = a[1], a[2] or 0
    local e = an and an.materials and an.materials[matName]
    if e and e.CLMC then
      for _, cv in pairs(e.CLMC) do
        if cv.target <= 3 and (cv.index or 0) == 0 then
          out = out or { 0, 0, 0, 0 }
          out[cv.target + 1] = (Clan.sample(cv, frame) or 0) / 255
        end
      end
    end
  end
  return out
end

local addShader
local function bufferShader()
  if addShader == nil then
    local ok, sh = pcall(love.graphics.newShader, [[
      uniform vec3 buf;
      vec4 effect(vec4 color, Image tex, vec2 uv, vec2 sc) {
        vec4 t = Texel(tex, uv);
        return vec4(buf, t.a * color.a);
      }
    ]])
    addShader = ok and sh or false
  end
  return addShader or nil
end

-- the pack's image by file name, decoded once (shared by every layout of
-- the pack)
function Layout.packImage(pack, file)
  pack.decoded = pack.decoded or {}
  local hit = pack.decoded[file]
  if hit ~= nil then return hit or nil end
  local bytes = pack.files[file]
  local ok, info = false, nil
  if bytes then ok, info = pcall(Clim.decode, bytes) end
  pack.decoded[file] = (ok and info) or false
  return (ok and info) or nil
end

function Layout:texture(index)
  local file = self.lyt.textures[index]
  if not file then return nil end
  if self.pack.files[file] then return Layout.packImage(self.pack, file) end
  for _, o in ipairs(self.shared or {}) do
    if o.files[file] then return Layout.packImage(o, file) end
  end
  return nil
end

-- texture of a material (map 1) + its UV transform
function Layout:materialTexture(mi)
  local mt = self.lyt.materials[mi]
  if not mt then return nil end
  local map = mt.maps[1]
  if not map then return nil, mt end
  local tex = self:texture(map.texture)
  if tex then tex.image:setWrap(WRAP[map.wrapS] or "clamp", WRAP[map.wrapT] or "clamp") end
  return tex, mt
end

local function uvXform(mt, u, v)
  local m = mt and mt.matrices[1]
  if m then
    -- NW4C texture SRT: scale and rotate about the texture's centre, then
    -- translate. Mirrored halves are a child pane with scale -1 (title_upper
    -- bars 1q/2w, plate background 3g/3k): about 0 that gave u = -u,
    -- clamped to the edge column -- every right half smeared (2026-11-27)
    local cu, cv = (u - 0.5) * m.sx, (v - 0.5) * m.sy
    if m.rotate ~= 0 then
      local r = math.rad(m.rotate)
      cu, cv = cu * math.cos(r) - cv * math.sin(r), cu * math.sin(r) + cv * math.cos(r)
    end
    u, v = cu + 0.5 + m.tx, cv + 0.5 + m.ty
  end
  if Layout.FLIP_V then v = 1 - v end
  return u, v
end

-- one textured quad in y-up pane space: corners TL TR BL BR as {x, y},
-- uvs {u, v} each, colours RGBA each
local quadMesh
local function quad(image, mt, pts, uvs, cols, alpha)
  quadMesh = quadMesh or love.graphics.newMesh(4, "strip", "stream")
  for i = 1, 4 do
    local c = cols and cols[i] or { 1, 1, 1, 1 }
    local u, v = uvXform(mt, uvs[i][1], uvs[i][2])
    quadMesh:setVertex(i, pts[i][1], pts[i][2], u, v, c[1], c[2], c[3], (c[4] or 1) * alpha)
  end
  quadMesh:setTexture(image)
  -- the material's blend (Clyt: op, src, dst, logic; NW4C factors 0 zero,
  -- 1 one, 4 src alpha, 5 1 - src alpha): dst ONE = additive -- the title
  -- logo's glow layers (logo_eff03, title_logo_r02 / r04-r06: 1,4,1,0)
  -- drew as plain alpha sheets and washed the logo out white
  local bl = mt and mt.blend
  if bl and bl[3] == 1 then
    local bm, am = love.graphics.getBlendMode()
    love.graphics.setBlendMode("add", "alphamultiply")
    love.graphics.draw(quadMesh)
    love.graphics.setBlendMode(bm, am)
    return
  end
  love.graphics.draw(quadMesh)
end

-- ------------------------------------------------------------ combiner
--
-- A material's TEV stages (Clyt mt.tev, 12 bytes each), the NW4C CTR
-- layout encoding as read from the title logo (a/1/5/2 #1127, 2026-11-27):
--   bytes 0-3 colour, 4-7 alpha: byte 0 = src0 | src1 << 4, byte 1 = src2 |
--   op0 << 4, byte 2 = op1 | op2 << 4, byte 3 = combine mode; byte 8 = rgb
--   scale | alpha scale << 4 (1 = x1, 2 = x2, 4 = x4).
--   sources: 0-2 texture maps 1-3, 3 (map 4: white), 4 the stage's constant
--   colour (const[stage]: 3w stage 1 adds const[1] = black, 3z masks its
--   shine with const[1].a = 0.78), 5 primary (vertex colour x pane alpha),
--   6 previous stage, 7 the buffer colour (animated by CLMC 0-3)
--   operands rgb 0 rgb, 1 1-rgb, 2 a, 3 1-a, 4 r, 5 1-r, 6 g, 7 1-g, 8 b,
--   9 1-b; alpha 0 a, 1 1-a, 2 r, 3 1-r, 4 g, 5 1-g, 6 b, 7 1-b
--   modes (PICA order) 0 replace, 1 modulate, 2 add, 3 add signed, 4
--   interpolate (s0 * s2 + s1 * (1 - s2)), 5 subtract, 6/7 dot3, 8 s0 * s1 +
--   s2, 9 (s0 + s1) * s2
-- The constant colour per stage, the operand nibbles and the scale byte are
-- inferred from the logo's own materials (3s/3u/3w/3z/4g/4i), not from a
-- spec. A material with a single plain stage (texture or vertex colour,
-- modulated) keeps the old one-texture quad.

local function nib(b, hi) return hi and math.floor(b / 16) or b % 16 end

-- the parsed stages of a material, or nil when the plain quad is the same
function Layout.tevOf(mt)
  if not (mt and mt.tev and mt.tev[1]) then return nil end
  if mt.tevParsed ~= nil then return mt.tevParsed or nil end
  local stages, plain = {}, #mt.tev == 1
  for i, s in ipairs(mt.tev) do
    local b = { s:byte(1, 12) }
    local function chan(o)
      return { src = { nib(b[o], false), nib(b[o], true), nib(b[o + 1], false) },
               op = { nib(b[o + 1], true), nib(b[o + 2], false), nib(b[o + 2], true) },
               mode = b[o + 3] }
    end
    local st = { rgb = chan(1), a = chan(5), scaleRgb = nib(b[9], false), scaleA = nib(b[9], true) }
    for _, c in ipairs({ st.rgb, st.a }) do
      if c.mode > 1 or (c.src[1] ~= 0 and c.src[1] ~= 5) then plain = false end
      if c.mode == 1 and not ((c.src[1] == 0 or c.src[1] == 5) and (c.src[2] == 0 or c.src[2] == 5)) then plain = false end
      if c.op[1] ~= 0 or c.op[2] ~= 0 then plain = false end
    end
    if st.scaleRgb > 1 or st.scaleA > 1 then plain = false end
    stages[i] = st
  end
  mt.tevParsed = (not plain) and stages or false
  return mt.tevParsed or nil
end

local tevShader
local function getTevShader()
  if tevShader == nil then
    local ok, sh = pcall(love.graphics.newShader, [[
      varying vec2 vUV1;
      varying vec2 vUV2;
      #ifdef VERTEX
      attribute vec2 UV1;
      attribute vec2 UV2;
      vec4 position(mat4 t, vec4 p) { vUV1 = UV1; vUV2 = UV2; return t * p; }
      #endif
      #ifdef PIXEL
      uniform Image tex1;
      uniform Image tex2;
      uniform float nStage;
      uniform float tSrc[36];
      uniform float tOp[36];
      uniform float tMode[12];
      uniform float tScale[12];
      uniform vec4 tConst[6];
      uniform vec4 tBuf;
      vec4 src(int s, vec4 t0, vec4 t1, vec4 t2, vec4 k, vec4 vc, vec4 prev) {
        if (s == 0) return t0;
        if (s == 1) return t1;
        if (s == 2) return t2;
        if (s == 3) return vec4(1.0);
        if (s == 4) return k;
        if (s == 5) return vc;
        if (s == 7) return tBuf;
        return prev;
      }
      vec3 opC(int o, vec4 c) {
        if (o == 1) return 1.0 - c.rgb;
        if (o == 2) return vec3(c.a);
        if (o == 3) return vec3(1.0 - c.a);
        if (o == 4) return vec3(c.r);
        if (o == 5) return vec3(1.0 - c.r);
        if (o == 6) return vec3(c.g);
        if (o == 7) return vec3(1.0 - c.g);
        if (o == 8) return vec3(c.b);
        if (o == 9) return vec3(1.0 - c.b);
        return c.rgb;
      }
      float opA(int o, vec4 c) {
        if (o == 1) return 1.0 - c.a;
        if (o == 2) return c.r;
        if (o == 3) return 1.0 - c.r;
        if (o == 4) return c.g;
        if (o == 5) return 1.0 - c.g;
        if (o == 6) return c.b;
        if (o == 7) return 1.0 - c.b;
        return c.a;
      }
      vec3 cmb3(int m, vec3 a, vec3 b, vec3 c) {
        if (m == 1) return a * b;
        if (m == 2) return a + b;
        if (m == 3) return a + b - 0.5;
        if (m == 4) return a * c + b * (1.0 - c);
        if (m == 5) return a - b;
        if (m == 6 || m == 7) return vec3(4.0 * dot(a - 0.5, b - 0.5));
        if (m == 8) return a * b + c;
        if (m == 9) return (a + b) * c;
        return a;
      }
      float cmb1(int m, float a, float b, float c) {
        if (m == 1) return a * b;
        if (m == 2) return a + b;
        if (m == 3) return a + b - 0.5;
        if (m == 4) return a * c + b * (1.0 - c);
        if (m == 5) return a - b;
        if (m == 8) return a * b + c;
        if (m == 9) return (a + b) * c;
        return a;
      }
      vec4 effect(vec4 color, Image tex, vec2 uv, vec2 sc) {
        vec4 t0 = Texel(tex, uv);
        vec4 t1 = Texel(tex1, vUV1);
        vec4 t2 = Texel(tex2, vUV2);
        vec4 prev = color;
        for (int i = 0; i < 6; i++) {
          if (float(i) >= nStage) break;
          vec4 k = tConst[i];
          vec4 c0 = src(int(tSrc[i * 6 + 0] + 0.5), t0, t1, t2, k, color, prev);
          vec4 c1 = src(int(tSrc[i * 6 + 1] + 0.5), t0, t1, t2, k, color, prev);
          vec4 c2 = src(int(tSrc[i * 6 + 2] + 0.5), t0, t1, t2, k, color, prev);
          vec4 a0 = src(int(tSrc[i * 6 + 3] + 0.5), t0, t1, t2, k, color, prev);
          vec4 a1 = src(int(tSrc[i * 6 + 4] + 0.5), t0, t1, t2, k, color, prev);
          vec4 a2 = src(int(tSrc[i * 6 + 5] + 0.5), t0, t1, t2, k, color, prev);
          vec3 rgb = cmb3(int(tMode[i * 2] + 0.5), opC(int(tOp[i * 6 + 0] + 0.5), c0),
            opC(int(tOp[i * 6 + 1] + 0.5), c1), opC(int(tOp[i * 6 + 2] + 0.5), c2));
          float al = cmb1(int(tMode[i * 2 + 1] + 0.5), opA(int(tOp[i * 6 + 3] + 0.5), a0),
            opA(int(tOp[i * 6 + 4] + 0.5), a1), opA(int(tOp[i * 6 + 5] + 0.5), a2));
          prev = clamp(vec4(rgb * tScale[i * 2], al * tScale[i * 2 + 1]), 0.0, 1.0);
        }
        return prev;
      }
      #endif
    ]])
    tevShader = ok and sh or false
    if not ok then Layout.tevError = tostring(sh) end
  end
  return tevShader or nil
end

local WHITE_IMG
local function whiteImg()
  if not WHITE_IMG then
    local d = love.image.newImageData(1, 1)
    d:setPixel(0, 0, 1, 1, 1, 1)
    WHITE_IMG = love.graphics.newImage(d)
  end
  return WHITE_IMG
end

-- a texture matrix's SRT (posed by CLTS) on one uv, about the centre (see uvXform)
local function srt(m, u, v)
  if not m then return u, v end
  local cu, cv = (u - 0.5) * (m.sx or 1), (v - 0.5) * (m.sy or 1)
  if (m.rotate or 0) ~= 0 then
    local r = math.rad(m.rotate)
    cu, cv = cu * math.cos(r) - cv * math.sin(r), cu * math.sin(r) + cv * math.cos(r)
  end
  return cu + 0.5 + (m.tx or 0), cv + 0.5 + (m.ty or 0)
end

-- the material's animated values from opts.anims: texture SRT (CLTS
-- targets 0 tx, 1 ty, 2 rotate, 3 sx, 4 sy per matrix index), constant
-- colours (CLMC 4-27) and the buffer colour (CLMC 0-3)
local CLTS = { [0] = "tx", "ty", "rotate", "sx", "sy" }
local function posedMaterial(opts, mt)
  local list = opts.anims
  if not (list and mt.name) then return nil end
  local out
  for _, a in ipairs(list) do
    local an, frame = a[1], a[2] or 0
    local e = an and an.materials and an.materials[mt.name]
    if e then
      out = out or { mats = {}, const = {} }
      for _, cv in pairs(e.CLTS or {}) do
        local k = CLTS[cv.target]
        local v = k and Clan.sample(cv, frame)
        if v then
          local i = (cv.index or 0) + 1
          out.mats[i] = out.mats[i] or {}
          out.mats[i][k] = v
        end
      end
      for _, cv in pairs(e.CLMC or {}) do
        local v = Clan.sample(cv, frame)
        if v then
          if cv.target <= 3 then
            out.buf = out.buf or { mt.buffer[1], mt.buffer[2], mt.buffer[3], mt.buffer[4] }
            out.buf[cv.target + 1] = v / 255
          elseif cv.target <= 27 then
            local ci, ch = math.floor((cv.target - 4) / 4), (cv.target - 4) % 4 + 1
            local base = mt.const[ci] or { 1, 1, 1, 1 }
            out.const[ci] = out.const[ci] or { base[1], base[2], base[3], base[4] }
            out.const[ci][ch] = v / 255
          end
        end
      end
    end
  end
  return out
end

local function matrixOf(mt, pose, k)
  local m = mt.matrices[k]
  local o = pose and pose.mats[k]
  if not o then return m end
  m = m or { tx = 0, ty = 0, rotate = 0, sx = 1, sy = 1 }
  return { tx = o.tx or m.tx, ty = o.ty or m.ty, rotate = o.rotate or m.rotate, sx = o.sx or m.sx, sy = o.sy or m.sy }
end

local TEV_FORMAT = {
  { "VertexPosition", "float", 2 }, { "VertexTexCoord", "float", 2 }, { "VertexColor", "float", 4 },
  { "UV1", "float", 2 }, { "UV2", "float", 2 },
}
local tevMesh

-- a picture through its material's combiner: pts / cols as quad(); uvsets =
-- the pane's uv sets (each 4 corners); every map k reads the uv set its
-- texcoord generator names through texture matrix k
function Layout:tevQuad(mt, stages, pts, uvsets, cols, alpha, opts)
  local sh = getTevShader()
  if not sh then return false end
  local g = love.graphics
  local pose = posedMaterial(opts, mt)
  local imgs = {}
  for k = 1, 3 do
    local map = mt.maps[k]
    local t = map and self:texture(map.texture)
    if t then
      t.image:setWrap(WRAP[map.wrapS] or "clamp", WRAP[map.wrapT] or "clamp")
      imgs[k] = t.image
    end
  end
  if mt.maps[1] and not imgs[1] then return false end
  local function setOf(k)
    local gen = mt.gens[k]
    local s = gen and gen[2] or (k - 1)
    if s > 2 then s = 0 end
    return uvsets[s + 1] or uvsets[1] or { { 0, 0 }, { 1, 0 }, { 0, 1 }, { 1, 1 } }
  end
  local verts = {}
  for i = 1, 4 do
    local c = cols and cols[i] or { 1, 1, 1, 1 }
    local v = { pts[i][1], pts[i][2] }
    for k = 1, 3 do
      local uv = setOf(k)[i] or { 0, 0 }
      local u, w = srt(matrixOf(mt, pose, k), uv[1], uv[2])
      if Layout.FLIP_V then w = 1 - w end
      if k == 1 then v[3], v[4] = u, w
      else v[#v + 1], v[#v + 2] = u, w end
      if k == 1 then v[5], v[6], v[7], v[8] = c[1], c[2], c[3], (c[4] or 1) * alpha end
    end
    verts[i] = { v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8], v[9], v[10], v[11], v[12] }
  end
  tevMesh = tevMesh or g.newMesh(TEV_FORMAT, 4, "strip", "stream")
  tevMesh:setVertices(verts)
  tevMesh:setTexture(imgs[1] or whiteImg())
  local srcs, ops, modes, scales, consts = {}, {}, {}, {}, {}
  local function scl(v) return (v == 2 or v == 4) and v or 1 end
  for i = 1, 6 do
    local st = stages[i]
    for k = 1, 3 do
      srcs[(i - 1) * 6 + k] = st and st.rgb.src[k] or 6
      srcs[(i - 1) * 6 + 3 + k] = st and st.a.src[k] or 6
      ops[(i - 1) * 6 + k] = st and st.rgb.op[k] or 0
      ops[(i - 1) * 6 + 3 + k] = st and st.a.op[k] or 0
    end
    modes[(i - 1) * 2 + 1] = st and st.rgb.mode or 0
    modes[(i - 1) * 2 + 2] = st and st.a.mode or 0
    scales[(i - 1) * 2 + 1] = st and scl(st.scaleRgb) or 1
    scales[(i - 1) * 2 + 2] = st and scl(st.scaleA) or 1
    local c = (pose and pose.const[i]) or mt.const[i] or { 1, 1, 1, 1 }
    consts[i] = { c[1], c[2], c[3], c[4] }
  end
  local prev = g.getShader()
  g.setShader(sh)
  sh:send("tex1", imgs[2] or whiteImg())
  sh:send("tex2", imgs[3] or whiteImg())
  sh:send("nStage", #stages)
  sh:send("tSrc", unpack(srcs))
  sh:send("tOp", unpack(ops))
  sh:send("tMode", unpack(modes))
  sh:send("tScale", unpack(scales))
  sh:send("tConst", unpack(consts))
  local b = (pose and pose.buf) or mt.buffer or { 0, 0, 0, 0 }
  sh:send("tBuf", { b[1], b[2], b[3], b[4] })
  local bl = mt.blend
  if bl and bl[3] == 1 then
    local bm, am = g.getBlendMode()
    g.setBlendMode("add", "alphamultiply")
    g.draw(tevMesh)
    g.setBlendMode(bm, am)
  else
    g.draw(tevMesh)
  end
  g.setShader(prev)
  return true
end

local WHITE4 = { { 1, 1, 1, 1 }, { 1, 1, 1, 1 }, { 1, 1, 1, 1 }, { 1, 1, 1, 1 } }

-- a box from x0 (left) to x1, y0 (top, y-up) down to y1, uv box u0 v0 .. u1 v1
local function box(image, mt, x0, y0, x1, y1, uvb, cols, alpha)
  local u0, v0, u1, v1 = uvb[1], uvb[2], uvb[3], uvb[4]
  quad(image, mt, { { x0, y0 }, { x1, y0 }, { x0, y1 }, { x1, y1 } },
    { { u0, v0 }, { u1, v0 }, { u0, v1 }, { u1, v1 } }, cols or WHITE4, alpha)
end

-- frame flips on a uv box: 1 H, 2 V, 4 R180 (3 / 5 rotations not used by
-- ORAS's windows so far; drawn unflipped)
local function flipBox(flip, b)
  local u0, v0, u1, v1 = b[1], b[2], b[3], b[4]
  if flip == 1 or flip == 4 then u0, u1 = 1 - u0, 1 - u1 end
  if flip == 2 or flip == 4 then v0, v1 = 1 - v0, 1 - v1 end
  return { u0, v0, u1, v1 }
end
local UNIT = { 0, 0, 1, 1 }

function Layout:drawWindow(p, L, T, alpha, frameOnly)
  local W, H = p.w, p.h
  local frames = p.frames
  local function frameTex(i)
    local f = frames[i]
    if not f then return nil end
    local tex, mt = self:materialTexture(f.material)
    return tex, mt, f.flip
  end
  local t1 = frameTex(1)
  local fw, fh = t1 and t1.w or 0, t1 and t1.h or 0
  -- content
  local c = p.content
  local ctex, cmt = self:materialTexture(c.material)
  local s = p.stretch
  local uv = c.uvs[1] or { { 0, 0 }, { 1, 0 }, { 0, 1 }, { 1, 1 } }
  local cx0, cx1 = L + fw - s[1], L + W - fw + s[2]
  local cy0, cy1 = T - fh + s[3], T - H + fh - s[4]
  if not frameOnly then
    quad(ctex and ctex.image, cmt, { { cx0, cy0 }, { cx1, cy0 }, { cx0, cy1 }, { cx1, cy1 } }, uv, c.colours, alpha)
  end
  if #frames == 0 or fw == 0 then return end
  local cols = nil
  if #frames >= 8 then
    -- corners LT RT LB RB at their own size, edges T B L R stretched
    local function corner(i, x0, y0)
      local tex, mt, flip = frameTex(i)
      if not tex then return end
      box(tex.image, mt, x0, y0, x0 + tex.w, y0 - tex.h, flipBox(flip, UNIT), nil, alpha)
      return tex
    end
    local lt = corner(1, L, T)
    local rt = frames[2] and select(1, frameTex(2))
    local lb = frames[3] and select(1, frameTex(3))
    local rb = frames[4] and select(1, frameTex(4))
    corner(2, L + W - (rt and rt.w or fw), T)
    corner(3, L, T - H + (lb and lb.h or fh))
    corner(4, L + W - (rb and rb.w or fw), T - H + (rb and rb.h or fh))
    local function edge(i, x0, y0, x1, y1)
      local tex, mt, flip = frameTex(i)
      if tex then box(tex.image, mt, x0, y0, x1, y1, flipBox(flip, UNIT), nil, alpha) end
    end
    local ltw, lth = lt and lt.w or fw, lt and lt.h or fh
    edge(5, L + ltw, T, L + W - (rt and rt.w or fw), T - (select(1, frameTex(5)) or t1).h)
    local bt = select(1, frameTex(6)) or t1
    edge(6, L + (lb and lb.w or fw), T - H + bt.h, L + W - (rb and rb.w or fw), T - H)
    local lf = select(1, frameTex(7)) or t1
    edge(7, L, T - lth, L + lf.w, T - H + (lb and lb.h or fh))
    local rf = select(1, frameTex(8)) or t1
    edge(8, L + W - rf.w, T - (rt and rt.h or fh), L + W, T - H + (rb and rb.h or fh))
    return
  end
  -- "around": each corner quad runs along one side, clamped past the image
  local ex, ey = (W - fw) / fw, (H - fh) / fh
  -- mirror coordinates of the TL image at each corner (1-frame mode)
  local quads = {
    { L, T, L + W - fw, T - fh, 0, 0, ex, 1 },                    -- TL, runs right
    { L + W - fw, T, L + W, T - H + fh, 1, 0, 0, ey },            -- TR, runs down
    { L + fw, T - H + fh, L + W, T - H, ex, 1, 0, 0 },            -- BR, runs left
    { L, T - fh, L + fw, T - H, 0, ey, 1, 0 },                    -- BL, runs up
  }
  -- 4-frame order is LT RT LB RB; quads above are TL TR BR BL
  local frameOf = { 1, 2, 4, 3 }
  -- the implicit mirror of each corner (undone for own-texture frames)
  local mirror = { 0, 1, 4, 2 }
  for k = 1, 4 do
    local q = quads[k]
    local tex, mt, flip
    if #frames >= 4 then tex, mt, flip = frameTex(frameOf[k]) else tex, mt = frameTex(1); flip = 0 end
    if tex then
      local b = { q[5], q[6], q[7], q[8] }
      if #frames >= 4 then b = flipBox(flip, flipBox(mirror[k], b)) end
      box(tex.image, mt, q[1], q[2], q[3], q[4], b, cols, alpha)
    end
  end
end

function Layout:drawText(p, L, T, alpha, text, opts)
  local font = Text.font()
  local size = p.sizeY
  if font and font.height and font.height > 0 then size = p.sizeY * font.lineFeed / font.height end
  local col = (opts.colour and opts.colour[p.name]) or p.top
  col = { col[1], col[2], col[3], (col[4] or 1) * alpha }
  local g = love.graphics
  g.push()
  g.translate(L, T)
  g.scale(1, -1)                    -- text in y-down
  local lines = Text.wrap(text, size, p.w)
  local lh = p.sizeY + p.lineSpace
  local blockH = #lines * lh
  local y0 = (p.textY == 0) and 0 or (p.textY == 1 and (p.h - blockH) / 2 or (p.h - blockH))
  local align = p.lineAlign
  if align == 0 then align = p.textX + 1 end
  for i, line in ipairs(lines) do
    local lw = Text.width(line, size)
    local x = (align == 2) and (p.w - lw) / 2 or (align == 3 and (p.w - lw) or 0)
    Text.print(line, x, y0 + (i - 1) * lh, size, col)
  end
  g.pop()
end

local ORIGIN = { [0] = 0, 0.5, 1 }

function Layout:drawPane(p, parentAlpha, opts)
  local an = posed(opts, p.name)
  local vis = opts.visible and opts.visible[p.name]
  if vis == nil and an and an.vis ~= nil then vis = an.vis end
  if vis == nil then vis = p.visible end
  local text = opts.text and opts.text[p.name]
  if p.kind == "txt1" and text then vis = (opts.visible and opts.visible[p.name]) ~= false end
  if not vis then return end
  local g = love.graphics
  local alpha = p.alpha * parentAlpha
  if an and an.alpha then alpha = an.alpha * parentAlpha end
  if opts.alpha and opts.alpha[p.name] then alpha = alpha * opts.alpha[p.name] end
  local pos = opts.pos and opts.pos[p.name]
  local size = opts.size and opts.size[p.name]
  local w = size and size[1] or (an and an.w) or p.w
  local h = size and size[2] or (an and an.h) or p.h
  g.push()
  local at = opts.at and opts.at[p.name]
  if at and self.base then
    -- top-left wanted at (at[1], at[2]) on the layout canvas (y down from
    -- its top-left): caller space -> window -> the parent's space
    local b = self.base
    local lx, ly = g.inverseTransformPoint(self:toWindow(b.x + at[1] * b.s, b.y + at[2] * b.s))
    pos = { lx + w * ORIGIN[p.originX], ly - h * ORIGIN[p.originY] }
  end
  local tx, ty = p.tx, p.ty
  if an then tx, ty = an.tx or tx, an.ty or ty end
  g.translate(pos and pos[1] or tx, pos and pos[2] or ty)
  local rz = (an and an.rz) or p.rz
  local sx, sy = (an and an.sx) or p.sx, (an and an.sy) or p.sy
  local scl = opts.scale and opts.scale[p.name]
  if scl then sx, sy = scl[1], scl[2] end
  if rz ~= 0 then g.rotate(math.rad(rz)) end
  if sx ~= 1 or sy ~= 1 then g.scale(sx, sy) end
  local L = -w * ORIGIN[p.originX]
  local T = h * ORIGIN[p.originY]
  -- rectangle in the caller's space (touch)
  local ax, ay = self:toCaller(g.transformPoint(L, T))
  local bx, by = self:toCaller(g.transformPoint(L + w, T - h))
  self.rects[p.name] = { math.min(ax, bx), math.min(ay, by), math.max(ax, bx), math.max(ay, by) }
  -- posed vertex colours: the pane's own with the animated channels
  local colours = p.colours
  if an and an.colours and colours then
    colours = {}
    for i = 1, 4 do
      local c, o = p.colours[i] or { 1, 1, 1, 1 }, an.colours[i]
      colours[i] = o and { o[1] or c[1], o[2] or c[2], o[3] or c[3], o[4] or c[4] } or c
    end
  end
  if p.kind == "pic1" then
    local tex, mt = self:materialTexture(p.material)
    local uv = p.uvs[1] or { { 0, 0 }, { 1, 0 }, { 0, 1 }, { 1, 1 } }
    local pic = opts.picture and opts.picture[p.name]       -- caller image override
    if pic then tex, uv = { image = pic }, { { 0, 0 }, { 1, 0 }, { 0, 1 }, { 1, 1 } }; mt = nil end
    -- a picture whose image is in no pack the layout knows is left out (not
    -- a white box); a material without maps is a plain vertex-colour fill
    local lost = not tex and mt and mt.maps and mt.maps[1] ~= nil
    if not lost then
      local pts = { { L, T }, { L + w, T }, { L, T - h }, { L + w, T - h } }
      local stages = (not pic) and Layout.TEV and Layout.tevOf(mt)
      local drawn = false
      if stages then
        local ok, done = pcall(self.tevQuad, self, mt, stages, pts, p.uvs, colours, alpha, opts)
        drawn = ok and done
        if not ok then Layout.tevError = tostring(done) end
      end
      if not drawn then quad(tex and tex.image, mt, pts, uv, colours, alpha) end
      -- the buffer colour feeds the combiner, not the picture directly:
      -- adding it washed the title logo out (user, 2026-11-26) -- off
      local buf = Layout.DRAW_BUFFER and mt and mt.name and posedBuffer(opts, mt.name)
      local sh = buf and (buf[1] + buf[2] + buf[3]) > 0.004 and bufferShader()
      if sh then
        local prevShader = g.getShader()
        local bm, am = g.getBlendMode()
        g.setShader(sh)
        sh:send("buf", { buf[1], buf[2], buf[3] })
        g.setBlendMode("add", "alphamultiply")
        quad(tex and tex.image, mt, pts, uv, colours, alpha)
        g.setBlendMode(bm, am)
        g.setShader(prevShader)
      end
    end
  elseif p.kind == "wnd1" then
    local sw, sh = p.w, p.h
    p.w, p.h = w, h
    -- opts.frameOnly[name]: the frame without its content (a content with
    -- no image drew a white square -- the PokeNav's boy / girl cursor)
    self:drawWindow(p, L, T, alpha, opts.frameOnly and opts.frameOnly[p.name])
    p.w, p.h = sw, sh
  elseif p.kind == "txt1" then
    -- the layout's own strings are mostly placeholders ("1234567890"):
    -- drawn only with opts.ownText
    local s = text or ((opts.ownText and p.visible and p.text) or nil)
    if s and s ~= "" then
      local saved = p.w
      p.w = w
      self:drawText(p, L, T, alpha, s, opts)
      p.w = saved
    end
  end
  local childAlpha = p.influenced and alpha or parentAlpha
  for _, ch in ipairs(p.children) do self:drawPane(ch, childAlpha, opts) end
  g.pop()
end

-- draw with the layout's top-left at screen (x, y), `scale` screen pixels
-- per layout unit
function Layout:draw(x, y, scale, opts)
  opts = opts or {}
  local lyt = self.lyt
  local g = love.graphics
  g.push("all")
  scale = scale or 1
  self.base = { x = x, y = y, s = scale }
  -- the caller's space in window pixels (callers translate and scale,
  -- never rotate)
  local x0, y0 = g.transformPoint(0, 0)
  local x1, y1 = g.transformPoint(1, 1)
  self.caller = { x0, y0, (x1 - x0) ~= 0 and (x1 - x0) or 1, (y1 - y0) ~= 0 and (y1 - y0) or 1 }
  g.translate(x + lyt.width / 2 * scale, y + lyt.height / 2 * scale)
  g.scale(scale, -scale)
  if lyt.root then self:drawPane(lyt.root, 1, opts) end
  g.pop()
end

function Layout:toCaller(wx, wy)
  local c = self.caller
  if not c then return wx, wy end
  return (wx - c[1]) / c[3], (wy - c[2]) / c[4]
end

function Layout:toWindow(x, y)
  local c = self.caller
  if not c then return x, y end
  return c[1] + x * c[3], c[2] + y * c[4]
end

function Layout:rect(name)
  local r = self.rects[name]
  if r then return r[1], r[2], r[3], r[4] end
end

-- the pane whose rectangle (from the last draw) holds screen point x, y;
-- `names` limits the search (a list), else every bnd1 / pic1 pane
function Layout:hit(x, y, names)
  local list = names
  if not list then
    list = {}
    for _, p in ipairs(self.lyt.order) do
      if p.kind == "bnd1" then list[#list + 1] = p.name end
    end
  end
  for _, n in ipairs(list) do
    local r = self.rects[n]
    if r and x >= r[1] and x <= r[3] and y >= r[2] and y <= r[4] then return n end
  end
end

function Layout:pane(name) return self.lyt.panes[name] end

return Layout
