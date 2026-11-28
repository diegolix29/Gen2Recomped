-- ORAS UI SCREENS: the game's own layouts (oras/ui/Layout.lua) for the
-- port's screens, loaded lazily from the dump once Ui.init(rom) is called.
-- Every function returns false when its layout is missing, and the caller
-- falls back to the drawn panels of oras/ui/Text.lua.
--
-- Pack map (from the dump, step 8; layout names are the game's):
--   a/0/9/4  message_win (field talk / sign / shout windows), msg_cursor
--   a/0/4/8  msg_01_lower / msg_02_lower (bottom screen while talking)
--   a/0/4/7  yesno_02_lower (bottom-screen Yes / No buttons)
--   a/1/5/3  list_menu (top-screen choice list: 4 rows, cursor, arrows)
--   a/0/1/1  menu_app (X menu)     a/0/5/4 menu_lower   a/1/1/0 touch_bar_lower
--   a/0/0/2  pokelist_*            a/0/0/0 summary (params, waza, ribbon, memo)
--   a/0/6/1  bag_*                 a/1/0/3 box_*        a/1/1/1 pasokon_menu_*
--   a/1/0/7  shop_lower            a/0/1/5 config_* (options)  a/0/7/0 report
--   a/1/0/9  tranercase_* (card)   a/0/1/9 name input   a/0/6/9 title_*
--   a/0/4/4  profile_*             a/2/0/1 language_select_*
--   a/0/2/4  menu_bar* (PokeNav)   a/2/4/3 pmn          a/2/4/6-9 navi apps
--   a/0/0/4  battle windows (msg_win, btlv_lvup, tokwin ...)
--   a/0/9/8  cursor                a/0/9/7 time_icon
--
--   Ui.init(rom)
--   Ui.message(text, w, h)                       -- the field talk window
--   Ui.list(options, cursor, w, h)               -- script menus, top screen
--   Ui.yesno(options, cursor, bw, bh)            -- bottom-screen Yes / No
--   Ui.hitYesNo(x, y) -> option index            -- touch / mouse on it
--   Ui.xmenu(labels, cursor, open, bw, bh, x, y) -- the X menu (menu_bar)
--   Ui.hitXMenu(x, y) -> button index / "close"
--   Ui.party(rows, cursor, prompt, bw, bh, x, y, moving) -- pokelist_lower
--   Ui.hitParty(x, y) -> slot index / "close"
--   Ui.bag(view, bw, bh, x, y)                   -- bag_lower (list, tabs, party)
--   Ui.bagTop(view, w, h)                        -- bag_upper (the item's window)
--   Ui.hitBag(x, y) -> {"row", i} / {"pocket", id} / "up" / "down" / "close"
--   Ui.summaryTop(v, w, h)                       -- params (top screen)
--   Ui.summaryBottom(v, bw, bh, x, y)            -- info / waza (bottom)
--   Ui.hitSummary(x, y) -> "info" / "moves" / {"move", i}
--   Ui.options(v, bw, bh, x, y) / Ui.optionsTop(desc, w, h) -- config_*
--   Ui.hitOptions(x, y) -> {"row", k} / {"left", k} / {"right", k} / "confirm" / "quit"
--   Ui.report(v, bw, bh, x, y)                   -- report_lower (save)
--   Ui.battleHud(v, w, h) / Ui.battleMessage(text, w, h)  -- btl_up01 / msg_win
--   Ui.battleCommands(cursor, bw, bh) / Ui.battleMoves(moves, cursor, bw, bh)
--   Ui.hitBattle(x, y) -> {"command", i} / {"move", i} / "back"
--   Ui.battleParty(rows, cursor, prompt, bw, bh) -- poke_list
--   Ui.battleBag(v, bw, bh)                      -- item_category / item_list / item_info
--   Ui.hitBattleMenu(x, y) -> {"slot"|"cat"|"item", i} / "prev" / "next" / "use" / "back"

local Layout = require("oras.ui.Layout")
local Text = require("oras.ui.Text")

local U = {}

U.SOURCES = {
  message = { "a/0/9/4", 0, "message_win" },
  list = { "a/1/5/3", 0, "list_menu" },
  yesno = { "a/0/4/7", 0, "yesno_02_lower" },
  menubar = { "a/0/2/4", 0, "menu_bar" },
  party = { "a/0/0/2", 1, "pokelist_lower" },
  bag = { "a/0/6/1", 0, "bag_lower" },
  bagTop = { "a/0/6/1", 0, "bag_upper" },
  sumTop = { "a/0/0/0", 1, "params" },
  sumInfo = { "a/0/0/0", 0, "info" },
  sumMoves = { "a/0/0/0", 3, "waza" },
  config = { "a/0/1/5", 0, "config_lower" },
  configTop = { "a/0/1/5", 1, "config_upper" },
  report = { "a/0/7/0", 0, "report_lower" },
  btlHud = { "a/0/0/4", 0, "btl_up01" },
  btlMsg = { "a/0/0/4", 0, "msg_win" },
  btlActions = { "a/0/0/5", 0, "action_select" },
  btlMoves = { "a/0/0/5", 1, "waza_select" },
  btlParty = { "a/0/0/5", 5, "poke_list" },
  btlBagCat = { "a/0/0/5", 12, "item_category" },
  btlBagList = { "a/0/0/5", 14, "item_list" },
  btlBagInfo = { "a/0/0/5", 13, "item_info" },
}

local rom
local cache = {}

function U.init(r)
  rom, cache = r, {}
end

function U.get(key)
  if not rom then return nil end
  local c = cache[key]
  if c ~= nil then return c or nil end
  local src = U.SOURCES[key]
  local ok, lay = false, nil
  if src then ok, lay = pcall(Layout.load, rom, src[1], src[2], src[3]) end
  cache[key] = (ok and lay) or false
  return (ok and lay) or nil
end

-- Text's size for a layout text pane of glyph height `sizeY`
function U.fontSize(sizeY)
  local font = Text.font()
  if font and font.height and font.height > 0 then return sizeY * font.lineFeed / font.height end
  return sizeY
end

-- --------------------------------------------------------- talk window

-- ORAS's field talk window: white, 360 x 60, at the bottom of the top
-- screen, two lines (panes 28 / 2a, 19 px glyphs).  The layout keeps it at
-- the screen's top-left (pane 32); the game's code moves it, as done here.
U.MESSAGE = { x = 20, y = 174, w = 360, h = 60, padX = 16, line1 = 8, line2 = 30 }

-- the other window kinds of message_win, hidden for the plain talk window:
-- 2z = signs / city / road / notice windows (slid in by other_up / down),
-- b = the speaker tail, 1w / g / q = shout (giza), 2c = thought (moko),
-- 3l = round, 1k = narration
U.MESSAGE_HIDE = { "2z", "b", "1w", "g", "2c", "3l", "1k" }

function U.message(text, w, h)
  local lay = U.get("message")
  if not lay then return false end
  local ox, oy, s = Text.top(w, h)
  local M = U.MESSAGE
  local size = U.fontSize(19)
  local lines = Text.wrap(text or "", size, M.w - 2 * M.padX)
  local line2 = nil
  if #lines >= 2 then line2 = table.concat(lines, " ", 2) end
  local visible = { d = true }
  for _, n in ipairs(U.MESSAGE_HIDE) do visible[n] = false end
  local tw = M.w - 2 * M.padX
  lay:draw(ox, oy, s, {
    visible = visible,
    at = { d = { M.x, M.y }, ["28"] = { M.x + M.padX, M.y + M.line1 }, ["2a"] = { M.x + M.padX, M.y + M.line2 } },
    size = { d = { M.w, M.h }, ["28"] = { tw, 19 }, ["2a"] = { tw, 19 } },
    text = { ["28"] = lines[1] or "", ["2a"] = line2 },
  })
  return true
end

-- -------------------------------------------------------------- list

U.LIST_ROWS = { "3", "7", "9", "b" }
U.LIST = { right = 392, bottom = 172, rowH = 20, padTop = 10, textX = 10, cursorX = -20, minW = 100 }

function U.list(options, cursor, w, h)
  local lay = U.get("list")
  if not lay or not options or #options == 0 then return false end
  local ox, oy, s = Text.top(w, h)
  local C = U.LIST
  local size = U.fontSize(19)
  local tw = 0
  for _, o in ipairs(options) do tw = math.max(tw, Text.width(o[1], size)) end
  local n = #options
  local rows = math.min(n, #U.LIST_ROWS)
  cursor = math.max(1, math.min(n, cursor or 1))
  local first = math.max(1, math.min(cursor - rows + 1, n - rows + 1))
  if cursor < first then first = cursor end
  local ww = math.max(C.minW, tw + C.textX + 20)
  local wh = rows * C.rowH + 2 * C.padTop
  local wx, wy = C.right - ww, C.bottom - wh
  local o = { visible = {}, at = { ["0"] = { wx, wy } }, size = { ["0"] = { ww, wh } }, text = {} }
  for i, pn in ipairs(U.LIST_ROWS) do
    if i <= rows then
      o.text[pn] = options[first + i - 1][1]
      o.at[pn] = { wx + C.textX, wy + C.padTop + (i - 1) * C.rowH }
      o.size[pn] = { ww - C.textX - 6, C.rowH }
    else
      o.visible[pn] = false
    end
  end
  o.at["5"] = { wx + C.cursorX, wy + C.padTop - 5 + (cursor - first) * C.rowH }
  o.visible.d = first > 1
  o.visible.f = first + rows - 1 < n
  o.at.d = { wx + ww / 2 - 8, wy - 8 }
  o.at.f = { wx + ww / 2 - 8, wy + wh - 8 }
  lay:draw(ox, oy, s, o)
  return true
end

-- ------------------------------------------------------------ yes / no

-- yesno_02_lower: pane 1n holds the message window k (text 4) and the
-- buttons x (text 0, hit box e), 13 (text 2, hit box f), 1o (text 1u, hit
-- box 1w: a third / cancel button, off screen until an animation brings it);
-- i and j are the other variants, g the speaker's face
U.YESNO_BUTTONS = { { "x", "0", "e" }, { "13", "2", "f" }, { "1o", "1u", "1w" } }

function U.yesno(options, cursor, bw, bh)
  local lay = U.get("yesno")
  if not lay or not options or #options < 2 or #options > 2 then return false end
  local s = bw / 320
  local o = { visible = { i = false, j = false, g = false, k = false, ["1o"] = false }, text = {} }
  for i, b in ipairs(U.YESNO_BUTTONS) do
    if options[i] and i <= 2 then o.text[b[2]] = options[i][1] end
  end
  lay:draw(0, 0, s, o)
  -- the picked button: the game pulses it; a pulsing white rim here
  local b = U.YESNO_BUTTONS[cursor or 1]
  U.rim(lay, b and b[1] or "x", s)
  U.yesnoShown = true
  return true
end

-- a pulsing white rim around a pane (the cursor on button screens; the
-- game pulses the button itself)
function U.rim(lay, pane, s)
  local x0, y0, x1, y1 = lay:rect(pane)
  if not x0 then return end
  local g = love.graphics
  g.push("all")
  g.setLineWidth(math.max(2, 3 * s))
  local pulse = 0.55 + 0.45 * math.abs(math.sin((love.timer and love.timer.getTime() or 0) * 3))
  g.setColor(1, 1, 1, pulse)
  g.rectangle("line", x0 - 1, y0 - 1, x1 - x0 + 2, y1 - y0 + 2, 10 * s, 10 * s)
  g.pop()
end

-- -------------------------------------------------------------- X menu

-- menu_bar (a/0/2/4): the PokeNav Plus bar of the bottom screen.  Pane 3i
-- = the bar's app icons; 16 = the menu's backdrop (pss_bg + six 160 x 50
-- frames), 3j = its six buttons, both parked 250 below the screen; the
-- game's menu_bar_menu_open lifts 16 / 3i / 3j by 250 (the bar slides off
-- the top, the buttons in from below) and shows 16 / 3j.  Buttons, in the
-- game's order (text bank 133: POKeMON, POKeDEX, BAG, <player>, SAVE,
-- OPTIONS; icons menu_icon1..6):
--   { window, label, label shadow, icon, badge, hit box }
U.XMENU_BUTTONS = {
  { "27", "c", "4x", "2d", "5j", "q" }, { "2f", "e", "5b", "2l", "5l", "r" },
  { "2n", "g", "57", "2t", "5n", "s" }, { "2v", "i", "5d", "31", "5p", "t" },
  { "33", "k", "59", "39", "5r", "u" }, { "3b", "m", "5f", "5h", "5t", "v" },
}
U.XMENU_LIFT = 250
U.XMENU_CLOSE = "3h"          -- the return button (exit icon, bottom right)

-- open: 0 (closed: the bar) .. 1 (open: the buttons); drawn into bw x bh
-- with the 320 x 240 layout scaled to the width, at (x, y)
function U.xmenu(labels, cursor, open, bw, bh, x, y)
  local lay = U.get("menubar")
  if not lay then return false end
  local s = bw / 320
  local an = lay:anim("menu_bar_menu_open")
  local e = 1 - (1 - math.max(0, math.min(1, open or 1))) ^ 3
  local lift = U.XMENU_LIFT * e
  local o = {
    anims = an and { { an, 0 } } or nil,
    pos = { ["16"] = { 0, lift }, ["3i"] = { 0, lift }, ["3j"] = { 0, lift } },
    visible = { ["16"] = true, ["3j"] = true },
    text = {},
  }
  for i, b in ipairs(U.XMENU_BUTTONS) do
    local label = labels[i]
    o.text[b[2]], o.text[b[3]] = label, label
    o.visible[b[5]] = false
    if not label then o.visible[b[1]] = false end
  end
  lay:draw(x or 0, y or 0, s, o)
  if e >= 0.999 then
    local b = U.XMENU_BUTTONS[cursor or 1]
    if b then U.rim(lay, b[1], s) end
  end
  return true
end

-- --------------------------------------------------------------- party

-- pokelist_lower (a/0/0/2 member 1): six plates in two staggered columns,
-- each { root pane, hit box, icon, held item, name, gender, "Lv." text,
-- level, HP fill (64 x 4, left origin), HP, "/", max HP, status box };
-- 9n = the prompt window (text 4e), a4 = where the return button goes
-- (the game drops its common return part there; drawn with the pack's
-- return_icon).  Not yet: the plates' material looks (plate_type_00-03:
-- normal / picked / fainted ...), HP colours, real Pokemon icons (the
-- layout's poke_icon stand-in is shown).
U.PARTY_PLATES = {
  { "0", "26", "2c", "2o", "1", "3", "30", "5", "4g", "7", "b", "9", "84" },
  { "d", "27", "2e", "2q", "e", "g", "32", "i", "4i", "k", "m", "o", "85" },
  { "q", "28", "2g", "2s", "r", "t", "34", "v", "4k", "x", "z", "11", "86" },
  { "13", "29", "2i", "2u", "14", "16", "36", "18", "4m", "1a", "1c", "1e", "87" },
  { "1g", "2a", "2k", "2w", "1h", "1j", "38", "1l", "4o", "1n", "1p", "1r", "88" },
  { "1t", "2b", "2m", "2y", "1u", "1w", "3a", "1y", "4q", "20", "22", "24", "89" },
}
U.PARTY_HIDE = { "af", "al", "8g", "8o", "8q", "91", "a2", "90" }
U.PARTY_RETURN = "a4"
U.HP_FILL_W = 64

-- rows[i] = { name, level, hp, maxHp, gender (0 male, 1 female), item }
function U.party(rows, cursor, prompt, bw, bh, x, y, moving)
  local lay = U.get("party")
  if not lay then return false end
  x, y = x or 0, y or 0
  local s = bw / 320
  local g = love.graphics
  g.push("all")
  g.setColor(0, 0, 0, 1)
  g.rectangle("fill", x, y, 320 * s, 240 * s)
  g.pop()
  local o = { visible = {}, text = {}, size = {} }
  for _, n in ipairs(U.PARTY_HIDE) do o.visible[n] = false end
  for i, P in ipairs(U.PARTY_PLATES) do
    local r = rows[i]
    if not r then
      o.visible[P[1]] = false
    else
      o.text[P[5]] = r.name
      if r.gender == 0 or r.gender == 1 then
        o.text[P[6]] = r.gender == 0 and "♂" or "♀"
        o.colour = o.colour or {}
        o.colour[P[6]] = r.gender == 0 and { 0.25, 0.55, 1, 1 } or { 1, 0.35, 0.35, 1 }
      else
        o.visible[P[6]] = false
      end
      o.visible[P[4]] = r.item and true or false
      o.text[P[7]] = "Lv."
      o.text[P[8]] = tostring(r.level)
      local frac = (r.maxHp or 0) > 0 and math.max(0, math.min(1, r.hp / r.maxHp)) or 0
      o.size[P[9]] = { U.HP_FILL_W * frac, 4 }
      o.visible[P[9]] = frac > 0
      o.text[P[10]] = tostring(r.hp)
      o.text[P[11]] = "/"
      o.text[P[12]] = tostring(r.maxHp)
    end
  end
  o.visible["9n"] = prompt ~= nil
  o.text["4e"] = prompt
  lay:draw(x, y, s, o)
  -- the return button
  local x0, y0, x1, y1 = lay:rect(U.PARTY_RETURN)
  local ret = Layout.packImage(lay.pack, "return_icon.bclim")
  if x0 and ret then
    g.push("all")
    g.setColor(1, 1, 1, 1)
    g.draw(ret.image, x0, y0, 0, (x1 - x0) / ret.w, (y1 - y0) / ret.h)
    g.pop()
  end
  if moving and U.PARTY_PLATES[moving] then
    local a0, b0, a1, b1 = lay:rect(U.PARTY_PLATES[moving][2])
    if a0 then
      g.push("all")
      g.setLineWidth(math.max(2, 3 * s))
      g.setColor(1, 0.8, 0.2, 1)
      g.rectangle("line", a0 + 2, b0 + 2, a1 - a0 - 4, b1 - b0 - 4, 10 * s, 10 * s)
      g.pop()
    end
  end
  local P = U.PARTY_PLATES[cursor or 1]
  if P and rows[cursor or 1] then U.rim(lay, P[2], s) end
  return true
end

function U.hitParty(x, y)
  local lay = cache.party
  if not lay then return nil end
  for i, P in ipairs(U.PARTY_PLATES) do
    local x0, y0, x1, y1 = lay:rect(P[2])
    if x0 and x >= x0 and x <= x1 and y >= y0 and y <= y1 then return i end
  end
  local x0, y0, x1, y1 = lay:rect(U.PARTY_RETURN)
  if x0 and x >= x0 and x <= x1 and y >= y0 and y <= y1 then return "close" end
end

-- ----------------------------------------------------------------- bag

-- bag_lower (a/0/6/1): the item list on the right -- nine 154 x 30 rows
-- (81 .. 89, 30 apart from the top edge; 81 and 89 are the scroll rows half
-- off screen, 82 .. 88 the seven shown), each { pane, text, hit box,
-- highlight (158 x 50: the cursor, shown on one row) }; the pocket tabs at
-- the top left (icons by their materials: kaifuku = Medicine, waza = TMs &
-- HMs, kinomi = Berries, taisetu = Key Items; the fifth's stand-in texture
-- is swapped for the pack's ball_icon = Items); the party column 9i (six
-- slots: icon, held item, "Lv.", level, HP frame, HP fill); 7v / 7w = the
-- list's scroll touch areas; 94 = where the return button goes.
U.BAG_ROWS = {
  { "82", "2u", "5k", "8m" }, { "83", "2y", "5l", "8o" }, { "84", "32", "5m", "8q" },
  { "85", "36", "5n", "8s" }, { "86", "3a", "5o", "8u" }, { "87", "3e", "5p", "8w" },
  { "88", "3i", "5r", "8y" },
}
U.BAG_HIDE = { "81", "89", "4w", "6g", "7x", "96", "98", "9g", "9e" }
U.BAG_TABS = { { "2c", "5s", 1 }, { "2e", "5t", 2 }, { "2g", "5u", 3 }, { "2i", "5v", 4 }, { "2k", "5w", 0 } }
U.BAG_PARTY = {
  { "5e", "3k", "4m", "6r", "6t", "48", "3w", "7r" }, { "5f", "3m", "4k", "6v", "6x", "4a", "3y", "7f" },
  { "5g", "3o", "4o", "6z", "71", "4c", "40", "7j" }, { "5h", "3q", "4q", "73", "75", "4e", "42", "7l" },
  { "5i", "3s", "4s", "77", "79", "4g", "44", "7n" }, { "5j", "3u", "4u", "7b", "7d", "4i", "46", "7p" },
}
U.BAG_RETURN = "94"

-- view = { items = { {name, count} }, first (index of the top shown row),
-- cursor, pocket (id 0-4), pockets (ids shown), party = { {level, hp,
-- maxHp, item} } }
function U.bag(view, bw, bh, x, y)
  local lay = U.get("bag")
  if not lay then return false end
  x, y = x or 0, y or 0
  local s = bw / 320
  local g = love.graphics
  g.push("all")
  g.setColor(0, 0, 0, 1)
  g.rectangle("fill", x, y, 320 * s, 240 * s)
  g.pop()
  local o = { visible = {}, text = {}, size = {}, picture = {} }
  for _, n in ipairs(U.BAG_HIDE) do o.visible[n] = false end
  -- list rows
  local items, first = view.items or {}, view.first or 1
  for k, R in ipairs(U.BAG_ROWS) do
    local it = items[first + k - 1]
    o.visible[R[1]] = it ~= nil
    o.text[R[2]] = it and it.name or nil
    o.visible[R[4]] = it ~= nil and (first + k - 1) == view.cursor
  end
  -- pocket tabs: the ones this bag shows
  local shown = {}
  for _, id in ipairs(view.pockets or {}) do shown[id] = true end
  for _, T in ipairs(U.BAG_TABS) do
    if not shown[T[3]] then o.visible[T[1]] = false end
  end
  local ball = Layout.packImage(lay.pack, "ball_icon.bclim")
  if ball then o.picture["2k"] = ball.image end
  -- party column
  local party = view.party or {}
  for i, P in ipairs(U.BAG_PARTY) do
    local m = party[i]
    if not m then
      o.visible[P[1]] = false
    else
      o.visible[P[3]] = m.item and true or false
      o.text[P[4]] = "Lv."
      o.text[P[5]] = tostring(m.level)
      local frac = (m.maxHp or 0) > 0 and math.max(0, math.min(1, m.hp / m.maxHp)) or 0
      o.size[P[8]] = { U.HP_FILL_W * frac, 4 }
      o.visible[P[8]] = frac > 0
    end
  end
  lay:draw(x, y, s, o)
  -- counts, right-aligned in their rows (the rows have one text box)
  for k, R in ipairs(U.BAG_ROWS) do
    local it = items[first + k - 1]
    local x0, y0, x1, y1 = lay:rect(R[3])
    if it and it.count and x0 then
      local pane = lay:pane(R[2])
      local col = pane and pane.top or { 0.2, 0.2, 0.2, 1 }
      local size = U.fontSize(16) * s
      Text.print("×" .. it.count, x0, y0 + (y1 - y0 - size) / 2, size, col, x1 - x0 - 8 * s, "right")
    end
  end
  -- the pocket's tab and the return button
  for _, T in ipairs(U.BAG_TABS) do
    if T[3] == view.pocket then U.rim(lay, T[1], s) end
  end
  local r0, q0, r1, q1 = lay:rect(U.BAG_RETURN)
  local ret = Layout.packImage(lay.pack, "return_icon.bclim")
  if r0 and ret then
    g.push("all")
    g.setColor(1, 1, 1, 1)
    g.draw(ret.image, r0, q0, 0, (r1 - r0) / ret.w, (q1 - q0) / ret.h)
    g.pop()
  end
  if view.target and U.BAG_PARTY[view.target] then U.rim(lay, U.BAG_PARTY[view.target][1], s) end
  return true
end

function U.hitBag(x, y)
  local lay = cache.bag
  if not lay then return nil end
  local function inside(name)
    local x0, y0, x1, y1 = lay:rect(name)
    return x0 and x >= x0 and x <= x1 and y >= y0 and y <= y1
  end
  for k, R in ipairs(U.BAG_ROWS) do if inside(R[3]) then return { "row", k } end end
  for _, T in ipairs(U.BAG_TABS) do if inside(T[2]) then return { "pocket", T[3] } end end
  if inside(U.BAG_RETURN) then return "close" end
  if inside("7v") then return "up" end
  if inside("7w") then return "down" end
end

-- bag_upper on the top screen: the pocket's banner (a6), the item's name
-- (a4), count (ao "×" + aq), description (a2); bg / bx = the TM panels
-- (type, power, accuracy ...: not filled yet, hidden)
function U.bagTop(view, w, h)
  local lay = U.get("bagTop")
  if not lay then return false end
  local ox, oy, s = Text.top(w, h)
  local it = view.items and view.items[view.cursor or 1]
  local o = { visible = { bg = false, bx = false }, text = {} }
  o.text.a6 = view.pocketName
  if it then
    o.text.a4 = it.name
    o.text.ao = "×"
    o.text.aq = it.count and tostring(it.count) or nil
    o.text.a2 = it.description
  else
    o.visible["9u"] = false
  end
  lay:draw(ox, oy, s, o)
  return true
end

-- ------------------------------------------------------------- summary

-- a/0/0/0: member 1 = params (top screen, 400 x 240), member 0 = info
-- (bottom: name, gender, level, item, markings, six page tabs w y 10 12 14
-- 16 with hit boxes 22-27, the model's place 28), member 3 = waza (bottom:
-- four move plates).  Pane roles below are read from the layout's
-- placement (labels next to values); the words are the port's until the
-- summary's text bank is found.
--
-- params: header 1m / 1o (No.), 1k / s (name), 1i + type pictures u / w;
-- stats column: 0 HP label, 4 / 2 / 6 = HP "/" max, 16 + fill 42 (scaled
-- by the game: opts.scale), 8 a / c e / g i / k m / o q = label + value;
-- 2d = the info panel (1g / 1e OT, 1q / 1s ID No., 1u / 1w Exp. Points,
-- y / 10 To next level, 12 / 14 nature, exp bar 18 + fill 1a); 2c = the
-- skills panel (ability window), hidden here.
U.SUM_STATS = { { "8", "a", "attack", "Attack" }, { "c", "e", "defense", "Defense" },
  { "g", "i", "spatk", "Sp. Atk" }, { "k", "m", "spdef", "Sp. Def" }, { "o", "q", "speed", "Speed" } }
U.SUM_PAGE_TAB = { info = "w", moves = "12" }
U.SUM_PAGE_HIT = { ["22"] = "info", ["25"] = "moves" }
-- waza: plates { plate, name, "PP", "/", PP, max PP, type picture, category picture, hit box }
U.SUM_MOVES = {
  { "c", "0", "2", "4", "6", "8", "e", "a", "1w" }, { "g", "i", "k", "m", "o", "q", "s", "u", "1x" },
  { "w", "y", "10", "12", "14", "16", "18", "1a", "1y" }, { "1c", "1e", "1g", "1i", "1k", "1m", "1o", "1q", "1z" },
}
U.SUM_MOVE_CURSOR = "24"

local function paneText(lay, pane, text, s, size, align, col)
  local x0, y0, x1, y1 = lay:rect(pane)
  if not x0 or not text then return end
  local sz = U.fontSize(size or 16) * s
  Text.print(text, x0, y0 + (y1 - y0 - sz) / 2, sz, col or { 0.2, 0.2, 0.22, 1 }, x1 - x0, align or "left")
end

-- v = { dex, name, types = {..}, level, gender, hp, maxHp, stats = {..},
-- ot, id, exp, toNext, expFrac, nature, item, moves = { {name, pp,
-- maxPp, type} }, page = "info" / "moves", moveCursor }
function U.summaryTop(v, w, h)
  local lay = U.get("sumTop")
  if not lay then return false end
  local ox, oy, s = Text.top(w, h)
  local o = { visible = { u = false, w = false, ["2c"] = false }, text = {}, scale = {}, size = {} }
  o.text["1m"], o.text["1o"] = "No.", tostring(v.dex or "")
  o.text["1k"], o.text.s = "Name", v.name
  o.text["1i"] = "Type"
  o.text["0"], o.text["4"], o.text["2"], o.text["6"] = "HP", tostring(v.hp), "/", tostring(v.maxHp)
  local frac = (v.maxHp or 0) > 0 and math.max(0, math.min(1, v.hp / v.maxHp)) or 0
  o.scale["42"] = { frac, 1 }
  for _, r in ipairs(U.SUM_STATS) do
    o.text[r[1]], o.text[r[2]] = r[4], tostring(v.stats and v.stats[r[3]] or "")
  end
  o.text["1g"], o.text["1e"] = "OT", v.ot
  o.text["1q"], o.text["1s"] = "ID No.", v.id and tostring(v.id) or "-----"
  o.text["1u"], o.text["1w"] = "Exp. Points", tostring(v.exp or 0)
  o.text.y, o.text["10"], o.text["1c"] = "To Next Lv.", tostring(v.toNext or 0), ""
  o.text["12"], o.text["14"] = "Nature", v.nature
  o.size["1a"] = { 64 * math.max(0, math.min(1, v.expFrac or 0)), 3 }
  lay:draw(ox, oy, s, o)
  -- the types where the type pictures go (the type icons are not mapped yet)
  local types = v.types or {}
  paneText(lay, "u", types[1], s, 16, "center")
  paneText(lay, "w", types[2], s, 16, "center")
  return true
end

function U.summaryBottom(v, bw, bh, x, y)
  local moves = v.page == "moves"
  local lay = U.get(moves and "sumMoves" or "sumInfo")
  if not lay then return false end
  x, y = x or 0, y or 0
  local s = bw / 320
  local g = love.graphics
  g.push("all")
  g.setColor(0.93, 0.93, 0.95, 1)
  g.rectangle("fill", x, y, 320 * s, 240 * s)
  g.pop()
  if moves then
    local o = { visible = {}, text = {}, pos = {} }
    for i, P in ipairs(U.SUM_MOVES) do
      local m = v.moves and v.moves[i]
      if not m then
        o.visible[P[1]] = false
      else
        o.text[P[2]], o.text[P[3]], o.text[P[4]] = m.name, "PP", "/"
        o.text[P[5]], o.text[P[6]] = tostring(m.pp), tostring(m.maxPp)
        o.visible[P[7]], o.visible[P[8]] = false, false
      end
    end
    local cur = U.SUM_MOVES[v.moveCursor or 1]
    local plate = cur and lay:pane(cur[1])
    if plate then o.pos[U.SUM_MOVE_CURSOR] = { plate.tx, plate.ty } end
    lay:draw(x, y, s, o)
    for i, P in ipairs(U.SUM_MOVES) do
      local m = v.moves and v.moves[i]
      if m then paneText(lay, P[7], m.type, s, 14, "center") end
    end
  else
    local o = { visible = {}, text = {} }
    o.text["0"] = v.name
    if v.gender == 0 or v.gender == 1 then
      o.text["2"] = v.gender == 0 and "♂" or "♀"
      o.colour = { ["2"] = v.gender == 0 and { 0.25, 0.55, 1, 1 } or { 1, 0.35, 0.35, 1 } }
    else
      o.visible["2"] = false
    end
    o.text["4"], o.text["6"] = "Lv.", tostring(v.level)
    o.text["8"] = v.item or "No item"
    lay:draw(x, y, s, o)
    U.rim(lay, U.SUM_PAGE_TAB.info, s)
  end
  U.sumBottom = lay
  return true
end

function U.hitSummary(x, y)
  local lay = U.sumBottom
  if not lay then return nil end
  local function inside(name)
    local x0, y0, x1, y1 = lay:rect(name)
    return x0 and x >= x0 and x <= x1 and y >= y0 and y <= y1
  end
  if lay == cache.sumMoves then
    for i, P in ipairs(U.SUM_MOVES) do if inside(P[9]) then return { "move", i } end end
    return nil
  end
  for pane, page in pairs(U.SUM_PAGE_HIT) do if inside(pane) then return page end end
end

-- ------------------------------------------------------------- options

-- config_lower (a/0/1/5 member 0): seven 320 x 30 rows 30 apart (the first
-- five on screen, 1g / 1p under the bottom bar), each { pane, label, value,
-- left arrow hit, right arrow hit, row hit, cursor bar (hidden: shown on
-- the picked row) }; title bar text 1; bottom bar buttons 4d (text 2j, hit
-- 30) and 4l (text 2g + icon, hit 31) = CONFIRM / QUIT; 1z = a message
-- overlay (hidden). config_upper (member 1): the description, lines 3 / 5.
U.OPT_ROWS = {
  { "3", "4", "5g", "20", "21", "2t", "3f" }, { "8", "9", "d", "22", "23", "2u", "3h" },
  { "p", "h", "l", "24", "25", "2v", "3j" }, { "y", "q", "u", "26", "27", "2w", "3l" },
  { "17", "z", "13", "28", "29", "2x", "3n" },
}
U.OPT_HIDE = { "1g", "1p", "1z", "2e", "4r", "3a" }
U.OPT_SHOWN = #U.OPT_ROWS

-- v = { title, rows = { {label, value} }, first, cursor (row index, or
-- #rows + 1 / + 2 for CONFIRM / QUIT), confirm, quit }
function U.options(v, bw, bh, x, y)
  local lay = U.get("config")
  if not lay then return false end
  x, y = x or 0, y or 0
  local s = bw / 320
  local o = { visible = {}, text = {} }
  for _, n in ipairs(U.OPT_HIDE) do o.visible[n] = false end
  o.text["1"] = v.title
  local rows, first = v.rows or {}, v.first or 1
  for k, R in ipairs(U.OPT_ROWS) do
    local r = rows[first + k - 1]
    if not r then
      o.visible[R[1]] = false
    else
      o.text[R[2]], o.text[R[3]] = r.label, r.value
      o.visible[R[7]] = (first + k - 1) == v.cursor
    end
  end
  o.text["2j"], o.text["2g"] = v.confirm, v.quit
  lay:draw(x, y, s, o)
  local n = #rows
  if v.cursor == n + 1 then U.rim(lay, "4d", s) elseif v.cursor == n + 2 then U.rim(lay, "4l", s) end
  return true
end

function U.hitOptions(x, y)
  local lay = cache.config
  if not lay then return nil end
  local function inside(name)
    local x0, y0, x1, y1 = lay:rect(name)
    return x0 and x >= x0 and x <= x1 and y >= y0 and y <= y1
  end
  for k, R in ipairs(U.OPT_ROWS) do
    if inside(R[4]) then return { "left", k } end
    if inside(R[5]) then return { "right", k } end
    if inside(R[6]) then return { "row", k } end
  end
  if inside("30") then return "confirm" end
  if inside("31") then return "quit" end
end

function U.optionsTop(desc, w, h)
  local lay = U.get("configTop")
  if not lay then return false end
  local ox, oy, s = Text.top(w, h)
  local lines = Text.wrap(desc or "", U.fontSize(19), 370)
  lay:draw(ox, oy, s, { text = { ["3"] = lines[1] or "", ["5"] = lines[2] and table.concat(lines, " ", 2) or "" } })
  return true
end

-- ---------------------------------------------------------------- save

-- report_lower (a/0/7/0): message window 2d (lines 29 / 2b); 18 = date
-- c, time e : i, place 14; 1k = the party (icons 0 2 4 6 8 a: the layout's
-- poke_icon stand-ins, one per member); 1m = badges (label k, count m,
-- suffix o), Pokedex (label q, count s, suffix u), play time (label w,
-- hours y : minutes 12); 1o = last saved (label 1i, date 1a, time 1c : 1g)
U.REPORT_PARTY = { "0", "2", "4", "6", "8", "a" }

-- v = { lines = {l1, l2}, place, party (count), badges, dex, playSeconds,
-- lastSaved (os.time) }
function U.report(v, bw, bh, x, y)
  local lay = U.get("report")
  if not lay then return false end
  x, y = x or 0, y or 0
  local s = bw / 320
  local o = { visible = {}, text = {} }
  local lines = v.lines or {}
  o.text["29"], o.text["2b"] = lines[1] or "", lines[2] or ""
  o.text.c, o.text.e, o.text.g, o.text.i = os.date("%Y/%m/%d"), os.date("%H"), ":", os.date("%M")
  o.text["14"] = v.place or ""
  for i, n in ipairs(U.REPORT_PARTY) do o.visible[n] = i <= (v.party or 0) end
  o.text.k, o.text.m, o.text.o = "Badges", tostring(v.badges or 0), ""
  o.text.q, o.text.s, o.text.u = "Pokédex", tostring(v.dex or 0), ""
  local t = math.floor(v.playSeconds or 0)
  o.text.w, o.text.y, o.text["10"], o.text["12"] = "Play time", tostring(math.floor(t / 3600)), ":",
    ("%02d"):format(math.floor(t / 60) % 60)
  if v.lastSaved then
    o.text["1i"] = "Last saved"
    o.text["1a"] = os.date("%Y/%m/%d", v.lastSaved)
    o.text["1c"], o.text["1e"], o.text["1g"] = os.date("%H", v.lastSaved), ":", os.date("%M", v.lastSaved)
  else
    o.visible["1o"] = false
  end
  lay:draw(x, y, s, o)
  return true
end

-- -------------------------------------------------------------- battle

-- btl_up01 (a/0/0/4, singles): the player's box 1y (bottom left, inside 3q)
-- and the foe's 2d (top right, inside 3r).  Box = { base, name plate (a
-- picture the game writes the name into: the name is printed on it here),
-- HP fill (48 x 4, left origin), level, HP text (player only), gender }.
-- 36 / 37 = the party ball rows (shown at the battle's start), hidden.
-- The name plates (2b / 2m) and the 50 x 10 status pictures (29 / 2k) hold
-- the layout's Japanese stand-ins (a drawn "ピカチュウ♀", "まひ"): the
-- game paints over them by code.  The plates are drawn at alpha 0 (their
-- rects still place the printed name), the status pictures hidden.
U.BTL_PLAYER = { base = "1z", name = "2b", fill = "21", level = "25", hp = "27", gender = "2q", exp = "23", status = "29" }
U.BTL_FOE = { base = "2e", name = "2m", fill = "2g", level = "2i", gender = "2o", status = "2k", mark = "3s" }
-- the player's box (pane 3q, layout y -102) shares the bottom strip with
-- the message window (msg_win, y -88, 64 high); the game slides it with
-- BCLAN.  Lifted here so its bottom clears the window's top (y -56)
U.BTL_PLAYER_LIFT = -36
U.BTL_FILL_W = 48
U.BTL_EXP_W = 93

local function hpColour(frac)
  if frac > 0.5 then return { 0.30, 0.85, 0.35, 1 } end
  if frac > 0.2 then return { 0.95, 0.80, 0.20, 1 } end
  return { 0.95, 0.30, 0.25, 1 }
end

-- v = { foe = {name, level, hp, maxHp, gender}, player = {.., expFrac} or
-- nil, lift = true while a window takes the top screen's bottom strip }
function U.battleHud(v, w, h)
  local lay = U.get("btlHud")
  if not lay then return false end
  local ox, oy, s = Text.top(w, h)
  local o = { visible = { ["36"] = false, ["37"] = false, ["3o"] = false, ["3m"] = false }, text = {}, size = {},
              alpha = { [U.BTL_PLAYER.name] = 0, [U.BTL_FOE.name] = 0 }, pos = {} }
  if v.lift then
    local p = lay:pane("3q")
    o.pos["3q"] = { p and p.tx or 0, U.BTL_PLAYER_LIFT }
  end
  local function box(B, m, root)
    if not m then o.visible[root] = false return end
    local frac = (m.maxHp or 0) > 0 and math.max(0, math.min(1, m.hp / m.maxHp)) or 0
    o.size[B.fill] = { U.BTL_FILL_W * frac, 4 }
    o.visible[B.fill] = frac > 0
    o.text[B.level] = tostring(m.level)
    if B.hp then o.text[B.hp] = ("%d/%d"):format(m.hp, m.maxHp) end
    if B.exp then o.size[B.exp] = { U.BTL_EXP_W * math.max(0, math.min(1, m.expFrac or 0)), 2 } end
    o.visible[B.gender] = false
    if B.status then o.visible[B.status] = false end
    if B.mark then o.visible[B.mark] = false end
  end
  box(U.BTL_PLAYER, v.player, "1y")
  box(U.BTL_FOE, v.foe, "2d")
  lay:draw(ox, oy, s, o)
  -- names on their plates, gender after them; HP fills tinted by HP
  local g = love.graphics
  local function overlay(B, m)
    if not m then return end
    local x0, y0, x1, y1 = lay:rect(B.name)
    if x0 then
      -- white with a dark drop shadow, as the game's names
      local size = U.fontSize(15) * s
      local label = m.name .. ((m.gender == 0 and " ♂") or (m.gender == 1 and " ♀") or "")
      local ty = y0 + (y1 - y0 - size) / 2
      Text.print(label, x0 + 3 * s, ty + 1 * s, size, { 0.1, 0.1, 0.12, 0.85 }, x1 - x0 + 40 * s, "left")
      Text.print(label, x0 + 2 * s, ty, size, { 1, 1, 1, 1 }, x1 - x0 + 40 * s, "left")
    end
    local f0, g0, f1, g1 = lay:rect(B.fill)
    local frac = (m.maxHp or 0) > 0 and m.hp / m.maxHp or 0
    if f0 and frac > 0 then
      -- painted, not multiplied (user 2026-11-28: the bar showed white --
      -- the multiply pass did not take); the game's bar is a flat colour
      -- with a lighter top strip
      g.push("all")
      g.setShader()
      g.setBlendMode("alpha", "alphamultiply")
      local c = hpColour(frac)
      g.setColor(c[1], c[2], c[3], 1)
      g.rectangle("fill", f0, g0, f1 - f0, g1 - g0)
      g.setColor(math.min(1, c[1] + 0.25), math.min(1, c[2] + 0.25), math.min(1, c[3] + 0.25), 1)
      g.rectangle("fill", f0, g0, f1 - f0, (g1 - g0) * 0.4)
      g.pop()
    end
  end
  overlay(U.BTL_PLAYER, v.player)
  overlay(U.BTL_FOE, v.foe)
  return true
end

-- msg_win: two 370-wide lines (eg / ee) on the bottom of the top screen
function U.battleMessage(text, w, h)
  local lay = U.get("btlMsg")
  if not lay then return false end
  local ox, oy, s = Text.top(w, h)
  local lines = Text.wrap(text or "", U.fontSize(19), 370)
  lay:draw(ox, oy, s, { text = { eg = lines[1] or "", ee = lines[2] and table.concat(lines, " ", 2) or "" } })
  return true
end

-- action_select (a/0/0/5 member 0): FIGHT = the big middle button (hit z),
-- BAG bottom left (u), POKeMON bottom right (t), RUN bottom middle (q) --
-- the order of Battle.COMMANDS.  Its labels are pictures in the layout.
-- 0 / 4 = full-screen masks over everything (fades) and 1o = the light
-- rays (additive, not drawn right without blend modes): hidden.
U.BTL_COMMANDS = { { "16", "z" }, { "v", "u" }, { "1x", "t" }, { "r", "q" } }
U.BTL_ACTION_HIDE = { "0", "4", "1o", "2" }

function U.battleCommands(cursor, bw, bh)
  local lay = U.get("btlActions")
  if not lay then return false end
  local s = bw / 320
  local o = { visible = {} }
  for _, n in ipairs(U.BTL_ACTION_HIDE) do o.visible[n] = false end
  lay:draw(0, 0, s, o)
  local c = U.BTL_COMMANDS[cursor or 1]
  if c then U.rim(lay, c[2], s) end
  U.btlBottom = lay
  return true
end

-- waza_select (member 1): four plates { plate, name, type picture, "PP",
-- PP, "/", max PP, hit box }; 2b (hit 3h) = back; the type pictures hold
-- the Normal stand-in, so the type is printed on them
U.BTL_MOVES = {
  { "7", "9", "b", "d", "f", "j", "h", "31" }, { "m", "o", "q", "s", "u", "y", "w", "35" },
  { "11", "13", "15", "17", "19", "1d", "1b", "33" }, { "1g", "1i", "1k", "1m", "1o", "1s", "1q", "36" },
}
U.BTL_MOVE_ROOTS = { "6", "l", "10", "1f" }
U.BTL_BACK = "3h"

-- moves[i] = { name, pp, maxPp, type }
function U.battleMoves(moves, cursor, bw, bh)
  local lay = U.get("btlMoves")
  if not lay then return false end
  local s = bw / 320
  local o = { visible = { ["1u"] = false, ["28"] = false, ["29"] = false, ["2m"] = false }, text = {} }
  for i, P in ipairs(U.BTL_MOVES) do
    local m = moves[i]
    if not m then
      o.visible[U.BTL_MOVE_ROOTS[i]] = false
    else
      o.text[P[2]], o.text[P[4]], o.text[P[6]] = m.name, "PP", "/"
      o.text[P[5]], o.text[P[7]] = tostring(m.pp), tostring(m.maxPp)
      o.visible[P[3]] = false
    end
  end
  lay:draw(0, 0, s, o)
  for i, P in ipairs(U.BTL_MOVES) do
    local m = moves[i]
    if m then paneText(lay, P[3], m.type, s, 14, "center", { 1, 1, 1, 1 }) end
  end
  local P = U.BTL_MOVES[cursor or 1]
  if P and moves[cursor or 1] then U.rim(lay, P[8], s) end
  U.btlBottom = lay
  return true
end

function U.hitBattle(x, y)
  local lay = U.btlBottom
  if not lay then return nil end
  local function inside(name)
    local x0, y0, x1, y1 = lay:rect(name)
    return x0 and x >= x0 and x <= x1 and y >= y0 and y <= y1
  end
  if lay == cache.btlMoves then
    for i, P in ipairs(U.BTL_MOVES) do if inside(P[8]) then return { "move", i } end end
    if inside(U.BTL_BACK) then return "back" end
    return nil
  end
  for i, c in ipairs(U.BTL_COMMANDS) do if inside(c[2]) then return { "command", i } end end
end

-- ------------------------------------------------- battle bag / party

-- poke_list (a/0/0/5 member 5): six slots in two staggered columns, each
-- { root, hit, icon, name, gender, "L", level, status picture, HP, "/",
-- max HP, HP label picture, HP frame, HP fill (top-left origin) }; 4m / 3c
-- = the prompt line, 0 (hit 7k) = back; 7b = a full-screen mask, hidden
U.BP_SLOTS = {
  { "7d", "7m", "2", "4", "6", "8", "a", "46", "c", "e", "g", "i", "k", "3u" },
  { "7e", "7o", "8f", "m", "o", "q", "s", "48", "u", "w", "y", "10", "12", "3s" },
  { "7f", "7q", "14", "16", "18", "1a", "1c", "4a", "1e", "1g", "1i", "1k", "1m", "3q" },
  { "7g", "7s", "1o", "1q", "1s", "1u", "1w", "4c", "1y", "20", "22", "24", "26", "3o" },
  { "7h", "7u", "28", "2a", "2c", "2e", "2g", "4e", "2i", "2k", "2m", "2o", "2q", "3m" },
  { "7i", "7w", "2s", "2u", "2w", "2y", "30", "4g", "32", "34", "36", "38", "3a", "3k" },
}
U.BP_HIDE = { "7b", "78", "3e", "3g", "4i" }
U.BP_FILL_W = 64

-- rows[i] = { name, level, hp, maxHp, gender }
function U.battleParty(rows, cursor, prompt, bw, bh)
  local lay = U.get("btlParty")
  if not lay then return false end
  local s = bw / 320
  local o = { visible = {}, text = {}, size = {} }
  for _, n in ipairs(U.BP_HIDE) do o.visible[n] = false end
  for i, P in ipairs(U.BP_SLOTS) do
    local r = rows[i]
    if not r then
      o.visible[P[1]] = false
    else
      o.text[P[4]] = r.name
      if r.gender == 0 or r.gender == 1 then o.text[P[5]] = r.gender == 0 and "♂" or "♀" else o.visible[P[5]] = false end
      o.text[P[6]], o.text[P[7]] = "Lv.", tostring(r.level)
      o.visible[P[8]] = false
      o.text[P[9]], o.text[P[10]], o.text[P[11]] = tostring(r.hp), "/", tostring(r.maxHp)
      local frac = (r.maxHp or 0) > 0 and math.max(0, math.min(1, r.hp / r.maxHp)) or 0
      o.size[P[14]] = { U.BP_FILL_W * frac, 4 }
      o.visible[P[14]] = frac > 0
    end
  end
  o.text["3c"] = prompt or ""
  lay:draw(0, 0, s, o)
  local P = U.BP_SLOTS[cursor or 1]
  if P and rows[cursor or 1] then U.rim(lay, P[2], s) end
  U.btlMenu = lay
  return true
end

-- item_category (member 12): four categories { root, hit, label } in the
-- game's order (HP/PP restore, Poke Balls, status restore, battle items),
-- 1t = the last used item (hidden: not tracked), 0 (hit 14) = back; k = a
-- full-screen mask, hidden.  item_list (member 14): six items a page {
-- plate, hit, name, count, "x" }, arrows 1g / 1i (hits 2c / 2e), page 1o /
-- 1s, the category's name 1k, back 0 (hit 2g).  item_info (member 13):
-- name 6, "x" 8, count a, description c, USE button 2 (text 4, hit w),
-- back m (hit y); e / o = mask and message, hidden.
U.BAG_CATS = { { "18", "v", "4" }, { "19", "z", "c" }, { "1a", "x", "a" }, { "1b", "11", "e" } }
U.BAG_ITEMS = {
  { "a", "20", "4", "8", "6" }, { "c", "22", "e", "g", "i" }, { "k", "24", "m", "o", "q" },
  { "s", "26", "u", "w", "y" }, { "10", "28", "12", "14", "16" }, { "18", "2a", "1a", "1c", "1e" },
}
U.BAG_PAGE = #U.BAG_ITEMS

-- v = { stage = "category" / "list" / "info", cursor, labels (4 category
-- names), category (its name), items = { {name, count, description} },
-- page, item (for info), use (the USE word) }
function U.battleBag(v, bw, bh)
  local s = bw / 320
  local lay, o
  if v.stage == "category" then
    lay = U.get("btlBagCat")
    if not lay then return false end
    o = { visible = { k = false, ["1t"] = false, ["6"] = false, ["8"] = false }, text = {} }
    for i, C in ipairs(U.BAG_CATS) do o.text[C[3]] = v.labels and v.labels[i] or "" end
    lay:draw(0, 0, s, o)
    local C = U.BAG_CATS[v.cursor or 1]
    if C then U.rim(lay, C[2], s) end
  elseif v.stage == "list" then
    lay = U.get("btlBagList")
    if not lay then return false end
    o = { visible = { ["1m"] = false }, text = {} }
    local page = v.page or 1
    local pages = math.max(1, math.ceil(#(v.items or {}) / U.BAG_PAGE))
    for k, P in ipairs(U.BAG_ITEMS) do
      local it = v.items and v.items[(page - 1) * U.BAG_PAGE + k]
      if not it then
        o.visible[P[1]] = false
      else
        o.text[P[3]], o.text[P[4]], o.text[P[5]] = it.name, tostring(it.count or ""), "×"
      end
    end
    o.text["1k"] = v.category or ""
    o.text["1o"], o.text["1q"], o.text["1s"] = tostring(page), "/", tostring(pages)
    o.visible["1g"], o.visible["1i"] = pages > 1, pages > 1
    lay:draw(0, 0, s, o)
    local k = ((v.cursor or 1) - 1) % U.BAG_PAGE + 1
    local P = U.BAG_ITEMS[k]
    if P and v.items and v.items[v.cursor or 1] then U.rim(lay, P[2], s) end
  else
    lay = U.get("btlBagInfo")
    if not lay then return false end
    local it = v.item or {}
    o = { visible = { e = false, o = false }, text = {} }
    o.text["6"], o.text["8"], o.text.a = it.name or "", "×", tostring(it.count or "")
    o.text.c, o.text["4"] = it.description or "", v.use or "USE"
    lay:draw(0, 0, s, o)
    U.rim(lay, "w", s)
  end
  U.btlMenu = lay
  return true
end

function U.hitBattleMenu(x, y)
  local lay = U.btlMenu
  if not lay then return nil end
  local function inside(name)
    local x0, y0, x1, y1 = lay:rect(name)
    return x0 and x >= x0 and x <= x1 and y >= y0 and y <= y1
  end
  if lay == cache.btlParty then
    for i, P in ipairs(U.BP_SLOTS) do if inside(P[2]) then return { "slot", i } end end
    if inside("7k") then return "back" end
  elseif lay == cache.btlBagCat then
    for i, C in ipairs(U.BAG_CATS) do if inside(C[2]) then return { "cat", i } end end
    if inside("14") then return "back" end
  elseif lay == cache.btlBagList then
    for k, P in ipairs(U.BAG_ITEMS) do if inside(P[2]) then return { "item", k } end end
    if inside("2c") then return "prev" end
    if inside("2e") then return "next" end
    if inside("2g") then return "back" end
  elseif lay == cache.btlBagInfo then
    if inside("w") then return "use" end
    if inside("y") then return "back" end
  end
end

function U.hitXMenu(x, y)
  local lay = cache.menubar
  if not lay then return nil end
  for i, b in ipairs(U.XMENU_BUTTONS) do
    local x0, y0, x1, y1 = lay:rect(b[6])
    if x0 and x >= x0 and x <= x1 and y >= y0 and y <= y1 then return i end
  end
  local x0, y0, x1, y1 = lay:rect(U.XMENU_CLOSE)
  if x0 and x >= x0 and x <= x1 and y >= y0 and y <= y1 then return "close" end
end

-- option under a point of the bottom screen's own space (after a draw)
function U.hitYesNo(x, y)
  local lay = cache.yesno
  if not lay then return nil end
  for i = 1, 2 do
    local x0, y0, x1, y1 = lay:rect(U.YESNO_BUTTONS[i][3])
    if x0 and x >= x0 and x <= x1 and y >= y0 and y <= y1 then return i end
  end
end

return U
