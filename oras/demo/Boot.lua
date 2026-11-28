-- ORAS BOOT: what the cartridge shows before the field, played from the
-- game's own cutscene sequences (oras/demo/Player.lua over GARC a/1/6/2)
-- and its own layouts and words:
--
--   opening   demo 0 (Omega Ruby) / 1 (Alpha Sapphire): the opening with
--             the Game Freak logo layout (a/1/5/2 #1119); A / START skips
--   title     demo 85 / 86 (Groudon / Kyogre on the title field) under demo
--             2 / 3 (the effects and the region's logo layout -- English =
--             group 5: ad01_r_titlelogo_usa #1127 / _s_ #1135 -- logo_in,
--             then title_loop with its PUSH START, start_anime on START).
--             Up + B + X held: the game's delete-the-save prompt
--   menu      title_upper (a/0/6/9): the CONTINUE plate (game bank 38:
--             name, place, badges, Pokedex, time) and the game's other
--             entries (bank 38: MYSTERY GIFT, POKEMON LINK, LIVE
--             COMPETITION); the cursor = the layout's own cursor_barN
--             animations. With no story the game goes straight to the
--             intro, as the cartridge does
--   intro     DllSangoIntro's order, with the demos it plays:
--               demo 4  in the moving truck, the PokeNav lights up --
--                       Birch: "Hi! Sorry to keep you waiting!" (bank 118
--                       lines 38-41)
--               demo 5  the Pokemon world (lines 42-48)
--               the player: "Are you a boy? Or are you a girl?" (49-50),
--                       the name entry (51; nameinput_upper /
--                       nameinput2_lower, bank 39), "So you're ...?" (52/53)
--               demo 6  back in the truck (lines 54-60), the doors open
--               demo 7  the truck rolls into Littleroot
--             then Host:startNewGame -> Littleroot's arrival scene (event
--             9880, its own script camera)
-- Where DllSangoIntro's native code puts each line inside the demos is not
-- decoded (it is ARM code): lines are shown at the demos' natural pauses
-- and the demo holds while Birch is still talking.
--
--   local boot = Boot.new(host)        -- Runtime, after the dump is read
--   boot:update(dt, input) ; boot:draw3D(w, h) ; boot:drawTop(w, h)
--   boot:drawBottom(bw, bh) ; boot:textinput(t) ; boot:key(k)

local Text = require("oras.ui.Text")
local Ui = require("oras.ui.Ui")
local Layout = require("oras.ui.Layout")
local Scene = require("oras.demo.Scene")
local Player = require("oras.demo.Player")
local Mat4 = require("oras.gfx.Mat4")
local Navi = require("oras.demo.Navi")

local B = {}
B.__index = B

