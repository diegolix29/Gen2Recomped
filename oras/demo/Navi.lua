-- ORAS NEW-GAME INTRO SCREEN (DllSangoIntro's IntroNavi): the 2D screen
-- Birch talks from -- full screen first (the GBA-style "Hi! Sorry to keep
-- you waiting!" with his sprite on a spotlight, the Poke Ball and Azurill),
-- then on the PokeNav Plus screen inside the truck (demos 4 / 6: the
-- placeholder texture pokenavi_gamen01 of a/1/5/2 #181), with the boy / girl
-- portraits and the player seen from behind.
--
-- Data (read from the dump 2026-11-26): GARC a/2/6/9 member 0 is an "IG"
-- pack whose parts are LZ11 -- part 0 a darc with the layout navi_screen
-- (400 x 240) and its images (intro_odamaki Birch 64 x 64, intro_ruriri
-- Azurill, intro_mball, intro_base the spotlight, intro_bg_gra, intro_male /
-- intro_famale 220 x 220 portraits, ...) and animations (base_in,
-- odamaki_in, m_ball_in(_00/_01), pokemon, select_male_00/01,
-- select_famale_00/01, player_win, cursol_ani, bg_line_ani, win_bg_eff,
-- touch_release, map_navi); parts 1 / 2 the green screen backdrop models
-- (ad10_intro_screen_bg_m, texture pfbg01), 3-6 their animations, 7 a
-- CGFX camera. Pane groups of navi_screen: g the backdrop (l, 4, the top
-- band c), j the Birch scene (6 base, a / 8 Birch / Azurill, e / h the
-- ball), 11 the portraits (k: 2k left = Brendan, 2n right = May; topbar
-- 1a / 1c), 1z the PokeNav menu (not part of the intro).
--
-- The PokeNav texture is the 3DS screen turned a quarter: the quad's u
-- runs down the screen (240 px), its v across (400 px of 512), so the flat
-- 400 x 240 picture is drawn into the 256 x 512 canvas rotated (N.ROTATE).

local GARC = require("oras.ctr.GARC")
local Z = require("oras.data.Gen6Zones")
local LZ11 = require("oras.ctr.LZ11")
local Darc = require("oras.ctr.Darc")
local Layout = require("oras.ui.Layout")

local N = {}
N.__index = N
N.PATH, N.MEMBER = "a/2/6/9", 0
N.FPS = 30
N.TEXTURE = "pokenavi_gamen01"
-- flat (x, y) -> canvas (N.ROTATE[1] - y, x) turned by N.ROTATE[2]
N.ROTATE = { 240, math.pi / 2 }
N.GROUPS = {
  birch = { j = true, ["11"] = false, ["1z"] = false, ["2l"] = false },
  -- 2h: the cursor window (94 x 96, red corner marks) over the portrait
  -- being picked; its content has no image, so only its frame is drawn
  -- (N:opts frameOnly) -- it was hidden whole, so no mark showed
  select = { j = false, ["11"] = true, ["1z"] = false, ["2l"] = false, ["2h"] = true },
  player = { j = false, ["11"] = false, ["1z"] = false, ["2l"] = false },
}
-- nothing loops on its own: win_bg_eff fades Azurill (pane a) in and the
-- release sparkles (16 / 18) sit at full alpha in every animation before
-- "pokemon" -- the game shows them only from that step (N:hide)
N.LOOPS = {}

function N.new(host)
  local self = setmetatable({ host = host, t = 0, anims = {}, mode = "birch", hidden = {} }, N)
  local ok, lay = pcall(function()
    local g = assert(GARC.open(host.rom, N.PATH))
    local parts = assert(Z.unpack(g:member(N.MEMBER)))
    local d = parts[0]
    if LZ11.is(d) then d = assert(LZ11.decompress(d)) end
    local pack = assert(Darc.parse(d))
    return assert(Layout.fromPack(pack, "navi_screen"))
  end)
  if ok then self.lay = lay else self.err = tostring(lay) end
  for _, n in ipairs(N.LOOPS) do self:play(n, true) end
  return self
end

local function animName(n) return "navi_screen_" .. n end

-- start an animation of navi_screen now (`loop` = keeps cycling)
function N:play(name, loop)
  if not self.lay then return end
  local clan = self.lay:anim(animName(name))
  if not clan then return end
  for i = #self.anims, 1, -1 do
    if self.anims[i].name == name then table.remove(self.anims, i) end
  end
  self.anims[#self.anims + 1] = { name = name, clan = clan, t0 = self.t, loop = loop }
end

function N:stop(name)
  for i = #self.anims, 1, -1 do
    if self.anims[i].name == name then table.remove(self.anims, i) end
  end
end

-- the one-shot animations (keeping the loops)
function N:reset()
  for i = #self.anims, 1, -1 do
    if not self.anims[i].loop then table.remove(self.anims, i) end
  end
end

function N:frameOf(a)
  local n = math.max(1, a.clan.frames or 1)
  local f = (self.t - a.t0) * N.FPS
  if a.loop then return f % n end
  return math.min(f, n)
end

-- has `name` played through (true when it is not playing at all)
function N:done(name)
  for _, a in ipairs(self.anims) do
    if a.name == name then return self:frameOf(a) >= (a.clan.frames or 0) end
  end
  return true
end

function N:update(dt) self.t = self.t + dt end

function N:opts()
  local list = {}
  for _, a in ipairs(self.anims) do list[#list + 1] = { a.clan, self:frameOf(a) } end
  local vis = {}
  for k, v in pairs(N.GROUPS[self.mode] or N.GROUPS.birch) do vis[k] = v end
  for k in pairs(self.hidden or {}) do vis[k] = false end
  -- the boy / girl pick: only the chosen portrait once picked
  if self.mode == "player" or self.only then
    vis["11"] = true
    vis.k = true
    vis["2k"] = not self.female
    vis["2n"] = self.female and true or false
    vis["1a"], vis["1c"] = false, false
    -- picked: no cursor any more (it showed over the other side)
    vis["2h"] = false
  end
  return { anims = list, visible = vis, frameOnly = { ["2h"] = true } }
end

-- the screen at (x, y), `s` pixels per layout unit (400 x 240 layout)
function N:draw(x, y, s)
  if not self.lay then return false end
  self.lay:draw(x, y, s, self:opts())
  return true
end

-- the PokeNav texture: the flat screen drawn, then turned into the 256 x
-- 512 placeholder's frame; call outside love.draw's own canvas (update)
function N:render()
  if not self.lay then return nil end
  local g = love.graphics
  self.flat = self.flat or g.newCanvas(400, 240)
  self.tex = self.tex or g.newCanvas(256, 512)
  g.push("all")
  g.setCanvas(self.flat)
  g.clear(0, 0, 0, 1)
  g.origin()
  self:draw(0, 0, 1)
  g.setCanvas(self.tex)
  g.clear(0, 0, 0, 1)
  g.origin()
  g.setColor(1, 1, 1, 1)
  g.draw(self.flat, N.ROTATE[1], 0, N.ROTATE[2])
  g.pop()
  return self.tex
end

return N
