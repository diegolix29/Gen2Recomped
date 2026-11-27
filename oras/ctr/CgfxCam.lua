-- ORAS PORT: CGFX cameras and camera animations -- the demos' cameras
-- (SESD demo op 0x51 names a GARC a/1/5/2 member holding one camera "CAM"
-- and its animation "CAM"). NintendoWare CTR graphics, as read from the
-- player's dump (2026-11-25; checked on members 82, 206-211, 232, 30):
--
--   DATA section: 16 dictionaries (u32 count, u32 offset relative to the
--   field) -- 5 = cameras, 12 = camera animations. A DICT: "DICT", size,
--   count, root node, then 16-byte entries from +0x1C (u32 ref bit, u16
--   left, u16 right, u32 name offset, u32 data offset; offsets relative to
--   their own field).
--   CCAM (a type word may precede the magic): +0x44 translation (vec3),
--   +0xB0 view type (2 = rotate), +0xB4 projection type (0 = perspective),
--   +0xB8 / +0xBC view / projection blocks (relative); rotate view = flags,
--   rotation (vec3, radians); perspective = flags, near, far, aspect, fovy.
--   CANM: +0x10 loop mode, +0x14 frame count, +0x18 / +0x1C element count
--   and dictionary. Elements: u32 flags, u32 name, u32 primitive type, then
--   curve slots (relative): type 5 "Transform" = 10 slots (7, 8, 9 = the
--   translation; flag bit 16 + slot = no curve), type 4 vector3
--   ("ViewUpdater.ViewRotate", flag bit slot = absent), type 0 float
--   ("ProjectionUpdater.Fovy" / Near / Far / AspectRatio).
--   A curve: start, end frame, u32, u32 flags, u32 segment count, segment
--   offsets; a segment: start, end, u32 flags (bit 0 constant: value at
--   +12), u32 key count, f32 inverse length, keys of 16 bytes (frame,
--   value, in slope, out slope; hermite, slopes per frame).
--
-- The view: the eye at the translation looking down -Z turned by the
-- rotation (x pitch first, then y yaw, then z roll) -- checked against the
-- ad10 meadow camera, which faces each Pokemon as it comes in.
--
--   local cam = CgfxCam.parse(bytes)
--   local eye, rot, fovy, near, far = CgfxCam.sample(cam, frame)
--   local focus, up = CgfxCam.aim(eye, rot)

local C = {}

local function u32(s, p)
  local a, b, c, d = s:byte(p + 1, p + 4)
  return (a or 0) + (b or 0) * 256 + (c or 0) * 65536 + (d or 0) * 16777216
end
local function f32(s, p)
  local v = u32(s, p)
  local sign = v >= 0x80000000 and -1 or 1
  local e = math.floor(v / 0x800000) % 256
  local m = v % 0x800000
  if e == 0 then return m == 0 and 0 or sign * m * 2 ^ -149 end
  if e == 255 then return 0 end
  return sign * (1 + m / 0x800000) * 2 ^ (e - 127)