B.BANK_BIRCH, B.BANK_MENU, B.BANK_NAME = 118, 38, 39
B.NAME_MAX = 12
B.FPS = 30
B.MOVIE_GAIN = 0.38          -- 10^(-8.4/20): movie audio down to the game's stream level
B.LAYOUTS = {
  titleUpper = { "a/0/6/9", 0, "title_upper" },
  titleLower = { "a/0/6/9", 0, "title_lower" },
  nameUpper = { "a/0/1/9", 1, "nameinput_upper", { { "a/0/1/9", 0 }, { "a/0/9/4", 0 } } },
  keyboard = { "a/0/1/9", 1, "nameinput2_lower", { { "a/0/1/9", 0 } } },
}
-- demo members per version
B.DEMOS = {
  omegaruby = { opening = 0, titleBack = 85, titleFront = 2 },
  alphasapphire = { opening = 1, titleBack = 86, titleFront = 3 },
}
B.INTRO = { truck = 4, world = 5, doors = 6, arrive = 7 }
-- the title's front demo: logo_in until 215, title_loop 216-3029, then
-- start_anime (3030-3049) when START is pressed
B.TITLE_LOOP = { 216, 3029 }
B.TITLE_START = 3030
-- START on the title: sango_sound.bcsar sound 0x161 + the legend's cry
B.PRESS_SE = "SEQ_SE_PRESSSTART"
B.TITLE_CRY = { omegaruby = 383, alphasapphire = 382 }
-- where Birch's lines go: { demo frame the line appears at, line(s) };
-- `hold` = the demo frame it waits at while lines remain
-- demo 4 opens on the PokeNav Plus close up (camera 207, frames 0-90, the
-- screen IntroNavi draws on: pokenavi_gamen01) -- Birch introduces himself
-- there, then the cut to the truck's inside (camera 206)
-- THE NEW-GAME INTRO, as the cartridge runs it: Birch on the 2D screen
-- full size (lines 38-41, the Poke Ball, Azurill, 42), demo 4 (the screen
-- now on the PokeNav Plus, the truck's inside), demo 5 (the Pokemon world,
-- 43-48), demo 6 held on the PokeNav close up (B.NAV_HOLD: 49 "What about
-- you?", the boy / girl portraits, the name, "So you're ...?", 54-56),
-- then demo 6 on (the doors, 57-60) and demo 7 (the drive into Littleroot)
B.TRUCK_LINES = { at = 0, lines = {} }
B.WORLD_LINES = { at = 160, hold = 1120, lines = { 43, 44, 45, 46, 47, 48 } }
B.DOORS_LINES = { at = 130, hold = 505, lines = { 57, 58, 59, 60 } }
B.NAV_HOLD = 88                 -- demo 6: the PokeNav close up (camera 209, 0-91)
B.NAV_STAGES = { truck = true, pick = true, name = true, confirmName = true, that = true, doors = true }
-- the player in the arriving truck (demo 7, field units: ad15's truck)
-- DEMO 7 IS THE STEP-OUT SHOT (2026-11-27): its sets are Littleroot's
-- backdrop (229 ad15_rs_truck_BG1), the jet stream line + smoke in the sky
-- (225-227 ad15_fx01_jetline / rekku_smokeM: Rayquaza's streak), the
-- player's jump-off / look-up motion (235 May / 236 Brendan), truck 231,
-- sky dome 1019 (cmn_sky_hiru), shadow 1018 + anim 234 (45-190); played by
-- oras/field/Truck.lua when the player steps out of the truck
B.SKY = { 0.55, 0.75, 0.95, 1 }

-- the menu's bars on title_upper: { bar pane, its text pane, cursor anim }
B.MENU_BARS = { { "q", "s", "title_upper_cursor_bar1" }, { "1q", "1i", "title_upper_cursor_bar2" },
                { "1s", "1k", "title_upper_cursor_bar3" }, { "1o", "1m", "title_upper_cursor_bar4" } }
-- the entries after CONTINUE: NEW GAME (only when the launcher's active
-- slot is empty -- saves live in the launcher's slots since 2026-11-27),
-- then bank 38's MYSTERY GIFT and POKEMON LINK
B.MENU_ENTRIES = { { "new", nil, "NEW GAME" }, { "gift", 14 }, { "link", 13 } }

-- ------------------------------------------------------------ setup

function B.new(host)
  local self = setmetatable({}, B)
  self.host = host
  self.rom = host.rom
  self.scene = Scene.new(host)
  self.t, self.stageT = 0, 0
  self.lay = {}
  self.saved = host:loadStory()
  self.female = host.playerFemale and true or false
  self.name = ""
  self.demos = B.DEMOS[host.version] or B.DEMOS.omegaruby
  self.fadeA, self.fadeColour = 1, { 0, 0, 0 }
  self:enter("opening")
  return self
end

function B:layout(key)
  local c = self.lay[key]
  if c ~= nil then return c or nil end
  local src = B.LAYOUTS[key]
  local ok, lay = pcall(Layout.load, self.rom, src[1], src[2], src[3], src[4])
  self.lay[key] = (ok and lay) or false
  return self.lay[key] or nil
end

function B:text(bank, line)
  local t = self.host.gameText and self.host.gameText(bank)
  local s = t and t[line]
  if s == nil or s == "" then return nil end
  return s
end

function B:resolve(s)
  s = tostring(s or "")
  s = s:gsub("{VAR1}", self.name ~= "" and self.name or (self.female and "May" or "Brendan"))
  s = s:gsub("{GENDER %d+ ([^|}]*)|([^}]*)}", function(a, b) return self.female and b or a end)
  s = s:gsub("{[^}]*}", "")
  return s
end

-- a line split into its pages (a blank line = the next page)
function B:pages(bank, line)
  if type(line) == "table" then line = self.female and line[2] or line[1] end
  local raw = self:text(bank, line) or ("(text %d/%d)"):format(bank, line)
  local text = self:resolve(raw)
  local pages = {}
  for page in (text .. "\n\n"):gmatch("(.-)\n\n+") do
    if page:match("%S") then pages[#pages + 1] = page end
  end
  if #pages == 0 then pages[1] = text end
  return pages
end

-- heavy loading through the runtime's loading coroutine
function B:job(fn, status)
  self.loading = true
  self.host:runJob(function()
    local ok, err = pcall(fn)
    if not ok then
      local log = self.host.field and self.host.field.log
      if log then log[#log + 1] = "boot load: " .. tostring(err) end
      self.loadError = tostring(err)
    end
    self.loading = false
  end, status)
end

-- a demo player, loaded in the job
function B:demo(member, opts)
  local ok, p = pcall(Player.new, self.host, self.scene, member, opts)
  if not ok then
    self.loadError = tostring(p)
    return nil
  end
  p:load()
  return p
end

-- ------------------------------------------------------------ messages

-- a list of Birch's lines shown one after another, each waiting for A
function B:say(lines)
  self.queue = {}
  for _, l in ipairs(lines) do
    for _, page in ipairs(self:pages(B.BANK_BIRCH, l)) do self.queue[#self.queue + 1] = page end
  end
  self.msg = table.remove(self.queue, 1)
end

function B:talking() return self.msg ~= nil end

-- A on a message: finish the line's typing first, then the next page
function B:advance(input)
  if not self.msg then return end
  if input.a or input.tap then
    if self.host:typed(self.msg) ~= self.msg then
      self.host.typedT = -1e9
    else
      self.msg = table.remove(self.queue or {}, 1)
    end
  end
end

-- ------------------------------------------------------------ stages

function B:enter(stage)
  self.stage, self.stageT = stage, 0
  self.msg, self.queue, self.choice = nil, nil, nil
  if stage == "opening" then
    self:job(function()
      self.opening = self:demo(self.demos.opening)
      coroutine.yield()
      self:prepareMovie()
    end, "Loading...")
  elseif stage == "movie" then
    self.video = nil
    local ok, v = pcall(love.graphics.newVideo, self.moviePath)
    if ok and v then
      self.video = v
      -- the movie plays its own soundtrack (Bgm.lua stops the title theme).
      -- Its vorbis track is mastered ~8.4 dB hotter than the game's own
      -- stream for the same 16 s clip (bgm_sg_demo_10: mean -19.1 dB vs
      -- -10.7 dB, ffmpeg volumedetect), so it is turned down to match and
      -- follows MUSIC VOL like the streams.
      local src = v:getSource()
      if src then
        local okM, Music = pcall(require, "oras.audio.Music")
        local lv = (okM and Music.level) and Music.level() or 1
        src:setVolume(B.MOVIE_GAIN * lv)
      end
      v:play()
    end
  elseif stage == "title" then
    if not self.titleBack then
      self:job(function()
        self.titleBack = self:demo(self.demos.titleBack, { loop = true })
        self.titleFront = self:demo(self.demos.titleFront)
        if self.titleFront then self.titleFront:maskOpaque() end
      end, "Loading the title...")
    else
      if self.titleFront then self.titleFront.f = 0 end
      if self.titleBack then self.titleBack.f = 0 end
    end
    self.pressed, self.loopT = nil, nil
  elseif stage == "menu" then
    self.menuItems = {}
    if self.saved then self.menuItems[#self.menuItems + 1] = "continue" end
    for _, e in ipairs(B.MENU_ENTRIES) do
      -- NEW GAME only on an empty slot, as on the cartridge: another
      -- playthrough is another launcher slot (or the delete prompt)
      if e[1] ~= "new" or not self.saved then self.menuItems[#self.menuItems + 1] = e[1] end
    end
    self.menuCursor = 1
    self.menuNote = nil
  elseif stage == "birch" then
    self.navi = Navi.new(self.host)
    self.navi.mode = "birch"
    self.navi:play("base_in")
    self.navi:play("odamaki_in")
    -- the ball's burst and sparkles come with Azurill
    self.navi.hidden = { ["16"] = true, ["18"] = true, h = true }
    self.birchStep = "hello"
    self:say({ 38, 39, 40, 41 })
    self:loadIntro()
  elseif stage == "truck" then
    self:loadIntro()
    self.lineStep, self.sub = nil, nil
  elseif stage == "pick" then
    self.pickT = 0
    self.pickAsked = nil
    self.pickQuestion = self:pages(B.BANK_BIRCH, 50)
    local p = self.intro and self.intro.doors
    if p then p.f = 0 end
    if self.navi then self.navi.mode, self.navi.only = "birch", nil end
  elseif stage == "that" then
    if self.navi then self.navi.mode = "player" end
    self:say({ 54, { 55, 56 } })
  elseif stage == "name" then
    self.nameMode = true
    self.keyRow, self.keyCol = 2, 1
    self.capsLock = nil
    self.nameWarn = nil
    self:say({ 51 })
  elseif stage == "confirmName" then
    local p = self:pages(B.BANK_BIRCH, { 52, 53 })
    self.msg, self.queue = p[#p], {}
    self.choice = { options = { { "Yes", 1 }, { "No", 0 } }, cursor = 1 }
  end
end

-- ------------------------------------------------------------ update

function B:update(dt, input)
  input = input or {}
  self.t = self.t + dt
  self.scene.t = self.t
  if self.loading then return end
  -- a stage's time counts from its resources being in (the title's press
  -- guard must not run out while it loads)
  self.stageT = self.stageT + dt
  local fn = self["update_" .. self.stage]
  if fn then fn(self, dt, input) end
  -- the 2D screen ticks; on the PokeNav it is the placeholder's picture
  local nv = self.navi
  if nv then
    nv:update(dt)
    if B.NAV_STAGES[self.stage] and not self.loading then
      local ok, tex = pcall(nv.render, nv)
      require("oras.battle.BattleView").overrides[Navi.TEXTURE] = ok and tex or nil
    end
  end
end

function B:update_opening(dt, input)
  local p = self.opening
  if not p or input.a or input.start or input.tap then return self:enter("title") end
  p:update(dt)
  -- the realtime part over: the cartridge's movie (when converted), else
  -- the title
  if p:done() then
    if self.moviePath then return self:enter("movie") end
    return self:enter("title")
  end
end

function B:update_movie(dt, input)
  local v = self.video
  if not v or input.a or input.start or input.tap or not v:isPlaying() then
    if v then pcall(v.pause, v) end
    self.video = nil
    return self:enter("title")
  end
end

-- THE MOVIE: the cartridge's m/ay.moflex is a Mobiclip video (DllTitle.cro
-- carries a Mobiclip player). LOVE plays Ogg Theora, so when FFmpeg is on
-- the PC (PATH, or ORAS_FFMPEG = its full path) the movie is converted once
-- into the save folder (oras_movie_<game>.ogv) from the player's own dump.
B.MOVIE = "m/ay.moflex"
function B:prepareMovie()
  local out = ("oras_movie_%s.ogv"):format(tostring(self.host.version))
  if love.filesystem.getInfo(out) then self.moviePath = out; return end
  local ffmpeg = os.getenv("ORAS_FFMPEG")
  if not ffmpeg then
    local okP, pipe = pcall(io.popen, "where ffmpeg 2>nul")
    if okP and pipe then
      local line = pipe:read("*l")
      pipe:close()
      if line and line:match("%S") then ffmpeg = line end
    end
  end
  if not ffmpeg then
    self.movieNote = "movie skipped: FFmpeg not found (install it or set ORAS_FFMPEG)"
    return
  end
  local rom = self.rom
  local file = rom:file(B.MOVIE)
  if not file then self.movieNote = "movie: no " .. B.MOVIE .. " in the dump"; return end
  self.host.status = "Converting the opening movie (once)..."
  coroutine.yield()
  local dir = love.filesystem.getSaveDirectory()
  local tmp = "oras_movie.moflex"
  love.filesystem.write(tmp, rom:readFile(file, 0, file.size))
  local cmd = ('""%s" -y -loglevel error -i "%s/%s" -c:v libtheora -q:v 8 -c:a libvorbis -q:a 5 "%s/%s""')
    :format(ffmpeg, dir, tmp, dir, out)
  os.execute(cmd)
  love.filesystem.remove(tmp)
  if love.filesystem.getInfo(out) then self.moviePath = out
  else self.movieNote = "movie: FFmpeg could not convert " .. B.MOVIE end
end

function B:update_title(dt, input)
  local back, front = self.titleBack, self.titleFront
  if back then back:update(dt) end
  if self.loopT then self.loopT = self.loopT + dt end
  if front then
    front:update(dt)
    if not self.pressed and front.f > B.TITLE_LOOP[2] then
      front.f = B.TITLE_LOOP[1] + (front.f - B.TITLE_LOOP[2])
    end
  end
  -- the delete prompt (Up + B + X held)
  local c = self.confirm
  if c then return self:updateConfirm(input) end
  local h = input.held or {}
  if h.up and h.b and h.x and self.saved then
    self.confirm = { step = 1, cursor = 2 }
    return
  end
  if self.pressed then
    -- start_anime plays, then the menu (or the intro with no story)
    self.pressed = self.pressed + dt
    if self.pressed > 0.8 then
      self:enter("menu")
    end
    return
  end
  if not (input.a or input.start or input.tap) then return end
  -- during logo_in a press only skips to the PRESS START loop (the game's
  -- title waits there); START / A then opens the menu
  if front and front.f < B.TITLE_LOOP[1] then
    front.f = B.TITLE_LOOP[1]
    if back then back.f = B.TITLE_LOOP[1] end
    self.loopT = 0
    return
  end
  if self.stageT > 0.3 and (self.loopT or 1) > 0.3 then
    self.pressed = 0
    if front then front.f = B.TITLE_START end
    -- the cartridge's start: PRESS START's sound and the version legend's
    -- roar (Groudon 383 on Omega Ruby, Kyogre 382 on Alpha Sapphire)
    self.host:sfx(B.PRESS_SE)
    self.host:cry(B.TITLE_CRY[self.host.version] or B.TITLE_CRY.omegaruby, 0)
  end
end

-- the game's two-step delete prompt (bank 38 lines 18 and 19)
function B:updateConfirm(input)
  local c = self.confirm
  local pick
  if input.tap then pick = Ui.hitYesNo(input.tap[1], input.tap[2]) end
  if input.upPressed or input.downPressed or input.leftPressed or input.rightPressed then c.cursor = 3 - c.cursor end
  if input.a then pick = c.cursor end
  if input.b then pick = 2 end
  if not pick then return end
  if pick == 1 and c.step == 1 then
    self.confirm = { step = 2, cursor = 2 }
  elseif pick == 1 then
    -- erased: the active save slot goes to the launcher's deleted folder
    -- (restorable there), then a new game from the title
    pcall(self.host.eraseStory, self.host)
    self.saved = nil
    self.confirm = { step = 3, cursor = 1, t = 0 }
  elseif c.step == 3 then
    self.confirm = nil
  else
    self.confirm = nil
  end
end

function B:update_menu(dt, input)
  if self.titleBack then self.titleBack:update(dt) end
  local n = #self.menuItems
  if self.menuNote then
    if input.a or input.b or input.tap then self.menuNote = nil end
    return
  end
  if input.upPressed then self.menuCursor = (self.menuCursor - 2) % n + 1 end
  if input.downPressed then self.menuCursor = self.menuCursor % n + 1 end
  if input.b then return self:enter("title") end
  if not (input.a or input.tap) then return end
  local item = self.menuItems[self.menuCursor]
  if item == "continue" then
    self.host.boot = nil
    self.host:continueStory(self.saved)
    -- a story saved inside the truck (Littleroot, 0x4082 still 0): the
    -- step-out shot (demo 7) plays when the player leaves it, as on a new
    -- game -- it used to be hooked up only by NEW GAME, so it was skipped
    local st = self.saved or {}
    local Truck = require("oras.field.Truck")
    local works = type(st.works) == "table" and st.works or {}
    if tonumber(st.zone) == Truck.ZONE and (tonumber(works[Truck.WORK]) or 0) == 0 then
      self:loadIntro()
      self.host.truckArrive = self
    end
  elseif item == "new" then
    -- the story file is replaced once the new game starts
    self:startNew()
  else
    -- MYSTERY GIFT / POKEMON LINK / LIVE COMPETITION are online and
    -- link services of the 3DS; the port has none of them
    self.menuNote = "This is not available."
  end
end

function B:startNew()
  self.name = ""
  self:enter("birch")
end

-- the intro's demos, loaded once (the first stage that needs them)
function B:loadIntro()
  if self.intro or self.introLoading then return end
  self.introLoading = true
  self:job(function()
    self.intro = {
      truck = self:demo(B.INTRO.truck),
      world = self:demo(B.INTRO.world),
      doors = self:demo(B.INTRO.doors),
    }
    coroutine.yield()
    -- demo 7 places everything itself since Seq reads op 0x70 right
    -- (2026-11-27): truck 231 on slot 20, sky dome 1019 on slot 21 (y 370,
    -- turned -15), Brendan's jump-off 236 + place; no hand-placed extras
    self.intro.arrive = self:demo(B.INTRO.arrive, {
      charScale = 1, playerAt = { -53, 12, -80 }, playerYaw = math.pi / 2,
    })
  end, "Loading...")
end

-- does the player see one screen only (no keyboard on a second one)
function B:singleScreen()
  local ok, SS = pcall(require, "src.ui.SecondScreen")
  if not ok then return not self.host.bottomOn end
  local okM, m = pcall(SS.mode, self.host)
  return (not okM) or m == "off" or m == "swap"
end

-- a demo with Birch's lines: play to `at`, talk (the demo goes on to
-- `hold` and waits there while he talks), then play on to the end
local function playWithLines(self, p, spec, dt, input)
  if not p then return true end
  if not self.lineStep and p.f >= spec.at then
    self.lineStep = "talk"
    self:say(spec.lines)
  end
  if self.lineStep == "talk" then
    self:advance(input)
    if not self:talking() then self.lineStep = "done" end
  end
  local stop = self.lineStep ~= "done" and spec.hold or nil
  if not stop or p.f < stop then p:update(dt) end
  if stop and p.f > stop then p.f = stop end
  return self.lineStep == "done" and p:done()
end

function B:update_truck(dt, input)
  local intro = self.intro
  if not intro then return end
  if not self.sub then self.sub = "truck"; self.lineStep = nil end
  if self.sub == "truck" then
    if playWithLines(self, intro.truck, B.TRUCK_LINES, dt, input) then self.sub, self.lineStep = "world", nil end
  elseif self.sub == "world" then
    if playWithLines(self, intro.world, B.WORLD_LINES, dt, input) then self.sub = nil; self:enter("pick") end
  end
end

-- Birch on the 2D screen, full size: his lines, the Poke Ball, Azurill
function B:update_birch(dt, input)
  local nv = self.navi
  if self:talking() then return self:advance(input) end
  if self.birchStep == "hello" then
    if nv then nv:play("m_ball_in") end
    self.birchStep = "ball"
  elseif self.birchStep == "ball" then
    if not nv or nv:done("m_ball_in") then
      if nv then nv.hidden = {}; nv:play("pokemon") end
      self:say({ 42 })
      self.birchStep = "mon"
    end
  elseif self.birchStep == "mon" then
    self:enter("truck")
  end
end

-- demo 6 held on the PokeNav close up while Birch asks
local function holdNav(self, dt)
  local p = self.intro and self.intro.doors
  if p and p.f < B.NAV_HOLD then
    p:update(dt)
    if p.f > B.NAV_HOLD then p.f = B.NAV_HOLD end
    return false
  end
  return true
end

function B:pickAnim()
  local nv = self.navi
  if not nv then return end
  nv:stop("select_male_00"); nv:stop("select_famale_00")
  nv:play(self.female and "select_famale_00" or "select_male_00", true)
end

function B:update_pick(dt, input)
  self.pickT = self.pickT + dt
  if not holdNav(self, dt) then return end
  if not self.pickAsked then
    self.pickAsked = true
    self:say({ 49 })
    return
  end
  if self:talking() and not self.choice then
    self:advance(input)
    if not self:talking() then
      self.msg = table.concat(self.pickQuestion, "\n")
      self.choice = { options = { { "\226\153\130", 1 }, { "\226\153\128", 2 } }, cursor = self.female and 2 or 1 }
      if self.navi then self.navi.mode = "select"; self.navi:play("cursol_ani", true) end
      self:pickAnim()
    end
    return
  end
  local c = self.choice
  if not c then return end
  if input.leftPressed or input.rightPressed or input.upPressed or input.downPressed then
    c.cursor = 3 - c.cursor
    self.female = c.cursor == 2
    self:pickAnim()
  end
  local pick
  if input.tap then pick = Ui.hitYesNo(input.tap[1], input.tap[2]) end
  if input.a then pick = c.cursor end
  if pick then
    self.female = pick == 2
    self.host:setPlayer(nil, self.female)
    if self.navi then
      self.navi.female, self.navi.only = self.female, true
      self.navi:play(self.female and "select_famale_01" or "select_male_01")
    end
    self:enter("name")
  end
end

-- "Ah... I see!" / "You're THAT ...!" (the player on the PokeNav)
function B:update_that(dt, input)
  if self:talking() then return self:advance(input) end
  self.stage, self.stageT, self.choice, self.msg = "doors", 0, nil, nil
  self.lineStep = nil
end

function B:update_name(dt, input)
  if self:talking() then return self:advance(input) end
  self:updateName(input)
end

function B:update_confirmName(dt, input)
  local c = self.choice
  if input.upPressed or input.downPressed or input.leftPressed or input.rightPressed then c.cursor = 3 - c.cursor end
  local pick
  if input.tap then pick = Ui.hitYesNo(input.tap[1], input.tap[2]) end
  if input.a then pick = c.cursor end
  if input.b then pick = 2 end
  if pick == 1 then
    self.host:setPlayer(self.name, self.female)
    self.choice = nil
    self:enter("that")
  elseif pick == 2 then
    self:enter("name")
  end
end

function B:update_doors(dt, input)
  local intro = self.intro
  if playWithLines(self, intro and intro.doors, B.DOORS_LINES, dt, input) then
    -- the doors are open: the player gets control inside the truck
    -- (oras/field/Truck.lua); demo 7 waits until they step out of it
    local host = self.host
    host.boot = nil
    require("oras.battle.BattleView").overrides[Navi.TEXTURE] = nil
    host:startNewGame(self.name, self.female)
    host.truckArrive = self
  end
end

-- demo 7, started by oras/field/Truck.lua when the player leaves the truck;
-- the field (and Mom's welcome) carries on when it ends
function B:playArrive()
  self.stage, self.stageT = "arrive", 0
  self.msg, self.queue, self.choice = nil, nil, nil
  local p = self.intro and self.intro.arrive
  if p then p.f = 0 end
  self.host.boot = self
end

function B:update_arrive(dt, input)
  local p = self.intro and self.intro.arrive
  if p then p:update(dt) end
  if not p or p:done() or input.start then
    self.host.boot = nil
    self.host.truckArrive = nil
  end
end

-- ------------------------------------------------------------ name entry

-- the QWERTY sheet of nameinput2_lower: { key picture, its text pane, its
-- hit box, character } in rows (D-pad order)
B.KEYS = {
  { { "e5", "e3", "ek", "1" }, { "el", "en", "ep", "2" }, { "eq", "es", "eu", "3" }, { "ev", "ex", "ez", "4" },
    { "f0", "f2", "f4", "5" }, { "f5", "f7", "f9", "6" }, { "fa", "fc", "fe", "7" }, { "ff", "fh", "fj", "8" },
    { "fk", "fm", "fo", "9" }, { "fp", "fr", "ft", "0" }, { "fu", "fw", "fy", "-" }, { "lc", "kp", "ei", "delete" } },
  { { "lx", "lz", "m3", "Q" }, { "fz", "g1", "g3", "W" }, { "g4", "g6", "g8", "E" }, { "g9", "gb", "gd", "R" },
    { "ge", "gg", "gi", "T" }, { "gj", "gl", "gn", "Y" }, { "go", "gq", "gs", "U" }, { "gt", "gv", "gx", "I" },
    { "gy", "h0", "h2", "O" }, { "h3", "h5", "h7", "P" }, { "l4", nil, "ej", "shift" } },
  { { "h8", "ha", "hc", "A" }, { "hd", "hf", "hh", "S" }, { "hi", "hk", "hm", "D" }, { "hn", "hp", "hr", "F" },
    { "hs", "hu", "hw", "G" }, { "hx", "hz", "i1", "H" }, { "i2", "i4", "i6", "J" }, { "i7", "i9", "ib", "K" },
    { "ic", "ie", "ig", "L" }, { "ih", "ij", "il", ":" }, { "im", "io", "iq", "'" }, { "ir", "it", "iv", "\"" } },
  { { "iw", "iy", "j0", "Z" }, { "j1", "j3", "j5", "X" }, { "j6", "j8", "ja", "C" }, { "jb", "jd", "jf", "V" },
    { "jg", "ji", "jk", "B" }, { "jl", "jn", "jp", "N" }, { "jq", "js", "ju", "M" }, { "jv", "jx", "jz", "," },
    { "k0", "k2", "k4", "." }, { "k5", "k7", "k9", "/" }, { "ka", "kc", "ke", "!" }, { "kf", "kh", "kj", "?" } },
  { { "ea", nil, "e9", "caps" }, { "ec", nil, "ee", "lower" }, { "ef", nil, "eh", "symbols" },
    { "ks", "km", "ko", "space" }, { "ky", nil, "kr", "ok" } },
}
B.KEY_HIDE = { "kk", "ma", "m1", "e7", "mc" }

function B:caps()
  if self.capsLock ~= nil then return self.capsLock end
  return #self.name == 0
end

function B:keyLabel(k)
  local ch = k[4]
  if #ch == 1 and ch:match("%a") and not self:caps() then return ch:lower() end
  return ch
end

function B:utf8chars(s)
  local out = {}
  for c in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do out[#out + 1] = c end
  return out
end

function B:type(s)
  for c in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    if #self:utf8chars(self.name) >= B.NAME_MAX then return end
    if not (c == " " and #self.name == 0) and c:byte() >= 32 then self.name = self.name .. c end
  end
  self.nameWarn = nil
end

function B:backspace()
  local cs = self:utf8chars(self.name)
  cs[#cs] = nil
  self.name = table.concat(cs)
end

function B:press(k)
  local ch = k[4]
  if ch == "delete" then self:backspace()
  elseif ch == "ok" then self:nameDone()
  elseif ch == "shift" then self.capsLock = not self:caps()
  elseif ch == "caps" then self.capsLock = true
  elseif ch == "lower" then self.capsLock = false
  elseif ch == "symbols" then -- the sheet's other modes are not ported
  elseif ch == "space" then self:type(" ")
  else self:type(self:keyLabel(k)) end
end

function B:nameDone()
  local trimmed = self.name:gsub("^%s+", ""):gsub("%s+$", "")
  if trimmed == "" then
    self.nameWarn = self:text(B.BANK_NAME, 18) or "Please enter a name."
    return
  end
  self.name = trimmed
  self.nameMode = false
  self:enter("confirmName")
end

function B:updateName(input)
  local rows = B.KEYS
  local r, c = self.keyRow, self.keyCol
  local lay = self:layout("keyboard")
  local function xOf(row, col)
    local p = lay and lay:pane(rows[row][col][1])
    return (p and p.tx) or col * 20
  end
  local function nearest(row, fromX)
    local best, bestD = 1, math.huge
    for i = 1, #rows[row] do
      local d = math.abs(xOf(row, i) - fromX)
      if d < bestD then best, bestD = i, d end
    end
    return best
  end
  if input.leftPressed then c = (c - 2) % #rows[r] + 1 end
  if input.rightPressed then c = c % #rows[r] + 1 end
  if input.upPressed then local x = xOf(r, c); r = (r - 2) % #rows + 1; c = nearest(r, x) end
  if input.downPressed then local x = xOf(r, c); r = r % #rows + 1; c = nearest(r, x) end
  self.keyRow, self.keyCol = r, math.min(c, #rows[r])
  if input.tap and lay then
    for ri, row in ipairs(rows) do
      for ci, k in ipairs(row) do
        local x0, y0, x1, y1 = lay:rect(k[3])
        if x0 and input.tap[1] >= x0 and input.tap[1] <= x1 and input.tap[2] >= y0 and input.tap[2] <= y1 then
          self.keyRow, self.keyCol = ri, ci
          return self:press(k)
        end
      end
    end
  end
  if input.a then self:press(rows[self.keyRow][self.keyCol]) end
  if input.b then self:backspace() end
  if input.start then self.keyRow, self.keyCol = 5, 5 end
end

function B:wantsText() return self.stage == "name" and self.nameMode == true and not self:talking() end

function B:textinput(t)
  -- the text of a key that is a game button (Host:keypressed) is not typed
  if self.skipText and t:lower() == self.skipText:lower() then self.skipText = nil; return end
  self.skipText = nil
  if self:wantsText() then self:type(t) end
end

function B:key(k)
  if not self:wantsText() then return false end
  if k == "backspace" then self:backspace(); return true end
  if k == "return" or k == "kpenter" then self:nameDone(); return true end
  return false
end

-- ------------------------------------------------------------ drawing 3D

function B:draw3D(w, h)
  local g = love.graphics
  local stage = self.stage
  if self.loading then g.clear(0, 0, 0, 1, true, 1); return end
  if stage == "movie" then
    g.clear(0, 0, 0, 1, true, 1)
  elseif stage == "opening" then
    if not (self.opening and self.opening:draw3D(w, h)) then g.clear(0, 0, 0, 1, true, 1) end
  elseif stage == "title" and self.titleFront and self.titleFront.f < B.TITLE_LOOP[1] then
    -- logo_in (demo 2 frames 0-215): the logo forms in its own scene; the
    -- backdrop (demo 85, its Groudon shown from 215) comes in with the white
    -- flash at 215-221
    if not self.titleFront:draw3D(w, h) then g.clear(0, 0, 0, 1, true, 1) end
  elseif stage == "menu" then
    g.clear(0, 0, 0, 1, true, 1)
  elseif stage == "title" then
    local drawn = self.titleBack and self.titleBack:draw3D(w, h)
    if not drawn then g.clear(0, 0, 0, 1, true, 1) end
    if stage == "title" and self.titleFront then self.titleFront:draw3D(w, h, false) end
  elseif stage == "truck" then
    local intro = self.intro or {}
    local p = (self.sub == "world") and intro.world or intro.truck
    if not (p and p:draw3D(w, h)) then g.clear(0, 0, 0, 1, true, 1) end
  elseif stage == "birch" then
    g.clear(0, 0, 0, 1, true, 1)
  elseif stage == "pick" or stage == "name" or stage == "confirmName" or stage == "that" then
    local p = self.intro and self.intro.doors
    if not (p and p:draw3D(w, h)) then self:drawPlayers(w, h) end
  elseif stage == "doors" then
    local p = self.intro and self.intro.doors
    if not (p and p:draw3D(w, h)) then g.clear(0, 0, 0, 1, true, 1) end
  elseif stage == "arrive" then
    local p = self.intro and self.intro.arrive
    if not (p and p:draw3D(w, h, B.SKY)) then g.clear(0, 0, 0, 1, true, 1) end
  else
    g.clear(0, 0, 0, 1, true, 1)
  end
end

-- the boy / girl choice: Brendan and May side by side (their field models,
-- the one picked a step forward)
function B:drawPlayers(w, h)
  local sc = self.scene
  sc:begin({ 0, 26, 95 }, { 0, 20, 0 }, math.rad(30), w, h, { 0.08, 0.12, 0.2, 1 })
  local players = self.host.players or {}
  local frame = math.floor(self.t * B.FPS)
  self.pickAnchor = {}
  local showBoth = self.stage == "pick"
  for i, member in ipairs({ players.male, players.female }) do
    local mine = (i == 2) == self.female
    if member and (showBoth or mine) then
      local x = showBoth and ((i == 1) and -16 or 16) or 0
      local z = (showBoth and mine) and 6 or 0
      sc:character(member, Mat4.translate(x, 0, z), 0, frame)
      self.pickAnchor[i] = { sc:project(x, 40, z, w, h) }
    end
  end
end

-- ------------------------------------------------------------ drawing 2D

local function overlay(c, a, w, h)
  if not a or a <= 0 then return end
  local g = love.graphics
  g.setColor(c[1], c[2], c[3], math.min(1, a))
  g.rectangle("fill", 0, 0, w, h)
  g.setColor(1, 1, 1, 1)
end

function B:currentDemo()
  local intro = self.intro or {}
  if self.stage == "opening" then return self.opening end
  if self.stage == "title" then return self.titleFront end
  if self.stage == "truck" then return (self.sub == "world") and intro.world or intro.truck end
  if self.stage == "doors" then return intro.doors end
  if self.stage == "arrive" then return intro.arrive end
end

function B:drawTop(w, h)
  local g = love.graphics
  local ox, oy, s = Text.top(w, h)
  local stage = self.stage
  if self.loading then return end
  -- the demos' layouts (the Game Freak logo, the title logo)
  if stage == "opening" and self.opening then self.opening:drawLayouts(w, h) end
  if stage == "movie" and self.video then
    -- the movie fills the top screen (400 x 240)
    local vw, vh = self.video:getDimensions()
    local sw = 400 * s / math.max(1, vw)
    g.setColor(1, 1, 1, 1)
    g.draw(self.video, ox, oy, 0, sw, 240 * s / math.max(1, vh))
  end
  if stage == "title" and self.titleFront then self.titleFront:drawLayouts(w, h) end
  if stage == "birch" and self.navi then
    -- the GBA-style screen: 400 x 240 like the top screen
    self.navi:draw(ox, oy, s)
  end
  -- the demo's fade
  local p = self:currentDemo()
  if p then
    local a, c = p:fade()
    overlay(c or { 0, 0, 0 }, a, w, h)
  end
  if stage == "title" and self.confirm then self:drawConfirm(w, h) end
  if stage == "menu" then self:drawMenu(w, h) end
  local single = self:singleScreen()
  if stage == "name" and not self:talking() then
    if single and self.nameMode then self:drawNameSingle(w, h) else self:drawNameTop(w, h) end
  end
  if self.msg then Text.message(self.host:typed(self.msg), w, h) end
  if false and stage == "pick" and self.choice and self.pickAnchor then
    local a = self.pickAnchor[self.female and 2 or 1]
    if a and a[1] then
      local x, y = a[1] / (self.host.rs or 1), a[2] / (self.host.rs or 1)
      local bob = math.sin(self.t * 5) * 3 * s
      g.setColor(1, 0.85, 0.2, 1)
      g.polygon("fill", x - 8 * s, y - 14 * s + bob, x + 8 * s, y - 14 * s + bob, x, y - 2 * s + bob)
      g.setColor(1, 1, 1, 1)
    end
  end
  -- the boy / girl pick shows on the PokeNav's own portraits
  if self.choice and stage ~= "pick" and (single or not self.host.bottomOn) then
    Ui.list(self.choice.options, self.choice.cursor, w, h)
  end
  if self.loadError and self.showErrors then
    Text.print(self.loadError, ox + 8 * s, oy + 8 * s, 10 * s, Text.WHITE, 380 * s)
  end
end

-- the delete prompt over the title (title_upper's message windows)
function B:drawConfirm(w, h)
  local c = self.confirm
  local msg
  if c.step == 1 then msg = self:text(B.BANK_MENU, 18) or "Delete all saved data?"
  elseif c.step == 2 then msg = (self:text(B.BANK_MENU, 19) or "Delete?"):gsub("\n\n+", "\n")
  else msg = self:text(B.BANK_MENU, 17) or "The saved data was erased!" end
  Text.message(self:resolve(msg), w, h)
  if c.step < 3 and not self.host.bottomOn then
    Ui.list({ { self:text(B.BANK_MENU, 20) or "YES", 1 }, { self:text(B.BANK_MENU, 21) or "NO", 0 } }, c.cursor, w, h)
  end
end

-- the main menu on title_upper: the CONTINUE plate and the bars, the cursor
-- the layout's own cursor_barN pose (pulsed by cur_anime), the backdrop's
-- bg_anime looping
function B:drawMenu(w, h)
  local lay = self:layout("titleUpper")
  local ox, oy, s = Text.top(w, h)
  local st = self.saved or {}
  local items = self.menuItems or {}
  if not lay then
    for i, item in ipairs(items) do
      Text.print((i == self.menuCursor and "> " or "  ") .. item, ox + 120 * s, oy + (80 + i * 24) * s, 18 * s, Text.WHITE)
    end
    return
  end
  local o = { text = {}, visible = { ["16"] = false, ["14"] = false, ["1x"] = false, ["2y"] = false } }
  -- the plate (CONTINUE) and the bars, in menu order
  local bars = {}
  local b = 1
  for i, item in ipairs(items) do
    if item == "continue" then bars[i] = B.MENU_BARS[1]
    else
      b = b + 1
      bars[i] = B.MENU_BARS[b]
    end
  end
  if items[1] ~= "continue" then o.visible.q = false end
  for k = 2, 4 do
    local used = false
    for _, bar in pairs(bars) do if bar == B.MENU_BARS[k] then used = true end end
    o.visible[B.MENU_BARS[k][1]] = used
  end
  for i, item in ipairs(items) do
    if item == "continue" then
      local pl = st.player or {}
      local name = pl.name or ((pl.female or self.host.playerFemale) and "May" or "Brendan")
      o.text.s = self:text(B.BANK_MENU, 0) or "CONTINUE"
      o.text.u = name
      o.text.y = (self.host.field and st.zone and self.host.field:zoneName(st.zone)) or ""
      o.text.w = self:text(B.BANK_MENU, 1) or "Badges:"
      o.text["18"] = tostring(type(st.badges) == "table" and #st.badges or tonumber(st.badges) or 0)
      o.text["12"] = self:text(B.BANK_MENU, 3) or "Pokédex:"
      local seen, n = {}, 0
      for _, list in ipairs({ st.party or {}, st.box or {} }) do
        for _, m in ipairs(list) do
          if type(m) == "table" and m.species and not seen[m.species] then seen[m.species] = true; n = n + 1 end
        end
      end
      o.text["1a"] = tostring(n)
      o.text["10"] = self:text(B.BANK_MENU, 5) or "Time:"
      local secs = math.floor(tonumber(st.playSeconds) or 0)
      o.text["1c"] = tostring(math.floor(secs / 3600))
      o.text["1e"] = ":"
      o.text["1g"] = ("%02d"):format(math.floor(secs / 60) % 60)
    else
        for _, e in ipairs(B.MENU_ENTRIES) do
        if e[1] == item then o.text[bars[i][2]] = (e[2] and self:text(B.BANK_MENU, e[2])) or e[3] or item end
      end
    end
  end
  if self.menuNote then
    o.visible["2y"] = true
    o.text["31"] = self.menuNote
    o.text["33"] = ""
  end
  local anims = {}
  local bg = lay:anim("title_upper_bg_anime")
  if bg then anims[#anims + 1] = { bg, (self.t * B.FPS) % math.max(1, bg.frames or 1) } end
  local bar = bars[self.menuCursor]
  local cur = bar and lay:anim(bar[3])
  if cur then anims[#anims + 1] = { cur, cur.frames or 0 } end
  local pulse = lay:anim("title_upper_cur_anime")
  if pulse then anims[#anims + 1] = { pulse, (self.t * B.FPS) % math.max(1, pulse.frames or 1) } end
  o.anims = anims
  lay:draw(ox, oy, s, o)
end

-- the name entry's top screen: nameinput_upper (mo = "Your name?", mr =
-- the name so far)
function B:drawNameTop(w, h)
  local lay = self:layout("nameUpper")
  local ox, oy, s = Text.top(w, h)
  local prompt = self.nameWarn or self:text(B.BANK_NAME, 0) or "Your name?"
  local shown = self.name
  if #self:utf8chars(self.name) < B.NAME_MAX and math.floor(self.t * 2) % 2 == 0 then shown = shown .. "_" end
  if lay then
    lay:draw(ox, oy, s, { text = { mo = prompt, mr = shown } })
  else
    Text.window(ox + 40 * s, oy + 90 * s, 320 * s, 50 * s, s)
    Text.print(shown, ox + 40 * s, oy + 104 * s, 20 * s, Text.INK, 320 * s, "center")
    Text.message(prompt, w, h)
  end
end

-- ONE SCREEN (SWAP / OFF): the keyboard takes the top screen (its 320 x
-- 240 sheet centred) and the name being typed sits in the band above its
-- rows, with the prompt
function B:drawNameSingle(w, h)
  local g = love.graphics
  local ox, oy, s = Text.top(w, h)
  g.setColor(0, 0, 0, 1)
  g.rectangle("fill", ox, oy, 400 * s, 240 * s)
  g.setColor(1, 1, 1, 1)
  self:drawKeyboard(ox + 40 * s, oy, s)
  local prompt = self.nameWarn or self:text(B.BANK_NAME, 0) or "Your name?"
  local shown = self.name
  if #self:utf8chars(self.name) < B.NAME_MAX and math.floor(self.t * 2) % 2 == 0 then shown = shown .. "_" end
  Text.window(ox + 48 * s, oy + 4 * s, 304 * s, 44 * s, s)
  Text.print(prompt, ox + 58 * s, oy + 8 * s, 11 * s, Text.INK, 284 * s)
  Text.print(shown, ox + 48 * s, oy + 22 * s, 18 * s, Text.INK, 304 * s, "center")
end

function B:drawKeyboard(x, y, scale)
  local lay = self:layout("keyboard")
  if not lay then return false end
  local o = { text = {}, visible = {} }
  for _, n in ipairs(B.KEY_HIDE) do o.visible[n] = false end
  for _, row in ipairs(B.KEYS) do
    for _, k in ipairs(row) do
      if k[2] then
        local ch = k[4]
        if ch == "delete" then o.text[k[2]] = self:text(B.BANK_NAME, 20) or "Delete"
        elseif ch == "space" then o.text[k[2]] = self:text(B.BANK_NAME, 22) or "Space"
        else o.text[k[2]] = self:keyLabel(k) end
      end
    end
  end
  lay:draw(x, y, scale, o)
  local k = B.KEYS[self.keyRow] and B.KEYS[self.keyRow][self.keyCol]
  if k then Ui.rim(lay, k[1], scale) end
  return true
end

function B:drawBottom(bw, bh)
  local g = love.graphics
  local s = bw / 320
  local stage = self.stage
  g.setColor(0, 0, 0, 1)
  g.rectangle("fill", 0, 0, bw, bh)
  g.setColor(1, 1, 1, 1)
  if self.loading then return end
  if stage == "name" and self.nameMode and not self:talking() then
    self:drawKeyboard(0, 0, s)
    return
  end
  if stage == "title" or stage == "menu" then
    local bg = self:layout("titleLower")
    if bg then
      local an = bg:anim("title_lower_bg_anime")
      bg:draw(0, 0, s, { anims = an and { { an, (self.t * B.FPS) % math.max(1, an.frames or 1) } } or nil })
    end
  end
  if stage == "title" and self.confirm and self.confirm.step < 3 then
    Ui.yesno({ { self:text(B.BANK_MENU, 20) or "YES", 1 }, { self:text(B.BANK_MENU, 21) or "NO", 0 } },
      self.confirm.cursor, bw, bh)
  elseif self.choice then
    Ui.yesno(self.choice.options, self.choice.cursor, bw, bh)
  end
end

return B
