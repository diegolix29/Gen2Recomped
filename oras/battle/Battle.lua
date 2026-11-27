-- ORAS BATTLE CORE (step 7, first slice): one Pokemon against one, Gen 6
-- rules, no drawing. oras/gfx/BattleScene.lua draws it; oras/Runtime.lua
-- feeds it input and hands the result back to the script that started it.
--
-- Data is the importer's own (data/generated pokemon / moves, oras/Extract):
-- species records (baseStats, types, typeIds, learnset, growthRate, baseExp)
-- and move records (typeId, category, power, accuracy, pp, priority, hits,
-- statChanges, recoil (+ drain / - recoil %), heal, target).
--
-- Rules kept so far: Gen 3+ stats (IVs, EVs, natures), the Gen 6 damage
-- formula (STAB 1.5, criticals 1.5 at 1/16, random 85-100 %, burn left
-- out), the Gen 6 type chart (Fairy), stat stages -6..+6 incl. accuracy /
-- evasion, priority then Speed, multi-hit, drain / recoil, PP, experience
-- (b * L / 7) and level-up with new moves. Not yet: status conditions,
-- abilities, held items, switching, the bag, catching, trainers, doubles.
--
--   local b = Battle.new(data, playerParty, foeMon, { noRun = true })
--   b:update(input)   -- input = { a, b, upPressed, downPressed, ... }
--   b.text, b.menu, b.done, b.result ("win" / "lose" / "run")

local B = {}
B.__index = B

-- ------------------------------------------------------------ type chart
-- Gen 6, attacker rows by defender columns in G.TYPES order (oras/data/
-- Gen6Data.lua): 0 none, h half, . neutral, 2 double
B.TYPES = { [0] = "NORMAL", "FIGHTING", "FLYING", "POISON", "GROUND", "ROCK", "BUG", "GHOST", "STEEL",
  "FIRE", "WATER", "GRASS", "ELECTRIC", "PSYCHIC", "ICE", "DRAGON", "DARK", "FAIRY" }
local CHART = {
  [0] = ".....h.0h.........",
  "2.hh.2h02....h2.2h",
  ".2...h2.h..2h.....",
  "...hhh.h0..2.....2",
  "..02.2h.22.h2.....",
  ".h2.h.2.h2....2...",
  ".hhh...hhh.2.2..2h",
  "0......2.....2..h.",
  ".....2..hhh.h.2..2",
  ".....h2.2hh2..2h..",
  "....22...2hh...h..",
  "..hh22h.hh2h...h..",
  "..2.0.....2hh..h..",
  ".2.2....h....h..0.",
  "..2.2...hhh2..h2..",
  "........h......2.0",
  ".h.....2.....2..hh",
  ".2.h....hh.....22.",
}
local CELL = { ["0"] = 0, h = 0.5, ["."] = 1, ["2"] = 2 }

function B.effectiveness(moveType, defTypeIds)
  local row = CHART[moveType or 0]
  if not row then return 1 end
  local m, seen = 1, {}
  for _, t in ipairs(defTypeIds or {}) do
    if not seen[t] then
      seen[t] = true
      m = m * (CELL[row:sub(t + 1, t + 1)] or 1)
    end
  end
  return m
end

-- ------------------------------------------------------------ Pokemon

-- natures 0..24: raised = floor(n / 5), lowered = n % 5, over
-- Attack, Defense, Speed, Sp. Atk, Sp. Def (the same is neutral)
B.NATURE_STATS = { "attack", "defense", "speed", "spatk", "spdef" }
B.STATS = { "hp", "attack", "defense", "spatk", "spdef", "speed" }

function B.expFor(rate, n)
  if n <= 1 then return 0 end
  local n3 = n * n * n
  if rate == "FAST" then return math.floor(4 * n3 / 5)
  elseif rate == "MEDIUM_SLOW" then return math.floor(6 / 5 * n3 - 15 * n * n + 100 * n - 140)
  elseif rate == "SLOW" then return math.floor(5 * n3 / 4)
  elseif rate == "ERRATIC" then
    if n <= 50 then return math.floor(n3 * (100 - n) / 50)
    elseif n <= 68 then return math.floor(n3 * (150 - n) / 100)
    elseif n <= 98 then return math.floor(n3 * math.floor((1911 - 10 * n) / 3) / 500)
    else return math.floor(n3 * (160 - n) / 100) end
  elseif rate == "FLUCTUATING" then
    if n <= 15 then return math.floor(n3 * (math.floor((n + 1) / 3) + 24) / 50)
    elseif n <= 36 then return math.floor(n3 * (n + 14) / 50)
    else return math.floor(n3 * (math.floor(n / 2) + 32) / 50) end
  end
  return n3