end
local function cstr(s, p)
  local q = s:find("\0", p + 1, true)
  return s:sub(p + 1, (q or #s + 1) - 1)
end
local function bit(v, b) return math.floor(v / 2 ^ b) % 2 == 1 end

-- (name, data position) of every entry of the DICT at `at` (0-based)
local function dict(s, at)
  if s:sub(at + 1, at + 4) ~= "DICT" then return {} end
  local out = {}
  for k = 0, u32(s, at + 8) - 1 do
    local e = at + 0x1C + k * 16
    out[#out + 1] = { cstr(s, e + 8 + u32(s, e + 8)), e + 12 + u32(s, e + 12) }
  end
  return out
end

local function dataDict(s, i)
  local hs = s:byte(7) + s:byte(8) * 256
  local q = hs + 8 + i * 8
  if u32(s, q) == 0 then return {} end
  return dict(s, q + 4 + u32(s, q + 4))
end

local function curve(s, c)
  local cv = { start = f32(s, c), finish = f32(s, c + 4), segments = {} }
  for k = 0, u32(s, c + 16) - 1 do
    local sp = c + 20 + k * 4
    sp = sp + u32(s, sp)
    local seg = { start = f32(s, sp), finish = f32(s, sp + 4), keys = {} }
    local flags, n = u32(s, sp + 8), u32(s, sp + 12)
    if flags % 2 == 1 then
      seg.keys[1] = { seg.start, f32(s, sp + 12), 0, 0 }
    else
      local k0 = sp + 20
      for j = 0, n - 1 do
        local o = k0 + j * 16
        seg.keys[#seg.keys + 1] = { f32(s, o), f32(s, o + 4), f32(s, o + 8), f32(s, o + 12) }
      end
    end
    cv.segments[#cv.segments + 1] = seg
  end
  return cv
end

-- hermite between the keys around f
local function hermite(keys, f)
  local n = #keys
  if n == 0 then return nil end
  if f <= keys[1][1] or n == 1 then return keys[1][2] end
  for i = 1, n - 1 do
    local a, b = keys[i], keys[i + 1]
    if f <= b[1] then
      local dt = b[1] - a[1]
      if dt <= 0 then return b[2] end
      local t = (f - a[1]) / dt
      local t2, t3 = t * t, t * t * t
      return a[2] * (2 * t3 - 3 * t2 + 1) + b[2] * (-2 * t3 + 3 * t2)
        + (a[4] * (t3 - 2 * t2 + t) + b[3] * (t3 - t2)) * dt
    end
  end
  return keys[n][2]
end

function C.curveAt(cv, f)
  if not cv then return nil end
  local segs = cv.segments
  for i, seg in ipairs(segs) do
    if f <= seg.finish or i == #segs then return hermite(seg.keys, f) end
  end
end

function C.parse(s)
  if type(s) ~= "string" or s:sub(1, 4) ~= "CGFX" then return nil, "not a CGFX" end
  local cam = { pos = { 0, 0, 0 }, rot = { 0, 0, 0 }, near = 32, far = 30000, aspect = 400 / 240, fovy = 0.5 }
  local list = dataDict(s, 5)
  if list[1] then
    local o = list[1][2]
    if s:sub(o + 1, o + 4) ~= "CCAM" then o = o + 4 end
    if s:sub(o + 1, o + 4) == "CCAM" then
      cam.pos = { f32(s, o + 0x44), f32(s, o + 0x48), f32(s, o + 0x4C) }
      cam.viewType, cam.projType = u32(s, o + 0xB0), u32(s, o + 0xB4)
      local vp = o + 0xB8 + u32(s, o + 0xB8)
      local pp = o + 0xBC + u32(s, o + 0xBC)
      -- view block: type word, flags, then the vec3 (checked 2026-11-27 on
      -- member 232, intro demo 7: 20000000 00000000 | 0 -pi/2 0 = a yaw to
      -- the player; read one word early it became a -90 degree ROLL, and
      -- 209-211's base matched their own curves only shifted by one)
      if cam.viewType == 2 then cam.rot = { f32(s, vp + 8), f32(s, vp + 12), f32(s, vp + 16) }
      else cam.target = { f32(s, vp + 8), f32(s, vp + 12), f32(s, vp + 16) } end
      if cam.projType == 0 then
        cam.near, cam.far, cam.aspect, cam.fovy = f32(s, pp + 4), f32(s, pp + 8), f32(s, pp + 12), f32(s, pp + 16)
      end
    end
  end
  local anims = dataDict(s, 12)
  if anims[1] then
    local o = anims[1][2]
    if s:sub(o + 1, o + 4) ~= "CANM" then o = o + 4 end
    if s:sub(o + 1, o + 4) == "CANM" then
      local an = { loop = u32(s, o + 0x10), frames = f32(s, o + 0x14), el = {} }
      for _, e in ipairs(dict(s, o + 0x1C + u32(s, o + 0x1C))) do
        local name, ea = e[1], e[2]
        local flags, typ = u32(s, ea), u32(s, ea + 8)
        local out = {}
        if typ == 5 then
          for slot = 0, 9 do
            local sa = ea + 12 + slot * 4
            if not bit(flags, 16 + slot) and u32(s, sa) ~= 0 then out[slot] = curve(s, sa + u32(s, sa)) end
          end
        elseif typ == 4 then
          for slot = 0, 2 do
            local sa = ea + 12 + slot * 4
            if not bit(flags, slot) and u32(s, sa) ~= 0 then out[slot] = curve(s, sa + u32(s, sa)) end
          end
        elseif typ == 0 then
          local sa = ea + 12
          if flags % 2 == 1 then out.const = f32(s, sa)
          elseif u32(s, sa) ~= 0 then out[0] = curve(s, sa + u32(s, sa)) end
        end
        an.el[name] = out
      end
      cam.anim = an
    end
  end
  return cam
end

-- the camera at animation frame f: eye, rotation, fovy, near, far, aspect
function C.sample(cam, f)
  local eye = { cam.pos[1], cam.pos[2], cam.pos[3] }
  local rot = { cam.rot[1], cam.rot[2], cam.rot[3] }
  local fovy, near, far, aspect = cam.fovy, cam.near, cam.far, cam.aspect
  local an = cam.anim
  if an then
    local frames = math.max(1, an.frames or 1)
    if an.loop == 1 then f = f % frames else f = math.min(f, frames) end
    local T = an.el["Transform"]
    if T then
      for i, slot in ipairs({ 7, 8, 9 }) do
        local v = C.curveAt(T[slot], f)
        if v then eye[i] = v end
      end
    end
    local R = an.el["ViewUpdater.ViewRotate"]
    if R then
      for i = 0, 2 do
        local v = C.curveAt(R[i], f)
        if v then rot[i + 1] = v end
      end
    end
    local function float(name, dflt)
      local e = an.el[name]
      if not e then return dflt end
      if e.const then return e.const end
      return C.curveAt(e[0], f) or dflt
    end
    fovy = float("ProjectionUpdater.Fovy", fovy)
    near = float("ProjectionUpdater.Near", near)
    far = float("ProjectionUpdater.Far", far)
    aspect = float("ProjectionUpdater.AspectRatio", aspect)
  end
  return eye, rot, fovy, near, far, aspect
end

-- -Z turned by the rotation (x, then y, then z): a focus point 100 ahead
-- and the up vector
function C.aim(eye, rot)
  local function apply(v)
    local x, y, z = v[1], v[2], v[3]
    local a = rot[1]
    y, z = y * math.cos(a) - z * math.sin(a), y * math.sin(a) + z * math.cos(a)
    a = rot[2]
    x, z = x * math.cos(a) + z * math.sin(a), -x * math.sin(a) + z * math.cos(a)
    a = rot[3]
    x, y = x * math.cos(a) - y * math.sin(a), x * math.sin(a) + y * math.cos(a)
    return { x, y, z }
  end
  local f = apply({ 0, 0, -1 })
  local up = apply({ 0, 1, 0 })
  return { eye[1] + f[1] * 100, eye[2] + f[2] * 100, eye[3] + f[3] * 100 }, up
end

return C
