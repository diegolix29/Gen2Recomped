-- ORAS MENUS (step 8): the X menu (START) and what it opens -- party,
-- summary, bag, options, save -- also used by the battle for BAG and
-- POKEMON. Drawn in the game's font and window style (oras/ui/Text.lua) on
-- the 400 x 240 top screen (or the bottom screen, START MENU = 2ND SCREEN).
--
-- OPTIONS is built the way the Gen 4 / Gen 5 ports build theirs
-- (src/ui/Gen4Options.lua): the cartridge's own rows with its own words --
-- game text bank 93: TEXT SPEED (SLOW / NORMAL / FAST), BATTLE EFFECTS
-- (ON / OFF), BATTLE STYLE (SWITCH / SET), each with its description, and
-- CONFIRM / QUIT -- then the engine's rows (src/ui/OptionsMenu.buildRows,
-- the very rows every other generation shows) that act on this runtime,
-- then ORAS's own PLAYER. All stored in the shared options file.
--
--   local m = Menu.open(host, "field")              -- host = oras/Runtime.lua Host
--   local m = Menu.open(host, "battleBag", battle)  -- / "battleParty"
--   m:update(input) -> false once closed ; m:draw(w, h)

local Battle = require("oras.battle.Battle")
local Text = require("oras.ui.Text")
local SaveData = require("src.core.SaveData")

local M = {}
M.__index = M

M.POCKETS = { [0] = "Items", "Medicine", "TMs & HMs", "Berries", "Key Items" }
M.POCKET_ORDER = { 0, 1, 2, 3, 4 }
M.BATTLE_POCKETS = { 1, 0 }        -- medicine, then items (the balls)

local function clamp(i, n) if n <= 0 then return 1 end return (i - 1) % n + 1 end

-- ------------------------------------------------------------ options

function M.loadOptions()
  local ok, opts = pcall(SaveData.loadOptions)
  return (ok and type(opts) == "table") and opts or {}
end

function M.saveOptions(opts) pcall(SaveData.saveOptions, opts) end

-- the engine rows that act on the ORAS runtime (the rest drive the 2D
-- renderers of Gen 1-5: COLORS, GBC FX, VOID FILL, BATTLE LAYOUT ...)
M.ENGINE_ROWS = {
  stereo = true, musicVol = true, sfxVol = true, musicFilter = true,
  secondScreenMode = true, secondScreenStowed = true, secondScreenScale = true,
  gen4CameraTilt = true, gen4RenderScale = true, startMenuStyle = true,
  performance = true, videoMode = true, fpsCap = true, speed = true,
}

-- the cartridge's rows from bank 93: label line, value lines, description
-- line, the option key and the stored value of each choice
M.CARTRIDGE = {
  { key = "textSpeed", label = 3, values = { 4, 5, 6 }, desc = 7, stored = { 5, 3, 1 }, fallback = 3 },
  { key = "animations", label = 8, values = { 9, 10 }, desc = 11, stored = { true, false }, fallback = true },
  { key = "battleStyle", label = 12, values = { 13, 14 }, desc = 15, stored = { "shift", "set" }, fallback = "shift" },
}
M.FALLBACK_TEXT = { [1] = "CONFIRM", [2] = "QUIT", [3] = "TEXT SPEED", [4] = "SLOW", [5] = "NORMAL", [6] = "FAST",
  [8] = "BATTLE EFFECTS", [9] = "ON", [10] = "OFF", [12] = "BATTLE STYLE", [13] = "SWITCH", [14] = "SET" }

-- ------------------------------------------------------------ screens

local Screen = {}

function M.open(host, mode, battle)
  local self = setmetatable({ host = host, mode = mode, battle = battle, stack = {} }, M)
  if mode == "battleBag" then
    -- the battle's own bag (item_category / item_list / item_info) when
    -- the dump has it, else the field bag's screens
    local okU, Ui = pcall(require, "oras.ui.Ui")
    if okU and Ui.get("btlBagCat") then self:push(Screen.battleBag(self))
    else self:push(Screen.bag(self, M.BATTLE_POCKETS)) end
  elseif mode == "battleParty" then self:push(Screen.party(self, "switch"))
  else self:push(Screen.start(self)) end
  return self
end

