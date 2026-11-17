-- Text probe: decodes a few lines from every language archive of the dump
-- so the language order (Gen6Text.ORDER), the key schedule and the control
-- codes can be checked by eye. Prints to the caller's `log`; writes nothing.
--
--   require("oras.tools.text_probe").run(dumpPath, log)

local Rom = require("oras.ctr.Rom")
local GARC = require("oras.ctr.GARC")
local Text = require("oras.text.Gen6Text")

local P = {}

local function short(s, n)
  s = s:gsub("\n", "\\n")
  if #s > n then s = s:sub(1, n) .. "..." end
  return s
end

function P.run(dumpPath, log, opts)
  opts = opts or {}
  local src = assert(Rom.fileSource(dumpPath))
  local rom = assert(Rom.open(src))
  local cmds = {}
  for li, lang in ipairs(Text.ORDER) do
    for _, kind in ipairs({ "game", "story" }) do
      local path = kind == "game" and Text.GAME[li] or Text.STORY[li]
      local g = assert(GARC.open(rom, path))
      local banks, lines, bad = 0, 0, 0
      for b = 0, g.count - 1 do
        local bytes = g:member(b)
        local bank, count = Text.bank(bytes)
        if bank then
          banks = banks + 1
          lines = lines + count
          for i = 0, count - 1 do
            for code in bank[i]:gmatch("{CMD (%x%x%x%x)") do
              cmds[code] = (cmds[code] or 0) + 1
            end
            -- a wrong key gives control characters and unassigned code points
            if bank[i]:find("[\1-\8\11\12\14-\31]") then bad = bad + 1 end
          end
        end
      end
      log(("%-8s %-5s %s  banks %d/%d  lines %d  suspicious %d"):format(
        lang, kind, path, banks, g.count, lines, bad))
      for _, b in ipairs(opts.samples and opts.samples[kind] or {}) do
        local bank = Text.bank(g:member(b[1]))
        if bank then log(("    [%d:%d] %s"):format(b[1], b[2], short(bank[b[2]] or "?", 90))) end
      end
    end
  end
  local list = {}
  for c, n in pairs(cmds) do list[#list + 1] = { c, n } end
  table.sort(list, function(a, b) return a[2] > b[2] end)
  local parts = {}
  for i = 1, math.min(#list, 30) do parts[#parts + 1] = list[i][1] .. " x" .. list[i][2] end
  log("unhandled variable codes: " .. table.concat(parts, ", "))
  if src.close then src.close() end
end

return P