end

local function natureMod(nature, stat)
  local up, down = math.floor(nature / 5) + 1, nature % 5 + 1
  if up == down then return 1 end
  if B.NATURE_STATS[up] == stat then return 1.1 end
  if B.NATURE_STATS[down] == stat then return 0.9 end
  return 1
end

function B.calcStats(data, mon)
  local sp = data.pokemon[mon.species] or {}
  local base = sp.baseStats or {}
  local st = {}
  for _, k in ipairs(B.STATS) do
    local core = math.floor((2 * (base[k] or 50) + (mon.ivs[k] or 0) + math.floor((mon.evs[k] or 0) / 4)) * mon.level / 100)
    if k == "hp" then st.hp = core + mon.level + 10
    else st[k] = math.floor((core + 5) * natureMod(mon.nature or 0, k)) end
  end
  mon.stats = st
  return st
end

-- the four most recent level-up moves at or below the level
function B.movesAt(data, species, level)
  local sp = data.pokemon[species] or {}
  local list = {}
  for _, e in ipairs(sp.learnset or {}) do
    if e.level <= level then
      local dup = false
      for _, m in ipairs(list) do if m == e.move then dup = true end end
      if not dup then list[#list + 1] = e.move end
    end
  end
  while #list > 4 do table.remove(list, 1) end
  local out = {}
  for i, id in ipairs(list) do
    local mv = data.moves[id] or {}
    out[i] = { id = id, pp = mv.pp or 10, maxPp = mv.pp or 10 }
  end
  return out
end

-- a new Pokemon: random IVs / nature, level-up moves, full HP
function B.newMon(data, species, level, opts)
  opts = opts or {}
  local rnd = opts.random or math.random
  local mon = { species = species, form = opts.form or 0, level = level, ivs = {}, evs = {},
                nature = opts.nature or rnd(0, 24) }
  for _, k in ipairs(B.STATS) do mon.ivs[k], mon.evs[k] = rnd(0, 31), 0 end
  local sp = data.pokemon[species] or {}
  mon.exp = B.expFor(sp.growthRate, level)
  mon.moves = B.movesAt(data, species, level)
  B.calcStats(data, mon)
  mon.hp = mon.stats.hp
  return mon
end

function B.name(data, mon)
  local sp = data.pokemon[mon.species]
  return sp and sp.name or ("#" .. tostring(mon.species))
end

function B.moveName(data, id)
  local mv = data.moves[id]
  return mv and mv.name or ("move " .. tostring(id))
end

-- ------------------------------------------------------------ battle

-- stat ids in move records: 1 Atk 2 Def 3 SpA 4 SpD 5 Spe 6 Acc 7 Eva 8 all
B.STAGE_STAT = { "attack", "defense", "spatk", "spdef", "speed", "accuracy", "evasion" }
B.STAT_LABEL = { attack = "Attack", defense = "Defense", spatk = "Sp. Atk", spdef = "Sp. Def",
                 speed = "Speed", accuracy = "accuracy", evasion = "evasiveness" }
B.TARGET_USER = 7

local function side(mon, foe)
  return { mon = mon, foe = foe, stages = { attack = 0, defense = 0, spatk = 0, spdef = 0, speed = 0, accuracy = 0, evasion = 0 } }
end

-- a trainer's team from the trainer data (data/generated trainers: party
-- { species, form, level, difficulty, moves }, hasMoves): IVs are the
-- difficulty scaled to 0-31; given moves when the record has them, else the
-- level-up ones
function B.trainerTeam(data, tr)
  local team = {}
  for _, pm in ipairs(tr.party or {}) do
    local iv = math.floor((pm.difficulty or 0) * 31 / 255)
    local mon = B.newMon(data, pm.species, pm.level or 5, { form = pm.form, random = function(a, b)
      if a == 0 and b == 31 then return iv end
      return math.random(a, b)
    end })
    if tr.hasMoves then
      local given = {}
      for _, id in ipairs(pm.moves or {}) do
        if id and id > 0 then
          local mv = data.moves[id] or {}
          given[#given + 1] = { id = id, pp = mv.pp or 10, maxPp = mv.pp or 10 }
        end
      end
      if #given > 0 then mon.moves = given end
    end
    team[#team + 1] = mon
  end
  return team
end

-- foeMon: the wild Pokemon, or nil with opts.trainer = { name, className,
-- team = { mons } }
function B.new(data, party, foeMon, opts)
  local self = setmetatable({}, B)
  self.data, self.party, self.opts = data, party, opts or {}
  self.random = self.opts.random or math.random
  self.trainer = self.opts.trainer
  self.anims = {}
  local lead
  for _, m in ipairs(party) do if m.hp > 0 then lead = m break end end
  self.player = side(lead, false)
  self.queue = {}
  self.cursor, self.moveCursor = 1, 1
  local tr = self.trainer
  if tr then
    foeMon = tr.team[1]
    self.foe = side(foeMon, true)
    self:say(("You are challenged by %s!"):format(self:trainerName()))
    if foeMon then self:say(("%s sent out %s!"):format(self:trainerName(), B.name(data, foeMon)),
                            function() self:cry(self.foe) end) end
  else
    self.foe = side(foeMon, true)
    self:say(("A wild %s appeared!"):format(B.name(data, foeMon)), function() self:cry(self.foe) end)
  end
  if not foeMon then self:finish("win") return self end
  if lead then self:say(("Go! %s!"):format(B.name(data, lead)), function() self:cry(self.player) end)
  else self:finish("lose") end
  return self
end

function B:trainerName()
  local tr = self.trainer
  if not tr then return "" end
  return ((tr.className and tr.className ~= "") and (tr.className .. " ") or "") .. (tr.name or "")
end

-- what the screen plays: { side = "player" / "foe", kind = "physical" /
-- "special" / "damage" / "faint" / "appear" }, taken by the view
function B:cue(sd, kind, move)
  self:act(function()
    self.anims[#self.anims + 1] = { side = sd.foe and "foe" or "player", kind = kind, mon = sd.mon, move = move }
  end)
end

-- a side's Pokemon cries now (called from a line's `fn`, when it shows)
function B:cry(sd)
  if sd and sd.mon then
    self.anims[#self.anims + 1] = { side = sd.foe and "foe" or "player", kind = "cry", mon = sd.mon }
  end
end

-- messages play one by one (A advances); `fn` runs when its line shows
function B:say(text, fn) self.queue[#self.queue + 1] = { text = text, fn = fn } end
function B:act(fn) self.queue[#self.queue + 1] = { fn = fn } end

function B:finish(result)
  self:act(function() self.done, self.result = true, result end)
end

local function stageMult(s)
  if s >= 0 then return (2 + s) / 2 end
  return 2 / (2 - s)
end
local function accMult(s)
  if s >= 0 then return (3 + s) / 3 end
  return 3 / (3 - s)
end

function B:stat(sd, k)
  return math.max(1, math.floor(sd.mon.stats[k] * stageMult(sd.stages[k] or 0)))
end

function B:who(sd)
  local n = B.name(self.data, sd.mon)
  if not sd.foe then return n end
  return (self.trainer and "The opposing " or "The wild ") .. n
end

function B:changeStage(sd, statId, amount)
  local list = statId == 8 and { 1, 2, 3, 4, 5 } or { statId }
  for _, id in ipairs(list) do
    local k = B.STAGE_STAT[id]
    if k then
      local cur = sd.stages[k]
      local nxt = math.max(-6, math.min(6, cur + amount))
      local label = B.STAT_LABEL[k]
      if nxt == cur then
        self:say(("%s's %s won't go any %s!"):format(self:who(sd), label, amount > 0 and "higher" or "lower"))
      else
        local word = math.abs(amount) >= 3 and "drastically " or (math.abs(amount) == 2 and "sharply " or "")
        self:say(("%s's %s %s%s!"):format(self:who(sd), label, word, amount > 0 and "rose" or "fell"),
          function() sd.stages[k] = nxt end)
      end
    end
  end
end

function B:damage(att, def, mv, crit)
  local physical = mv.category == "physical"
  local a = self:stat(att, physical and "attack" or "spatk")
  local d = self:stat(def, physical and "defense" or "spdef")
  -- a critical ignores the attacker's drops and the defender's boosts
  if crit then
    a = math.max(a, att.mon.stats[physical and "attack" or "spatk"])
    d = math.min(d, def.mon.stats[physical and "defense" or "spdef"])
  end
  local L = att.mon.level
  local dmg = math.floor(math.floor(math.floor(2 * L / 5 + 2) * mv.power * a / d) / 50) + 2
  if crit then dmg = math.floor(dmg * 1.5) end
  dmg = math.floor(dmg * self.random(85, 100) / 100)
  local sp = self.data.pokemon[att.mon.species] or {}
  for _, t in ipairs(sp.typeIds or {}) do
    if t == mv.typeId then dmg = math.floor(dmg * 1.5); break end
  end
  local defSp = self.data.pokemon[def.mon.species] or {}
  local eff = B.effectiveness(mv.typeId, defSp.typeIds)
  dmg = math.floor(dmg * eff)
  if eff > 0 then dmg = math.max(1, dmg) end
  return dmg, eff
end

function B:hpTo(sd, hp)
  self:act(function() sd.mon.hp = math.max(0, math.min(sd.mon.stats.hp, hp)) end)
end

-- one Pokemon uses one move (the queue plays it out)
function B:use(att, def, slot)
  local m = att.mon.moves[slot]
  local mv = self.data.moves[m.id] or {}
  m.pp = math.max(0, m.pp - 1)
  self:cue(att, mv.category == "special" and "special" or "physical", m.id)
  self:say(("%s used %s!"):format(self:who(att), B.moveName(self.data, m.id)))
  local selfTarget = mv.target == B.TARGET_USER
  -- accuracy (0 / 101 = never misses)
  local acc = mv.accuracy or 0
  if acc > 0 and acc <= 100 and not selfTarget then
    local stage = math.max(-6, math.min(6, att.stages.accuracy - def.stages.evasion))
    if self.random(1, 100) > acc * accMult(stage) then
      self:say(("%s's attack missed!"):format(self:who(att)))
      return
    end
  end
  local hp = def.mon.hp
  if (mv.power or 0) > 0 and mv.category ~= "status" then
    local eff = B.effectiveness(mv.typeId, (self.data.pokemon[def.mon.species] or {}).typeIds)
    if eff == 0 then
      self:say(("It doesn't affect %s..."):format(self:who(def):gsub("^The", "the")))
      return
    end
    local hits = 1
    if (mv.hitsMax or 0) > 1 then hits = self.random(math.max(1, mv.hitsMin or 2), mv.hitsMax) end
    local total, n = 0, 0
    for _ = 1, hits do
      if hp <= 0 then break end
      local crit = self.random(1, 16) == 1
      local dmg = self:damage(att, def, mv, crit)
      dmg = math.min(dmg, hp)
      hp = hp - dmg
      total, n = total + dmg, n + 1
      self:cue(def, "damage")
      self:hpTo(def, hp)
      if crit then self:say("A critical hit!") end
    end
    if eff > 1 then self:say("It's super effective!")
    elseif eff < 1 then self:say("It's not very effective...") end
    if hits > 1 then self:say(("Hit %d time(s)!"):format(n)) end
    -- drain (+) / recoil (-), percent of the damage dealt
    local r = mv.recoil or 0
    if r > 0 and total > 0 then
      self:hpTo(att, att.mon.hp + math.max(1, math.floor(total * r / 100)))
      self:say(("%s had its energy drained!"):format(self:who(def)))
    elseif r < 0 and total > 0 then
      self:hpTo(att, att.mon.hp - math.max(1, math.floor(total * -r / 100)))
      self:say(("%s was damaged by the recoil!"):format(self:who(att)))
    end
  elseif (mv.heal or 0) > 0 and selfTarget then
    if att.mon.hp >= att.mon.stats.hp then
      self:say(("%s's HP is full!"):format(self:who(att)))
    else
      self:hpTo(att, att.mon.hp + math.floor(att.mon.stats.hp * mv.heal / 100))
      self:say(("%s's HP was restored."):format(self:who(att)))
    end
  end
  -- stat changes: always for status moves, `chance` % for damaging ones
  if hp > 0 or selfTarget then
    for _, sc in ipairs(mv.statChanges or {}) do
      if (sc.stat or 0) > 0 and (sc.amount or 0) ~= 0 then
        local chance = sc.chance or 0
        if mv.category == "status" or chance == 0 or self.random(1, 100) <= chance then
          if mv.category ~= "status" and chance == 0 then break end
          self:changeStage(selfTarget and att or def, sc.stat, sc.amount)
        end
      end
    end
  end
end

function B:usable(sd)
  local out = {}
  for i, m in ipairs(sd.mon.moves) do if m.pp > 0 then out[#out + 1] = i end end
  return out
end

-- the player picked move `slot`: both sides act, faster first
function B:turn(slot)
  local foeSlots = self:usable(self.foe)
  local foeSlot = foeSlots[self.random(1, math.max(1, #foeSlots))]
  local p, f = self.player, self.foe
  local function prio(sd, s) local mv = s and self.data.moves[sd.mon.moves[s].id]; return mv and mv.priority or 0 end
  local first = true
  local pp, fp = prio(p, slot), prio(f, foeSlot)
  if pp ~= fp then first = pp > fp
  else
    local ps, fs = self:stat(p, "speed"), self:stat(f, "speed")
    first = ps > fs or (ps == fs and self.random(1, 2) == 1)
  end
  local order = first and { { p, f, slot }, { f, p, foeSlot } } or { { f, p, foeSlot }, { p, f, slot } }
  -- the second mover acts only if both still stand when its turn comes
  self:act(function()
    local a = order[1]
    if a[3] then self:use(a[1], a[2], a[3]) else self:say(("%s has no moves left!"):format(self:who(a[1]))) end
    self:act(function()
      if p.mon.hp > 0 and f.mon.hp > 0 then
        local b = order[2]
        if b[3] then self:use(b[1], b[2], b[3]) else self:say(("%s has no moves left!"):format(self:who(b[1]))) end
      end
      self:act(function() self:checkEnd() end)
    end)
  end)
end

function B:checkEnd()
  local p, f = self.player, self.foe
  if f.mon.hp <= 0 then
    self:cue(f, "faint")
    self:say(("%s fainted!"):format(self:who(f)))
    self:gainExp(p.mon, f.mon)
    -- a trainer sends out the next one; the battle is won when none is left
    local nextFoe
    for _, m in ipairs(self.trainer and self.trainer.team or {}) do if m.hp > 0 then nextFoe = m break end end
    if nextFoe then
      self:say(("%s sent out %s!"):format(self:trainerName(), B.name(self.data, nextFoe)), function()
        self.foe = side(nextFoe, true)
        self:cry(self.foe)
      end)
    else
      if self.trainer then self:say(("You defeated %s!"):format(self:trainerName())) end
      self:finish("win")
    end
  elseif p.mon.hp <= 0 then
    self:cue(p, "faint")
    self:say(("%s fainted!"):format(self:who(p)))
    local nextMon
    for _, m in ipairs(self.party) do if m.hp > 0 then nextMon = m break end end
    if nextMon then
      self:say(("Go! %s!"):format(B.name(self.data, nextMon)), function()
        self.player = side(nextMon, false)
        self:cry(self.player)
      end)
    else
      self:say(self.opts.canLose and "You lost the battle..." or "You are out of usable Pokemon!")
      self:finish("lose")
    end
  end
end

-- experience (Gen 6, no scaling): floor(base * level / 7), x1.5 a trainer's
function B:gainExp(mon, foe)
  local sp = self.data.pokemon[foe.species] or {}
  local gain = math.max(1, math.floor((sp.baseExp or 50) * foe.level / 7))
  if self.trainer then gain = math.floor(gain * 1.5) end   -- a trainer's Pokemon
  local own = self.data.pokemon[mon.species] or {}
  self:say(("%s gained %d Exp. Points!"):format(B.name(self.data, mon), gain), function()
    mon.exp = (mon.exp or 0) + gain
    while mon.level < 100 and mon.exp >= B.expFor(own.growthRate, mon.level + 1) do
      local old = mon.stats.hp
      mon.level = mon.level + 1
      B.calcStats(self.data, mon)
      mon.hp = math.min(mon.stats.hp, mon.hp + (mon.stats.hp - old))
      self:say(("%s grew to Lv. %d!"):format(B.name(self.data, mon), mon.level))
      for _, e in ipairs(own.learnset or {}) do
        if e.level == mon.level then
          local known = false
          for _, m in ipairs(mon.moves) do if m.id == e.move then known = true end end
          if not known and #mon.moves < 4 then
            local mv = self.data.moves[e.move] or {}
            mon.moves[#mon.moves + 1] = { id = e.move, pp = mv.pp or 10, maxPp = mv.pp or 10 }
            self:say(("%s learned %s!"):format(B.name(self.data, mon), B.moveName(self.data, e.move)))
          end
        end
      end
    end
  end)
end

-- ------------------------------------------------------------ input

B.COMMANDS = { "FIGHT", "BAG", "POKEMON", "RUN" }

-- next queued message / action; nil when the queue is empty
function B:advance()
  while #self.queue > 0 do
    local item = table.remove(self.queue, 1)
    -- actions queued by this one go first, in the order they were queued
    local saved = self.queue
    self.queue = {}
    if item.fn then item.fn() end
    for _, q in ipairs(saved) do self.queue[#self.queue + 1] = q end
    if item.text then self.text = item.text; return true end
    if self.done then return true end
  end
  self.text = nil
  return false
end

function B:update(input)
  input = input or {}
  if self.done then return end
  if self.text then
    if input.a or input.b then
      if not self:advance() then self.menu = "commands" end
    end
    return
  end
  if not self.menu then
    if not self:advance() then self.menu = "commands" end
    return
  end
  if self.menu == "commands" then
    local n = #B.COMMANDS
    if input.upPressed or input.leftPressed then self.cursor = (self.cursor - 2) % n + 1 end
    if input.downPressed or input.rightPressed then self.cursor = self.cursor % n + 1 end
    if input.a then
      local c = B.COMMANDS[self.cursor]
      if c == "FIGHT" then self.menu, self.moveCursor = "moves", math.min(self.moveCursor, #self.player.mon.moves)
      -- the bag / party screens are the runtime's (oras/ui/Menu.lua): it
      -- answers with useItem / switchTo, or cancel
      elseif c == "BAG" then self.request = "bag"
      elseif c == "POKEMON" then self.request = "party"
      elseif c == "RUN" then
        self.menu = nil
        if self.opts.noRun then self:say("No! There's no running from this battle!")
        else self:say("Got away safely!"); self:finish("run") end
        self:advance()
      end
    end
  elseif self.menu == "moves" then
    local moves = self.player.mon.moves
    local n = math.max(1, #moves)
    if input.upPressed then self.moveCursor = (self.moveCursor - 2) % n + 1 end
    if input.downPressed then self.moveCursor = self.moveCursor % n + 1 end
    if input.b then self.menu = "commands"
    elseif input.a and moves[self.moveCursor] then
      if moves[self.moveCursor].pp <= 0 and #self:usable(self.player) > 0 then
        self.menu = nil
        self:say("There's no PP left for this move!")
        self:advance()
      else
        self.menu = nil
        self:turn(#self:usable(self.player) > 0 and self.moveCursor or nil)
        self:advance()
      end
    end
  end
end

-- ------------------------------------------------------------ bag / party

-- the player's turn spent on something other than a move (an item, a
-- switch, a ball): it goes first, then the foe moves if both still stand
function B:actionTurn(fn)
  self.request, self.menu = nil, nil
  self:act(function()
    fn()
    self:act(function()
      if self.done then return end
      local p, f = self.player, self.foe
      if p.mon.hp > 0 and f.mon.hp > 0 then
        local slots = self:usable(f)
        local s = slots[self.random(1, math.max(1, #slots))]
        if s then self:use(f, p, s) end
      end
      self:act(function() self:checkEnd() end)
    end)
  end)
  self:advance()
end

function B:cancelRequest() self.request = nil end

-- heal amount of a medicine record (party-use data: byte 14 = HP; 255 all)
function B.healOf(item)
  local prm = item and item.partyUseParam
  if type(prm) ~= "string" or #prm < 14 then return nil end
  local v = prm:byte(14)
  if v == 0 then return nil end
  return v
end

-- the Poke Balls (item ids 1-15) and their base catch modifiers: Master
-- always, Ultra 2, Great 1.5, the rest 1 (their conditional bonuses -- Net,
-- Dive, Nest, Repeat, Timer, Dusk, Quick -- are not applied yet)
B.BALLS = { [1] = 255, [2] = 2, [3] = 1.5 }
for id = 4, 15 do B.BALLS[id] = 1 end

-- use item `id` on party member `target` (or throw it, a ball); `bag`
-- is the runtime's { [id] = count }, decremented here
function B:useItem(id, target, bag, itemName)
  local item = self.data.items and self.data.items[id] or {}
  local name = itemName or item.name or ("item " .. id)
  if B.BALLS[id] then
    if self.trainer then
      self.request = nil
      self:say("The Trainer blocked the Ball! Don't be a thief!")
      self:advance()
      return
    end
    bag[id] = (bag[id] or 1) - 1
    if bag[id] <= 0 then bag[id] = nil end
    return self:actionTurn(function() self:throwBall(id, name) end)
  end
  local mon = self.party[target or 1]
  local heal = B.healOf(item)
  if not (mon and heal and mon.hp > 0 and mon.hp < mon.stats.hp) then
    self.request = nil
    self:say("It won't have any effect.")
    self:advance()
    return
  end
  bag[id] = (bag[id] or 1) - 1
  if bag[id] <= 0 then bag[id] = nil end
  self:actionTurn(function()
    local before = mon.hp
    local after = heal >= 255 and mon.stats.hp or math.min(mon.stats.hp, mon.hp + heal)
    self:say(("You used a %s."):format(name))
    self:act(function() mon.hp = after end)
    self:say(("%s's HP was restored by %d point(s)."):format(B.name(self.data, mon), after - before))
  end)
end

-- Gen 6 capture: a = (3 max - 2 hp) * rate * ball / (3 max); caught at
-- once when a >= 255, else four shakes each passing 65536 / (255 / a)^(3/16)
function B:throwBall(id, name)
  local f = self.foe
  local sp = self.data.pokemon[f.mon.species] or {}
  self:say(("You threw a %s!"):format(name))
  local ball = B.BALLS[id] or 1
  local caught, shakes = false, 0
  if ball >= 255 then caught, shakes = true, 3
  else
    local max, hp = f.mon.stats.hp, math.max(1, f.mon.hp)
    local a = math.floor((3 * max - 2 * hp) * (sp.catchRate or 45) * ball / (3 * max))
    if a >= 255 then caught, shakes = true, 3
    else
      local b = math.floor(65536 / ((255 / math.max(1, a)) ^ (3 / 16)))
      caught = true
      for k = 1, 4 do
        if self.random(0, 65535) >= b then caught = false; break end
        if k <= 3 then shakes = k end
      end
    end
  end
  if caught then
    self:say(("Gotcha! %s was caught!"):format(B.name(self.data, f.mon)), function()
      f.mon.ball = id
      self.caught = f.mon
    end)
    self:finish("caught")
  else
    local lines = { [0] = "Oh no! The Pokemon broke free!", "Aww! It appeared to be caught!",
                    "Aargh! Almost had it!", "Gah! It was so close, too!" }
    self:say(lines[shakes] or lines[0])
  end
end

-- switch to party member `index` (a turn)
function B:switchTo(index)
  local mon = self.party[index]
  if not mon or mon.hp <= 0 or mon == self.player.mon then
    self.request = nil
    self:say(mon and mon.hp <= 0 and "There's no will to fight!" or "It's already in battle!")
    self:advance()
    return
  end
  self:actionTurn(function()
    self:say(("Come back, %s!"):format(B.name(self.data, self.player.mon)))
    self:say(("Go! %s!"):format(B.name(self.data, mon)), function()
      self.player = side(mon, false)
      self:cry(self.player)
    end)
  end)
end

return B