function M:push(s) self.stack[#self.stack + 1] = s end
function M:pop()
  table.remove(self.stack)
  if #self.stack == 0 then self.closed = true end
end
function M:close() self.stack = {}; self.closed = true end
function M:say(text) self.note, self.noteT = text, 2.0 end

function M:update(input)
  if self.noteT then self.noteT = self.noteT - 1 / 60; if self.noteT <= 0 then self.noteT, self.note = nil, nil end end
  local top = self.stack[#self.stack]
  if not top then return false end
  -- sounds (oras/audio/Sfx.lua): a cursor move, A, B -- read from what the
  -- screen did with the input, not from the keys alone
  local before, depth = top.cursor, #self.stack
  top:update(input)
  local host = self.host
  if host and host.sfx and input then
    if input.b and (#self.stack < depth or self.closed) then host:sfx("SEQ_SE_CANCEL1")
    elseif input.a then host:sfx("SEQ_SE_DECIDE1")
    elseif top.cursor ~= before then host:sfx("SEQ_SE_SELECT1") end
  end
  return not self.closed
end

-- the bottom screen's part (the X menu's buttons), drawn before `draw`
-- each frame; `draw` then leaves that screen out
function M:drawBottom(bw, bh)
  self.bottomShown = false
  for _, sc in ipairs(self.stack) do
    sc.drewBottom = (sc.drawBottom and sc:drawBottom(bw, bh)) and true or false
    if sc.drewBottom then self.bottomShown = true end
  end
  return self.bottomShown
end

-- draw into a w x h area (the top screen's, or the 256 x 192 bottom one)
function M:draw(w, h)
  local g = love.graphics
  g.push("all")
  local ox, oy, s = Text.top(w, h)
  local L = { ox = ox, oy = oy, s = s, w = w, h = h }
  -- full screens dim the world behind them
  local top = self.stack[#self.stack]
  if top and top.full and not top.drewBottom then
    g.setColor(0.05, 0.08, 0.14, 0.82)
    g.rectangle("fill", 0, 0, w, h)
    g.setColor(1, 1, 1, 1)
  end
  -- screens already drawn on the bottom screen this frame stay off the top
  -- (a screen split over both, like the bag, draws its top half instead)
  for _, sc in ipairs(self.stack) do
    if not sc.drewBottom then sc:draw(L)
    elseif sc.drawTop then sc:drawTop(L) end
  end
  if self.note then Text.message(self.note, w, h) end
  g.pop()
  -- the bottom screen draws first every frame; a frame without it (2ND
  -- SCREEN off) draws everything up here again
  self.bottomShown = false
  for _, sc in ipairs(self.stack) do sc.drewBottom = false end
end

-- a list panel at the top screen's (x, y), `wide` across (400 x 240 units)
local function list(menu, title, rows, x, y, wide)
  local sc = { cursor = 1, rows = rows }
  function sc:update(input)
    local n = #self.rows
    if input.upPressed then self.cursor = clamp(self.cursor - 1, n) end
    if input.downPressed then self.cursor = clamp(self.cursor + 1, n) end
    if input.b then menu:pop() return end
    if input.a and self.rows[self.cursor] then self.rows[self.cursor][2]() end
  end
  function sc:draw(L)
    local s = L.s
    local bw = (wide or 130) * s
    local lh = 22 * s
    local bx = L.ox + (x or (392 - (wide or 130))) * s
    local by = L.oy + (y or 8) * s
    local bh = #self.rows * lh + 12 * s + (title and lh or 0)
    Text.panel(bx, by, bw, bh, s)
    local yy = by + 6 * s
    if title then Text.print(title, bx + 10 * s, yy + 3 * s, 13 * s, { 0.75, 0.86, 1, 1 }); yy = yy + lh end
    for i, r in ipairs(self.rows) do
      Text.row(bx + 5 * s, yy + (i - 1) * lh, bw - 10 * s, lh - 2 * s, i == self.cursor, s)
      Text.print(r[1], bx + 14 * s, yy + (i - 1) * lh + 3 * s, 14 * s, Text.WHITE)
    end
  end
  return sc
end

-- the X menu's words: game text bank 133 (0 POKeMON, 1 POKeDEX, 2 BAG,
-- 3 {VAR} = the player's name, 4 SAVE, 5 OPTIONS)
M.XMENU_FALLBACK = { [0] = "POKéMON", "POKéDEX", "BAG", "", "SAVE", "OPTIONS" }
M.XMENU_FRAMES = 8                -- the slide in / out, in 60 fps frames

function M.xmenuLabels(host)
  local words = host.menuText or {}
  local name = host.playerName or (host.playerFemale and "May" or "Brendan")
  local out = {}
  for i = 0, 5 do
    local v = words[i]
    if not v or v == "" then v = M.XMENU_FALLBACK[i] end
    v = v:gsub("{VAR[^}]*}", name)
    if v == "" then v = name end
    out[i + 1] = v
  end
  return out
end

-- THE X MENU: ORAS's bottom-screen menu (menu_bar, oras/ui/Ui.xmenu) --
-- 2 x 3 buttons that slide up over the PokeNav Plus bar; the top-screen
-- tiles only when the layout or the bottom screen is missing
function Screen.start(menu)
  local host = menu.host
  local items = {
    function() menu:push(Screen.party(menu, "field")) end,
    function() menu:say("The Pokédex isn't in the port yet.") end,
    function() menu:push(Screen.bag(menu, M.POCKET_ORDER)) end,
    function() menu:say("The Trainer Card isn't in the port yet.") end,
    function() menu:push(Screen.save(menu)) end,
    function() menu:push(Screen.options(menu)) end,
  }
  local sc = { cursor = 1, open = 0, xmenu = true }
  function sc:update(input)
    local step = 1 / M.XMENU_FRAMES
    if self.closing then
      self.open = self.open - step
      if self.open <= 0 then menu:close() end
      return
    end
    if self.open < 1 then self.open = math.min(1, self.open + step) end
    local n = #items
    local c = self.cursor
    if input.leftPressed or input.rightPressed then c = (c % 2 == 1) and c + 1 or c - 1 end
    if input.upPressed then c = clamp(c - 2, n) end
    if input.downPressed then c = clamp(c + 2, n) end
    self.cursor = c
    local pick = input.a and self.cursor or nil
    if input.tap and self.onBottom then
      local Ui = require("oras.ui.Ui")
      local hit = Ui.hitXMenu(input.tap[1], input.tap[2])
      if hit == "close" then self.closing = true return end
      if type(hit) == "number" then self.cursor, pick = hit, hit end
    end
    if input.b or input.x then self.closing = true return end
    if pick and self.open >= 1 then items[pick]() end
  end
  -- the bottom screen (Menu:drawBottom)
  function sc:drawBottom(bw, bh)
    local Ui = require("oras.ui.Ui")
    self.onBottom = Ui.xmenu(M.xmenuLabels(host), self.cursor, self.open, bw, bh)
    return self.onBottom
  end
  function sc:draw(L)
    self.onBottom = false
    local Ui = require("oras.ui.Ui")
    -- no bottom screen: the same layout in the top screen's middle
    if Ui.xmenu(M.xmenuLabels(host), self.cursor, self.open, 320 * L.s, 240 * L.s, L.ox + 40 * L.s, L.oy) then return end
    local labels = M.xmenuLabels(host)
    local s = L.s
    local tw, th = 118 * s, 52 * s
    local x0, y0 = L.ox + 400 * s - 2 * tw - 22 * s, L.oy + 14 * s
    for i, label in ipairs(labels) do
      local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
      local x, y = x0 + col * (tw + 8 * s), y0 + row * (th + 8 * s)
      Text.panel(x, y, tw, th, s)
      if i == self.cursor then Text.row(x + 4 * s, y + 4 * s, tw - 8 * s, th - 8 * s, true, s) end
      Text.print(label, x, y + th / 2 - 8 * s, 16 * s, Text.WHITE, tw, "center")
    end
  end
  return sc
end

-- ---------------------------------------------------------------- party

local function hpLine(mon) return ("%d/%d"):format(mon.hp, mon.stats.hp) end

-- purpose: "field" (summary / order), "switch" (battle), "item" (pick a target, onPick)
function Screen.party(menu, purpose, onPick)
  local host = menu.host
  local sc = { cursor = 1, full = true }
  -- the plates' rows for oras/ui/Ui.party
  local function rows()
    local out = {}
    for i, mon in ipairs(host.party) do
      out[i] = { name = Battle.name(host.data, mon), level = mon.level, hp = mon.hp, maxHp = mon.stats.hp,
                 gender = mon.gender, item = mon.item }
    end
    return out
  end
  local function prompt()
    if purpose == "item" then return "Use on which Pokémon?" end
    if sc.moving then return "Move to where?" end
    return "Choose a Pokémon."
  end
  function sc:update(input)
    local party = host.party
    local n = #party
    if n == 0 then if input.a or input.b or input.tap then menu:pop() end return end
    if input.upPressed then self.cursor = clamp(self.cursor - 2, n) end
    if input.downPressed then self.cursor = clamp(self.cursor + 2, n) end
    if input.leftPressed then self.cursor = clamp(self.cursor - 1, n) end
    if input.rightPressed then self.cursor = clamp(self.cursor + 1, n) end
    -- a tap: a plate picks it (as A on it), the return button backs out
    if input.tap and self.onBottom then
      local Ui = require("oras.ui.Ui")
      local hit
      if menu.battle then
        hit = Ui.hitBattleMenu(input.tap[1], input.tap[2])
        hit = (hit == "back" and "close") or (type(hit) == "table" and hit[1] == "slot" and hit[2]) or nil
      else
        hit = Ui.hitParty(input.tap[1], input.tap[2])
      end
      if hit == "close" then input = { b = true }
      elseif type(hit) == "number" and hit <= n then self.cursor = hit; input = { a = true } end
    end
    if self.moving and input.a then
      local a, b = self.moving, self.cursor
      party[a], party[b] = party[b], party[a]
      self.moving = nil
      return
    end
    if input.b then
      if self.moving then self.moving = nil return end
      if purpose == "switch" and menu.battle then menu.battle:cancelRequest() end
      menu:pop()
      return
    end
    if not input.a then return end
    local i = self.cursor
    if purpose == "switch" then
      menu:close()
      menu.battle:switchTo(i)
    elseif purpose == "item" then
      onPick(i)
    else
      local mon = party[i]
      menu:push(list(menu, Battle.name(host.data, mon), {
        { "SUMMARY", function() menu:pop(); menu:push(Screen.summary(menu, mon)) end },
        { "SWITCH", function() menu:pop(); sc.moving = i end },
        { "QUIT", function() menu:pop() end },
      }, 262, 120, 130))
    end
  end
  -- the bottom screen (field): the game's pokelist_lower
  function sc:drawBottom(bw, bh)
    if #host.party == 0 then self.onBottom = false return false end
    local Ui = require("oras.ui.Ui")
    -- in battle: the battle's own list (poke_list), else pokelist_lower
    if menu.battle then
      self.onBottom = Ui.battleParty(rows(), self.cursor, prompt(), bw, bh)
      return self.onBottom
    end
    self.onBottom = Ui.party(rows(), self.cursor, prompt(), bw, bh, 0, 0, self.moving)
    return self.onBottom
  end
  function sc:draw(L)
    local s = L.s
    local party = host.party
    local title = prompt()
    if #party == 0 then Text.message("You have no Pokémon.", L.w, L.h) return end
    self.onBottom = false
    -- no bottom screen (or a battle): the same layout in the top screen's
    -- middle
    if require("oras.ui.Ui").party(rows(), self.cursor, title, 320 * s, 240 * s, L.ox + 40 * s, L.oy, self.moving) then
      return
    end
    local cw, ch = 188 * s, 46 * s
    for i, mon in ipairs(party) do
      local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
      local x, y = L.ox + (8 + col * 196) * s, L.oy + (8 + row * 52) * s
      Text.panel(x, y, cw, ch, s)
      if i == self.cursor then Text.row(x + 3 * s, y + 3 * s, cw - 6 * s, ch - 6 * s, true, s) end
      Text.print((self.moving == i and "» " or "") .. Battle.name(host.data, mon), x + 10 * s, y + 5 * s, 14 * s, Text.WHITE)
      Text.print("Lv. " .. mon.level, x, y + 5 * s, 12 * s, Text.WHITE, cw - 10 * s, "right")
      Text.hp(x + 10 * s, y + 28 * s, 110 * s, 7 * s, mon.hp / mon.stats.hp)
      Text.print(mon.hp <= 0 and "FNT" or hpLine(mon), x, y + 25 * s, 12 * s, Text.WHITE, cw - 10 * s, "right")
    end
    Text.message(title, L.w, L.h)
  end
  return sc
end

function Screen.summary(menu, mon)
  local host = menu.host
  local sc = { full = true, page = "info", moveCursor = 1 }
  -- what oras/ui/Ui.summaryTop / summaryBottom draw
  local function view()
    local data = host.data
    local sp = data.pokemon[mon.species] or {}
    local nextExp = Battle.expFor(sp.growthRate, mon.level + 1)
    local thisExp = Battle.expFor(sp.growthRate, mon.level)
    local v = {
      dex = mon.species, name = Battle.name(data, mon), types = sp.types or {}, level = mon.level,
      gender = mon.gender, hp = mon.hp, maxHp = mon.stats.hp, stats = mon.stats,
      ot = host.playerName or (host.playerFemale and "May" or "Brendan"), id = host.trainerId,
      exp = mon.exp or 0, toNext = math.max(0, nextExp - (mon.exp or 0)),
      expFrac = (nextExp > thisExp) and ((mon.exp or 0) - thisExp) / (nextExp - thisExp) or 0,
      nature = host.natureName and host:natureName(mon.nature) or tostring(mon.nature),
      item = mon.item and host:itemName(mon.item) or nil,
      page = sc.page, moveCursor = sc.moveCursor, moves = {},
    }
    for i, m in ipairs(mon.moves or {}) do
      local mv = data.moves[m.id] or {}
      v.moves[i] = { name = Battle.moveName(data, m.id), pp = m.pp, maxPp = m.maxPp, type = Battle.TYPES[mv.typeId or 0] }
    end
    return v
  end
  function sc:update(input)
    -- taps: the info page's tabs, the move plates
    if input.tap and self.onBottom then
      local hit = require("oras.ui.Ui").hitSummary(input.tap[1], input.tap[2])
      if hit == "info" or hit == "moves" then self.page = hit return end
      if type(hit) == "table" and hit[1] == "move" then self.moveCursor = hit[2] return end
    end
    if input.leftPressed or input.rightPressed then
      self.page = self.page == "info" and "moves" or "info"
      return
    end
    if self.page == "moves" then
      local n = math.max(1, #(mon.moves or {}))
      if input.upPressed then self.moveCursor = clamp(self.moveCursor - 1, n) end
      if input.downPressed then self.moveCursor = clamp(self.moveCursor + 1, n) end
      if input.b then self.page = "info" end
      return
    end
    if input.a or input.b then menu:pop() end
  end
  -- the field: params on the top screen, info / waza on the bottom
  function sc:drawBottom(bw, bh)
    self.onBottom = require("oras.ui.Ui").summaryBottom(view(), bw, bh, 0, 0)
    return self.onBottom
  end
  function sc:drawTop(L)
    require("oras.ui.Ui").summaryTop(view(), L.w, L.h)
  end
  function sc:draw(L)
    local s = L.s
    self.onBottom = false
    if require("oras.ui.Ui").summaryTop(view(), L.w, L.h) then return end
    local data = host.data
    local sp = data.pokemon[mon.species] or {}
    local x, y = L.ox + 8 * s, L.oy + 8 * s
    Text.panel(x, y, 384 * s, 224 * s, s)
    Text.print(("%s   Lv. %d"):format(Battle.name(data, mon), mon.level), x + 12 * s, y + 8 * s, 17 * s, Text.WHITE)
    local lines = {
      "Type  " .. table.concat(sp.types or {}, " / "),
      "Nature  " .. (host.natureName and host:natureName(mon.nature) or tostring(mon.nature)),
      ("HP %s     Attack %d     Defense %d"):format(hpLine(mon), mon.stats.attack, mon.stats.defense),
      ("Sp. Atk %d     Sp. Def %d     Speed %d"):format(mon.stats.spatk, mon.stats.spdef, mon.stats.speed),
      ("Exp. Points %d     To next level %d"):format(mon.exp or 0,
        math.max(0, Battle.expFor(sp.growthRate, mon.level + 1) - (mon.exp or 0))),
    }
    for i, l in ipairs(lines) do Text.print(l, x + 12 * s, y + (32 + (i - 1) * 18) * s, 13 * s, Text.WHITE) end
    for i, m in ipairs(mon.moves) do
      local mv = data.moves[m.id] or {}
      local ry = y + (128 + (i - 1) * 22) * s
      Text.row(x + 8 * s, ry, 368 * s, 20 * s, false, s)
      Text.print(Battle.moveName(data, m.id), x + 16 * s, ry + 3 * s, 13 * s, Text.WHITE)
      Text.print(("%s   PP %d/%d"):format(Battle.TYPES[mv.typeId or 0] or "?", m.pp, m.maxPp), x, ry + 3 * s, 12 * s, Text.WHITE, 360 * s, "right")
    end
  end
  return sc
end

-- ------------------------------------------------------------------ bag

function Screen.bag(menu, pockets)
  local host = menu.host
  local sc = { pocket = 1, cursor = 1, full = true }
  local function items()
    local pk = pockets[sc.pocket]
    local out = {}
    for id, n in pairs(host.bag or {}) do
      local it = host.data.items and host.data.items[id]
      if n > 0 and (it and it.pocket or 0) == pk then out[#out + 1] = id end
    end
    table.sort(out)
    return out
  end
  sc.first = 1
  local ROWS = 7                         -- rows bag_lower shows
  -- what oras/ui/Ui.bag / bagTop draw
  local function view()
    local list_ = items()
    local v = { items = {}, first = sc.first, cursor = sc.cursor, pocket = pockets[sc.pocket],
                pockets = pockets, pocketName = M.POCKETS[pockets[sc.pocket]], party = {} }
    for i, id in ipairs(list_) do
      local it = host.data.items and host.data.items[id] or {}
      v.items[i] = { name = host:itemName(id), count = host.bag[id],
                     description = it.description and it.description:gsub("\n", " ") or nil }
    end
    for i, mon in ipairs(host.party or {}) do
      v.party[i] = { level = mon.level, hp = mon.hp, maxHp = mon.stats.hp, item = mon.item }
    end
    return v
  end
  local function keepShown(n)
    if sc.cursor < sc.first then sc.first = sc.cursor end
    if sc.cursor > sc.first + ROWS - 1 then sc.first = sc.cursor - ROWS + 1 end
    sc.first = math.max(1, math.min(sc.first, math.max(1, n - ROWS + 1)))
  end
  function sc:update(input)
    local list_ = items()
    if input.leftPressed then self.pocket, self.cursor, self.first = clamp(self.pocket - 1, #pockets), 1, 1 end
    if input.rightPressed then self.pocket, self.cursor, self.first = clamp(self.pocket + 1, #pockets), 1, 1 end
    -- taps on bag_lower: a row picks it (as A), a tab opens its pocket,
    -- the scroll areas scroll, the return button backs out
    if input.tap and self.onBottom then
      local hit = require("oras.ui.Ui").hitBag(input.tap[1], input.tap[2])
      if hit == "close" then input = { b = true }
      elseif hit == "up" then input = { upPressed = true }
      elseif hit == "down" then input = { downPressed = true }
      elseif type(hit) == "table" and hit[1] == "row" then
        local i = self.first + hit[2] - 1
        if list_[i] then self.cursor = i; input = { a = true } end
      elseif type(hit) == "table" and hit[1] == "pocket" then
        for k, id in ipairs(pockets) do
          if id == hit[2] then self.pocket, self.cursor, self.first = k, 1, 1 end
        end
        return
      end
    end
    list_ = items()
    local n = #list_
    if input.upPressed then self.cursor = clamp(self.cursor - 1, n) end
    if input.downPressed then self.cursor = clamp(self.cursor + 1, n) end
    keepShown(n)
    if input.b then
      if menu.battle then menu.battle:cancelRequest() end
      menu:pop()
      return
    end
    local id = list_[self.cursor]
    if not (input.a and id) then return end
    local item = host.data.items[id] or {}
    local name = host:itemName(id)
    if menu.battle then
      if Battle.BALLS[id] then
        menu:close()
        menu.battle:useItem(id, nil, host.bag, name)
      elseif Battle.healOf(item) then
        menu:push(Screen.party(menu, "item", function(i)
          menu:close()
          menu.battle:useItem(id, i, host.bag, name)
        end))
      else
        menu:say("That can't be used now.")
      end
      return
    end
    local heal = Battle.healOf(item)
    if heal then
      menu:push(Screen.party(menu, "item", function(i)
        local mon = host.party[i]
        if mon and mon.hp > 0 and mon.hp < mon.stats.hp then
          local before = mon.hp
          mon.hp = heal >= 255 and mon.stats.hp or math.min(mon.stats.hp, mon.hp + heal)
          host.bag[id] = host.bag[id] - 1
          if host.bag[id] <= 0 then host.bag[id] = nil end
          menu:pop()
          menu:say(("%s's HP was restored by %d point(s)."):format(Battle.name(host.data, mon), mon.hp - before))
        else
          menu:say("It won't have any effect.")
        end
      end))
    else
      menu:say(("%s can't be used here."):format(name))
    end
  end
  -- the field: bag_lower on the bottom screen, bag_upper on the top
  function sc:drawBottom(bw, bh)
    self.onBottom = require("oras.ui.Ui").bag(view(), bw, bh, 0, 0)
    return self.onBottom
  end
  function sc:drawTop(L)
    require("oras.ui.Ui").bagTop(view(), L.w, L.h)
  end
  function sc:draw(L)
    local s = L.s
    self.onBottom = false
    -- no bottom screen (or a battle): bag_lower in the top screen's middle
    if require("oras.ui.Ui").bag(view(), 320 * s, 240 * s, L.ox + 40 * s, L.oy) then return end
    local list_ = items()
    local x, y = L.ox + 8 * s, L.oy + 8 * s
    Text.panel(x, y, 384 * s, 162 * s, s)
    Text.print("< " .. (M.POCKETS[pockets[self.pocket]] or "?") .. " >", x, y + 6 * s, 16 * s, Text.WHITE, 384 * s, "center")
    if #list_ == 0 then Text.print("There's nothing here.", x + 16 * s, y + 40 * s, 14 * s, Text.WHITE) end
    local first = math.max(1, math.min(self.cursor - 3, #list_ - 5))
    for k = 0, 5 do
      local i = first + k
      local id = list_[i]
      if id then
        local ry = y + (32 + k * 21) * s
        Text.row(x + 8 * s, ry, 368 * s, 19 * s, i == self.cursor, s)
        Text.print(host:itemName(id), x + 18 * s, ry + 2 * s, 14 * s, Text.WHITE)
        Text.print("×" .. host.bag[id], x, ry + 2 * s, 14 * s, Text.WHITE, 360 * s, "right")
      end
    end
    local id = list_[self.cursor]
    local it = id and host.data.items[id]
    Text.message(it and it.description and it.description:gsub("\n", " ") or "", L.w, L.h)
  end
  return sc
end

-- ----------------------------------------------------------- battle bag

-- The battle's BAG as ORAS has it: four categories (HP/PP restore, Poke
-- Balls, status restore, battle items), then that category's items six to
-- a page, then the item's window with USE.  Bottom screen; drawn in the
-- top screen's middle when there is none.
M.BATTLE_CATEGORIES = { "HP/PP\nRestore", "Poké Balls", "Status\nRestore", "Battle Items" }

function Screen.battleBag(menu)
  local host, battle = menu.host, menu.battle
  local sc = { stage = "category", cat = 1, cursor = 1, full = true }
  local function inCategory(c)
    local out = {}
    for id, n in pairs(host.bag or {}) do
      local it = host.data.items and host.data.items[id] or {}
      local pocket = it.pocket or 0
      local ball, heal = Battle.BALLS[id], Battle.healOf(it)
      local hit = (c == 1 and pocket == 1 and heal) or (c == 2 and ball)
        or (c == 3 and pocket == 1 and not heal) or (c == 4 and pocket == 0 and not ball)
      if n > 0 and hit then out[#out + 1] = id end
    end
    table.sort(out)
    return out
  end
  local function view()
    local v = { stage = sc.stage, cursor = sc.cursor, labels = M.BATTLE_CATEGORIES, use = "USE" }
    if sc.stage == "category" then v.cursor = sc.cat return v end
    v.category = (M.BATTLE_CATEGORIES[sc.cat] or ""):gsub("\n", " ")
    v.items = {}
    for i, id in ipairs(inCategory(sc.cat)) do
      local it = host.data.items[id] or {}
      v.items[i] = { id = id, name = host:itemName(id), count = host.bag[id],
                     description = it.description and it.description:gsub("\n", " ") or nil }
    end
    v.page = math.floor((sc.cursor - 1) / 6) + 1
    v.item = v.items[sc.cursor]
    return v
  end
  local function use(id)
    local item = host.data.items[id] or {}
    local name = host:itemName(id)
    if Battle.BALLS[id] then
      menu:close()
      battle:useItem(id, nil, host.bag, name)
    elseif Battle.healOf(item) then
      menu:push(Screen.party(menu, "item", function(i)
        menu:close()
        battle:useItem(id, i, host.bag, name)
      end))
    else
      menu:say("That can't be used now.")
    end
  end
  function sc:update(input)
    if input.tap and self.onBottom then
      local hit = require("oras.ui.Ui").hitBattleMenu(input.tap[1], input.tap[2])
      if hit == "back" then input = { b = true }
      elseif hit == "use" then input = { a = true }
      elseif hit == "prev" then input = { leftPressed = true }
      elseif hit == "next" then input = { rightPressed = true }
      elseif type(hit) == "table" and hit[1] == "cat" then self.cat = hit[2]; input = { a = true }
      elseif type(hit) == "table" and hit[1] == "item" then
        local i = (math.floor((self.cursor - 1) / 6)) * 6 + hit[2]
        if inCategory(self.cat)[i] then self.cursor = i; input = { a = true } end
      end
    end
    if self.stage == "category" then
      if input.upPressed or input.downPressed then self.cat = (self.cat <= 2) and self.cat + 2 or self.cat - 2 end
      if input.leftPressed or input.rightPressed then self.cat = (self.cat % 2 == 1) and self.cat + 1 or self.cat - 1 end
      if input.b then battle:cancelRequest(); menu:pop() return end
      if input.a then self.stage, self.cursor = "list", 1 end
    elseif self.stage == "list" then
      local list = inCategory(self.cat)
      local n = #list
      if input.upPressed then self.cursor = clamp(self.cursor - 2, n) end
      if input.downPressed then self.cursor = clamp(self.cursor + 2, n) end
      if input.leftPressed then self.cursor = clamp(self.cursor - 6, n) end
      if input.rightPressed then self.cursor = clamp(self.cursor + 6, n) end
      if input.b then self.stage = "category" return end
      if input.a and list[self.cursor] then self.stage = "info" end
    else
      if input.b then self.stage = "list" return end
      local id = inCategory(self.cat)[self.cursor]
      if input.a and id then use(id) end
    end
  end
  function sc:drawBottom(bw, bh)
    self.onBottom = require("oras.ui.Ui").battleBag(view(), bw, bh)
    return self.onBottom
  end
  function sc:draw(L)
    local s = L.s
    self.onBottom = false
    local g = love.graphics
    g.push()
    g.translate(L.ox + 40 * s, L.oy)
    local ok = require("oras.ui.Ui").battleBag(view(), 320 * s, 240 * s)
    g.pop()
    if not ok then Text.message("The bag can't be shown.", L.w, L.h) end
  end
  return sc
end

-- ----------------------------------------------------------------- save

-- SAVE: the game's report screen (report_lower, oras/ui/Ui.report) on the
-- bottom -- place, party, badges, Pokedex, play time, last saved -- with
-- the question in its window and Yes / No in the game's list window on the
-- top screen; then "Saving..." for half a second and the result.  The
-- words are the port's until the report's text bank is found.
M.SAVE_FRAMES = 30

function Screen.save(menu)
  local host = menu.host
  local name = host.playerName or (host.playerFemale and "May" or "Brendan")
  local sc = { state = "ask", cursor = 1, t = 0 }
  local options = { { "Yes" }, { "No" } }
  local function view()
    local f = host.field
    local seen, dex = {}, 0
    for _, group in ipairs({ host.party or {}, host.box or {} }) do
      for _, mon in pairs(group) do
        if type(mon) == "table" and mon.species and not seen[mon.species] then seen[mon.species], dex = true, dex + 1 end
      end
    end
    local info = love.filesystem.getInfo(host:storyFile())
    local lines
    if sc.state == "ask" then lines = { "Would you like to save the game?" }
    elseif sc.state == "saving" then lines = { "Saving...", "Don't turn off the power." }
    elseif sc.ok then lines = { name .. " saved the game." }
    else lines = { "The game could not be saved." } end
    return {
      lines = lines, place = f and f.zone and f:zoneName(f.zone) or "",
      party = #(host.party or {}), badges = host.badges or 0, dex = dex,
      playSeconds = host.playSeconds, lastSaved = info and info.modtime,
    }
  end
  function sc:update(input)
    if self.state == "ask" then
      if input.upPressed or input.downPressed then self.cursor = 3 - self.cursor end
      if input.b or (input.a and self.cursor == 2) then menu:pop() return end
      if input.a then self.state, self.t = "saving", 0 end
    elseif self.state == "saving" then
      self.t = self.t + 1
      if self.t >= M.SAVE_FRAMES then
        self.ok = pcall(host.saveStory, host)
        self.state = "done"
      end
    elseif input.a or input.b or input.tap then
      menu:pop()
    end
  end
  function sc:drawBottom(bw, bh)
    self.onBottom = require("oras.ui.Ui").report(view(), bw, bh, 0, 0)
    return self.onBottom
  end
  local function drawChoice(L)
    if sc.state ~= "ask" then return end
    local Ui = require("oras.ui.Ui")
    if Ui.list(options, sc.cursor, L.w, L.h) then return end
    local s = L.s
    local x, y = L.ox + 300 * s, L.oy + 110 * s
    Text.panel(x, y, 90 * s, 54 * s, s)
    for i, o in ipairs(options) do
      Text.row(x + 5 * s, y + (6 + (i - 1) * 22) * s, 80 * s, 20 * s, i == sc.cursor, s)
      Text.print(o[1], x + 14 * s, y + (9 + (i - 1) * 22) * s, 14 * s, Text.WHITE)
    end
  end
  function sc:drawTop(L) drawChoice(L) end
  function sc:draw(L)
    local s = L.s
    self.onBottom = false
    local v = view()
    if not require("oras.ui.Ui").report(v, 320 * s, 240 * s, L.ox + 40 * s, L.oy) then
      Text.message(table.concat(v.lines, " "), L.w, L.h)
    end
    drawChoice(L)
  end
  return sc
end

-- -------------------------------------------------------------- options

function Screen.options(menu)
  local host = menu.host
  local words = host.optionText or {}
  local function word(i) local v = words[i]; return (v and v ~= "") and v or M.FALLBACK_TEXT[i] or "" end
  local opts = host.options or M.loadOptions()
  local sc = { cursor = 1, full = true, scroll = 0 }
  local rows = {}
  -- the cartridge's rows
  for _, c in ipairs(M.CARTRIDGE) do
    rows[#rows + 1] = {
      label = word(c.label), desc = words[c.desc],
      value = function()
        local cur = opts[c.key]
        if cur == nil then cur = c.fallback end
        for i, v in ipairs(c.stored) do if v == cur then return word(c.values[i]) end end
        return word(c.values[1])
      end,
      step = function(d)
        local cur = opts[c.key]
        if cur == nil then cur = c.fallback end
        local at = 1
        for i, v in ipairs(c.stored) do if v == cur then at = i end end
        opts[c.key] = c.stored[clamp(at + d, #c.stored)]
      end,
    }
  end
  -- the engine's rows (the same list Gen 1-5 show), those that act here
  local okR, engine = pcall(function() return require("src.ui.OptionsMenu").buildRows(host) end)
  for _, r in ipairs(okR and engine or {}) do
    if M.ENGINE_ROWS[r.id] then
      rows[#rows + 1] = {
        label = tostring(r.label),
        value = function()
          local ok, v = pcall(r.value, host)
          return ok and tostring(v) or "--"
        end,
        step = function(d) pcall(r.step, host, d) end,
      }
    end
  end
  -- ORAS's own
  rows[#rows + 1] = {
    label = "PLAYER",
    value = function() return opts.orasPlayer == "female" and "MAY" or "BRENDAN" end,
    step = function() opts.orasPlayer = opts.orasPlayer == "female" and "male" or "female" end,
  }
  local n = #rows + 2   -- + CONFIRM, QUIT
  sc.first = 1
  -- what oras/ui/Ui.options draws (config_lower shows five rows)
  local function view()
    local v = { title = word(0) ~= "" and word(0) or "OPTIONS", rows = {}, first = sc.first, cursor = sc.cursor,
                confirm = word(1), quit = word(2) }
    for i, r in ipairs(rows) do v.rows[i] = { label = r.label, value = r.value() } end
    return v
  end
  function sc:update(input)
    -- taps on config_lower: arrows step a row, a row picks it, the bottom
    -- buttons confirm / quit
    if input.tap and self.onBottom then
      local hit = require("oras.ui.Ui").hitOptions(input.tap[1], input.tap[2])
      if hit == "confirm" then self.cursor = #rows + 1; input = { a = true }
      elseif hit == "quit" then self.cursor = #rows + 2; input = { a = true }
      elseif type(hit) == "table" and rows[self.first + hit[2] - 1] then
        self.cursor = self.first + hit[2] - 1
        if hit[1] == "left" then input = { leftPressed = true }
        elseif hit[1] == "right" then input = { rightPressed = true }
        else return end
      end
    end
    if input.upPressed then self.cursor = clamp(self.cursor - 1, n) end
    if input.downPressed then self.cursor = clamp(self.cursor + 1, n) end
    -- keep the picked row among the five shown
    local shown = require("oras.ui.Ui").OPT_SHOWN
    if self.cursor <= #rows then
      if self.cursor < self.first then self.first = self.cursor end
      if self.cursor > self.first + shown - 1 then self.first = self.cursor - shown + 1 end
    end
    local r = rows[self.cursor]
    local d = (input.rightPressed and 1) or (input.leftPressed and -1) or (input.a and r and 1) or 0
    if r and d ~= 0 then
      r.step(d)
      if host.applyOptions then host:applyOptions(opts) end
    end
    local confirm = (input.a and self.cursor == #rows + 1)
    local quit = input.b or (input.a and self.cursor == #rows + 2)
    if confirm then
      M.saveOptions(opts)
      menu:pop()
    elseif quit then
      -- QUIT: the options as they were saved
      if host.applyOptions then host:applyOptions(M.loadOptions()) end
      menu:pop()
    end
  end
  -- the field: config_lower on the bottom screen, config_upper (the
  -- picked row's description) on the top
  function sc:drawBottom(bw, bh)
    self.onBottom = require("oras.ui.Ui").options(view(), bw, bh, 0, 0)
    return self.onBottom
  end
  function sc:drawTop(L)
    local r = rows[self.cursor]
    require("oras.ui.Ui").optionsTop(r and r.desc and r.desc:gsub("\n", " ") or "", L.w, L.h)
  end
  function sc:draw(L)
    local s = L.s
    self.onBottom = false
    if require("oras.ui.Ui").options(view(), 320 * s, 240 * s, L.ox + 40 * s, L.oy) then return end
    local x, y = L.ox + 8 * s, L.oy + 8 * s
    local visible = 7
    if self.cursor - self.scroll > visible then self.scroll = self.cursor - visible end
    if self.cursor - self.scroll < 1 then self.scroll = self.cursor - 1 end
    Text.panel(x, y, 384 * s, 166 * s, s)
    for k = 1, visible do
      local i = self.scroll + k
      local ry = y + (6 + (k - 1) * 22) * s
      local r = rows[i]
      local label = r and r.label or (i == #rows + 1 and word(1)) or (i == #rows + 2 and word(2)) or nil
      if label then
        Text.row(x + 6 * s, ry, 372 * s, 20 * s, i == self.cursor, s)
        Text.print(label, x + 16 * s, ry + 3 * s, 14 * s, Text.WHITE)
        if r then Text.print("< " .. r.value() .. " >", x, ry + 3 * s, 14 * s, Text.WHITE, 366 * s, "right") end
      end
    end
    local r = rows[self.cursor]
    Text.message(r and r.desc and r.desc:gsub("\n", " ") or "", L.w, L.h)
  end
  return sc
end

return M
