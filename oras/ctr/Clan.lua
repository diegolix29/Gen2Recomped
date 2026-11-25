-- ORAS PORT: BCLAN, the layout animations of the UI packs (show / hide,
-- cursor moves, button presses, the message window's top / bottom place).
--
-- NintendoWare CTR layout animation (public format):
--   "CLAN", u16 BOM, u16 header size 0x14, u32 version, u32 file size,
--   u32 section count; sections:
--   pat1  tag info (name, group names, start / end frame) -- read: name
--   pai1  u16 frame count, u8 loop, u8 pad, u16 texture count, u16 content
--         count, u32 content table offset (from the section start); the
--         texture names (u32 offsets, from the table start) follow at +0x14;
--         a content = name[0x14], u8 tag count, u8 type (0 pane, 1
--         material), u16 pad, u32 tag offsets (from the content start);
--         a tag = 4-char kind, u8 target count, 3 pad, u32 target offsets
--         (from the tag start); a target = u8 index, u8 target, u8 curve
--         (1 step, 2 hermite), u8 pad, u16 key count, u16 pad, u32 key
--         offset (from the target start); keys: hermite = f32 frame, value,
--         slope; step = f32 frame, u16 value, u16 pad
--   kinds: CLPA pane SRT (0 tx 1 ty 2 tz 3 rx 4 ry 5 rz 6 sx 7 sy 8 w 9 h),
--          CLVI visibility (step), CLVC vertex colours (0-15 = TL TR BL BR
--          r g b a, 16 pane alpha), CLMC material colours, CLTS texture SRT,
--          CLTP texture pattern (step, value = pai1 texture index)
--
--   local an = Clan.parse(bytes) -> { name, frames, loop, textures,
--     panes = { [name] = { [kind] = { [target] = {curve, keys} } } },
--     materials = { ... } }
--   Clan.sample(curve, frame) -> value

local B = require("oras.ctr.Bytes")
local Clyt = require("oras.ctr.Clyt")
local f32 = Clyt.f32

local A = {}

local function cstr(d, p, max)
  return (d:sub(p, p + (max or 64) - 1):gsub("%z.*$", ""))
end

function A.parse(d)
  if type(d) ~= "string" or d:sub(1, 4) ~= "CLAN" then return nil, "not a BCLAN" end
  local an = { panes = {}, materials = {}, textures = {} }
  local p = B.u16(d, 7) + 1
  while p + 7 <= #d do
    local magic, size = d:sub(p, p + 3), B.u32(d, p + 4)
    if not size or size < 8 then break end
    if magic == "pat1" then
      local nameOff = B.u32(d, p + 0x0C)
      an.name = cstr(d, p + nameOff, 64)
      an.startFrame, an.endFrame = B.u16(d, p + 0x14), B.u16(d, p + 0x16)
    elseif magic == "pai1" then
      an.frames = B.u16(d, p + 8)
      an.loop = d:byte(p + 10) == 1
      local nTex, nContent = B.u16(d, p + 12), B.u16(d, p + 14)
      local tableOff = B.u32(d, p + 16)
      local tt = p + 20
      for i = 0, nTex - 1 do an.textures[i] = cstr(d, tt + B.u32(d, tt + i * 4), 64) end
      for i = 0, nContent - 1 do
        local c = p + B.u32(d, p + tableOff + i * 4)
        local name = cstr(d, c, 0x14)
        local nTags, kind = d:byte(c + 0x14), d:byte(c + 0x15)
        local into = (kind == 1) and an.materials or an.panes
        local entry = into[name] or {}
        into[name] = entry
        for t = 0, nTags - 1 do
          local tg = c + B.u32(d, c + 0x18 + t * 4)
          local tkind = d:sub(tg, tg + 3)
          local nTargets = d:byte(tg + 4)
          local bucket = entry[tkind] or {}
          entry[tkind] = bucket
          for k = 0, nTargets - 1 do
            local tr = tg + B.u32(d, tg + 8 + k * 4)
            local index, target, curve = d:byte(tr), d:byte(tr + 1), d:byte(tr + 2)
            local nKeys, keyOff = B.u16(d, tr + 4), B.u32(d, tr + 8)
            local keys = {}
            local kp = tr + keyOff
            for j = 1, nKeys do
              if curve == 2 then
                keys[j] = { f32(d, kp), f32(d, kp + 4), f32(d, kp + 8) }; kp = kp + 12
              else
                keys[j] = { f32(d, kp), B.u16(d, kp + 4), 0 }; kp = kp + 8
              end
            end
            -- several frames' maps (index) only matter for CLTP / materials
            bucket[target + index * 256] = { curve = curve, keys = keys, index = index, target = target }
          end
        end
      end
    end
    p = p + size
  end
  return an
end

-- value of a curve at `frame` (hermite between keys, step for curve 1)
function A.sample(cv, frame)
  local keys = cv.keys
  local n = #keys
  if n == 0 then return nil end
  if frame <= keys[1][1] then return keys[1][2] end
  if frame >= keys[n][1] then return keys[n][2] end
  for i = 1, n - 1 do
    local a, b = keys[i], keys[i + 1]
    if frame >= a[1] and frame <= b[1] then
      if cv.curve ~= 2 then return a[2] end
      local span = b[1] - a[1]
      if span <= 0 then return b[2] end
      local t = (frame - a[1]) / span
      local t2, t3 = t * t, t * t * t
      local h1 = 2 * t3 - 3 * t2 + 1
      local h2 = -2 * t3 + 3 * t2
      local h3 = t3 - 2 * t2 + t
      local h4 = t3 - t2
      return h1 * a[2] + h2 * b[2] + (h3 * a[3] + h4 * b[3]) * span
    end
  end
  return keys[n][2]
end

return A
