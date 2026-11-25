-- THE ORAS SCRIPT VM: runs a parsed AMX file (oras/script/Amx.lua) with the
-- opcode table oras/script/Pawn.lua proved on every zone script.
--
-- Pawn's abstract machine: PRI / ALT registers, FRM (frame), STK (stack,
-- grows down from stp), HEA (heap, grows up from hea), all DATA addresses
-- being byte offsets from the data segment (dat). Code addresses are cells
-- here; jumps / calls are byte offsets RELATIVE TO THE INSTRUCTION (proven),
-- CASETBL entries relative to the start of their (value, address) pair.
--
-- Natives are the game. vm.native(index, args, vm) is called for SYSREQ_C /
-- SYSREQ_N with args[1..n] = the cells the script pushed; whatever it
-- returns goes to PRI. It may coroutine.yield (a message box waiting for A)
-- when the VM runs inside a coroutine. Unknown natives return 0 and are
-- recorded in vm.trace, which is how they get identified.

local P = require("oras.script.Pawn")

local V = {}
V.__index = V

local function wrap(x)
  x = x % 4294967296
  if x >= 2147483648 then x = x - 4294967296 end
  return x
end

local bit = require("bit")

function V.new(h, native)
  local self = setmetatable({}, V)
  self.h = h
  self.code = {}
  for i = 1, h.codeCells do self.code[i - 1] = h.cells[i] end
  -- memory: cells from dat to stp
  self.mem = {}
  local dataCells = math.floor((h.hea - h.dat) / 4)
  for i = 0, dataCells - 1 do self.mem[i] = h.cells[h.codeCells + 1 + i] or 0 end
  self.top = math.floor((h.stp - h.dat) / 4)
  self.pri, self.alt, self.frm = 0, 0, 0
  self.stk = h.stp - h.dat
  self.hea = h.hea - h.dat
  self.native = native
  self.trace = {}
  self.list, self.starts = P.disassemble(h.cells, h.codeCells)
  return self
end

function V:rd(addr) return self.mem[math.floor(addr / 4)] or 0 end
function V:wr(addr, v) self.mem[math.floor(addr / 4)] = wrap(v) end
function V:push(v) self.stk = self.stk - 4; self:wr(self.stk, v) end
function V:pop() local v = self:rd(self.stk); self.stk = self.stk + 4; return v end

-- the entry points: publics (hashed names) as code cells
function V:publics()
  local out = {}
  for i, p in ipairs(self.h.publics) do out[i] = { cell = p.address / 4, hash = p.hash } end
  return out
end

-- RUN AN EVENT. A zone script's main (header cip) switches on a GLOBAL the
-- game sets first -- the event number a person, trigger or warp names
-- (Oldale's main: LOAD.pri [336]; SWITCH). That global is the first
-- LOAD_P_PRI / LOAD_PRI in main.
function V:selector()
  local c = self.h.cip / 4
  for k = 0, 8 do
    local ins = self.starts[c + k]
    if ins and (ins.name == "LOAD_P_PRI" or ins.name == "LOAD_PRI") then return ins.param or ins.args[1] end
    if ins and ins.name == "SWITCH" then break end
  end
  return nil
end

function V:event(id, limit)
  local sel = self:selector()
  if sel then self:wr(sel, id) end
  return self:call(self.h.cip / 4, {}, limit)
end

-- run from code cell `entry` until the outermost RETN / HALT, or `limit` steps
function V:call(entry, args, limit)
  args = args or {}
  for i = #args, 1, -1 do self:push(args[i]) end
  self:push(#args * 4)
  self:push(-1)                     -- return address: stop
  self.sleeping = nil
  return self:run(entry, limit)
end

-- SLEEP: the scripts' wait helper calls a native then HALT 12 -- Pawn's
-- AMX_ERR_SLEEP: the game resumes the script on a later frame (movement /
-- message / fade waits poll a native in a loop around it). V:run returns
-- (pri, "sleep") there with self.sleeping = the next cell; V:resume goes on.
function V:resume(limit)
  local cip = self.sleeping
  if not cip then return self.pri, "return" end
  self.sleeping = nil
  return self:run(cip, limit)
end

function V:run(entry, limit)
  local cip = entry
  local steps = 0
  limit = limit or 200000
  while cip and cip >= 0 do
    steps = steps + 1
    if steps > limit then return nil, "step limit" end
    local ins = self.starts[cip]
    if not ins then return nil, ("no instruction at cell %d"):format(cip) end
    if self.steps then
      self.steps[#self.steps + 1] = ("%d %s%s %s pri=%d alt=%d stk=%d frm=%d"):format(cip, ins.name,
        ins.param and ("(" .. ins.param .. ")") or "", table.concat(ins.args, ","), self.pri, self.alt, self.stk, self.frm)
      if #self.steps > 60 then table.remove(self.steps, 1) end
    end
    local n, a1 = ins.name, ins.args[1]
    local pp = ins.param
    local nextc = cip + 1 + #ins.args
    local jump
    -- ---------------------------------------------------------- loads / stores
    if n == "LOAD_PRI" or n == "LOAD_P_PRI" then self.pri = self:rd(pp or a1)
    elseif n == "LOAD_ALT" or n == "LOAD_P_ALT" then self.alt = self:rd(pp or a1)
    elseif n == "LOAD_S_PRI" or n == "LOAD_P_S_PRI" then self.pri = self:rd(self.frm + (pp or a1))
    elseif n == "LOAD_S_ALT" or n == "LOAD_P_S_ALT" then self.alt = self:rd(self.frm + (pp or a1))
    elseif n == "LREF_PRI" or n == "LREF_P_PRI" then self.pri = self:rd(self:rd(pp or a1))
    elseif n == "LREF_ALT" or n == "LREF_P_ALT" then self.alt = self:rd(self:rd(pp or a1))
    elseif n == "LREF_S_PRI" or n == "LREF_P_S_PRI" then self.pri = self:rd(self:rd(self.frm + (pp or a1)))
    elseif n == "LREF_S_ALT" or n == "LREF_P_S_ALT" then self.alt = self:rd(self:rd(self.frm + (pp or a1)))
    elseif n == "LOAD_I" then self.pri = self:rd(self.pri)
    elseif n == "CONST_PRI" or n == "CONST_P_PRI" then self.pri = pp or a1
    elseif n == "CONST_ALT" or n == "CONST_P_ALT" then self.alt = pp or a1
    elseif n == "ADDR_PRI" or n == "ADDR_P_PRI" then self.pri = self.frm + (pp or a1)
    elseif n == "ADDR_ALT" or n == "ADDR_P_ALT" then self.alt = self.frm + (pp or a1)
    elseif n == "STOR_PRI" or n == "STOR_P_PRI" then self:wr(pp or a1, self.pri)
    elseif n == "STOR_ALT" or n == "STOR_P_ALT" then self:wr(pp or a1, self.alt)
    elseif n == "STOR_S_PRI" or n == "STOR_P_S_PRI" then self:wr(self.frm + (pp or a1), self.pri)
    elseif n == "STOR_S_ALT" or n == "STOR_P_S_ALT" then self:wr(self.frm + (pp or a1), self.alt)
    elseif n == "SREF_PRI" or n == "SREF_P_PRI" then self:wr(self:rd(pp or a1), self.pri)
    elseif n == "SREF_ALT" or n == "SREF_P_ALT" then self:wr(self:rd(pp or a1), self.alt)
    elseif n == "SREF_S_PRI" or n == "SREF_P_S_PRI" then self:wr(self:rd(self.frm + (pp or a1)), self.pri)
    elseif n == "SREF_S_ALT" or n == "SREF_P_S_ALT" then self:wr(self:rd(self.frm + (pp or a1)), self.alt)
    elseif n == "STOR_I" then self:wr(self.alt, self.pri)
    elseif n == "LIDX" then self.pri = self:rd(self.alt + self.pri * 4)
    elseif n == "LIDX_B" or n == "LIDX_P_B" then self.pri = self:rd(self.alt + self.pri * 2 ^ (pp or a1))
    elseif n == "IDXADDR" then self.pri = self.alt + self.pri * 4
    elseif n == "IDXADDR_B" or n == "IDXADDR_P_B" then self.pri = self.alt + self.pri * 2 ^ (pp or a1)
    elseif n == "LOAD_BOTH" then self.pri, self.alt = self:rd(a1), self:rd(ins.args[2])
    elseif n == "LOAD_S_BOTH" then self.pri, self.alt = self:rd(self.frm + a1), self:rd(self.frm + ins.args[2])
    elseif n == "CONST" then self:wr(a1, ins.args[2])
    elseif n == "CONST_S" then self:wr(self.frm + a1, ins.args[2])
    elseif n == "MOVE_PRI" then self.pri = self.alt
    elseif n == "MOVE_ALT" then self.alt = self.pri
    elseif n == "XCHG" then self.pri, self.alt = self.alt, self.pri
    elseif n == "ZERO_PRI" then self.pri = 0
    elseif n == "ZERO_ALT" then self.alt = 0
    elseif n == "ZERO" or n == "ZERO_P" then self:wr(pp or a1, 0)
    elseif n == "ZERO_S" or n == "ZERO_P_S" then self:wr(self.frm + (pp or a1), 0)
    elseif n == "ALIGN_PRI" or n == "ALIGN_P_PRI" or n == "ALIGN_ALT" or n == "ALIGN_P_ALT" then -- little endian: no-op for cells
    -- ---------------------------------------------------------- stack
    elseif n == "PUSH_PRI" then self:push(self.pri)
    elseif n == "PUSH_ALT" then self:push(self.alt)
    elseif n == "PUSH_C" or n == "PUSH_P_C" then self:push(pp or a1)
    elseif n == "PUSH" or n == "PUSH_P" then self:push(self:rd(pp or a1))
    elseif n == "PUSH_S" or n == "PUSH_P_S" then self:push(self:rd(self.frm + (pp or a1)))
    elseif n == "PUSH_ADR" or n == "PUSH_P_ADR" then self:push(self.frm + (pp or a1))
    elseif n:match("^PUSH%d") then
      local kind = n:match("_(%u+)$")
      for _, v in ipairs(ins.args) do
        if kind == "C" then self:push(v)
        elseif kind == "S" then self:push(self:rd(self.frm + v))
        elseif kind == "ADR" then self:push(self.frm + v)
        else self:push(self:rd(v)) end
      end
    elseif n == "POP_PRI" then self.pri = self:pop()
    elseif n == "POP_ALT" then self.alt = self:pop()
    elseif n == "STACK" or n == "STACK_P" then self.alt = self.stk; self.stk = self.stk + (pp or a1)
    elseif n == "HEAP" or n == "HEAP_P" then self.alt = self.hea; self.hea = self.hea + (pp or a1)
    -- ---------------------------------------------------------- calls
    elseif n == "PROC" then self:push(self.frm); self.frm = self.stk
    elseif n == "RET" then self.frm = self:pop(); jump = self:pop()
    elseif n == "RETN" then
      self.frm = self:pop()
      jump = self:pop()
      local nb = self:pop()
      self.stk = self.stk + nb
    elseif n == "CALL" then self:push(nextc); jump = cip + a1 / 4
    elseif n == "SYSREQ_C" or n == "SYSREQ_N" or n == "SYSREQ_PRI" then
      local idx = (n == "SYSREQ_PRI") and self.pri or a1
      local nb = (n == "SYSREQ_N") and ins.args[2] or self:rd(self.stk)
      local base = (n == "SYSREQ_N") and self.stk or (self.stk + 4)
      local args = {}
      for k = 1, nb / 4 do args[k] = self:rd(base + (k - 1) * 4) end
      local r = 0
      if self.native then r = self.native(idx, args, self) or 0 end
      self.trace[#self.trace + 1] = { native = idx, args = args, at = cip }
      self.pri = wrap(r)
      if n == "SYSREQ_N" then self.stk = self.stk + nb end
      -- a native that starts another script (Events: call a shared event)
      -- pauses this one right after the call, like a sleep
      if self.yieldNow then self.yieldNow = nil; self.sleeping = nextc; return self.pri, "sleep" end
    -- ---------------------------------------------------------- jumps
    elseif n == "JUMP" then jump = cip + a1 / 4
    elseif n == "JZER" then if self.pri == 0 then jump = cip + a1 / 4 end
    elseif n == "JNZ" then if self.pri ~= 0 then jump = cip + a1 / 4 end
    elseif n == "JEQ" then if self.pri == self.alt then jump = cip + a1 / 4 end
    elseif n == "JNEQ" then if self.pri ~= self.alt then jump = cip + a1 / 4 end
    elseif n == "JSLESS" or n == "JLESS" then if self.pri < self.alt then jump = cip + a1 / 4 end
    elseif n == "JSLEQ" or n == "JLEQ" then if self.pri <= self.alt then jump = cip + a1 / 4 end
    elseif n == "JSGRTR" or n == "JGRTR" then if self.pri > self.alt then jump = cip + a1 / 4 end
    elseif n == "JSGEQ" or n == "JGEQ" then if self.pri >= self.alt then jump = cip + a1 / 4 end
    elseif n == "SWITCH" then
      local tbl = self.starts[cip + a1 / 4]
      if tbl and tbl.name == "CASETBL" then
        -- entries are relative to the cell BEFORE their address: the start of
        -- each (value, address) pair, the count cell for the default
        jump = tbl.at + 1 + tbl.args[2] / 4
        for c = 1, tbl.cases do
          if tbl.args[1 + c * 2] == self.pri then
            jump = tbl.at + 1 + c * 2 + tbl.args[2 + c * 2] / 4
            break
          end
        end
      else
        return nil, ("SWITCH without CASETBL at %d"):format(cip)
      end
    elseif n == "CASETBL" then -- only reached by fall-through: never
    -- ---------------------------------------------------------- arithmetic
    elseif n == "ADD" then self.pri = wrap(self.pri + self.alt)
    elseif n == "SUB" then self.pri = wrap(self.pri - self.alt)
    elseif n == "SUB_ALT" then self.pri = wrap(self.alt - self.pri)
    elseif n == "SMUL" or n == "UMUL" then self.pri = wrap(self.pri * self.alt)
    elseif n == "SDIV" or n == "UDIV" then
      if self.alt == 0 then return nil, "divide by zero" end
      local q = self.pri / self.alt
      q = q >= 0 and math.floor(q) or -math.floor(-q)
      self.pri, self.alt = q, self.pri - q * self.alt
    elseif n == "SDIV_ALT" or n == "UDIV_ALT" then
      if self.pri == 0 then return nil, "divide by zero" end
      local q = self.alt / self.pri
      q = q >= 0 and math.floor(q) or -math.floor(-q)
      self.pri, self.alt = q, self.alt - q * self.pri
    elseif n == "ADD_C" or n == "ADD_P_C" then self.pri = wrap(self.pri + (pp or a1))
    elseif n == "SMUL_C" or n == "SMUL_P_C" then self.pri = wrap(self.pri * (pp or a1))
    elseif n == "AND" then self.pri = bit.band(self.pri, self.alt)
    elseif n == "OR" then self.pri = bit.bor(self.pri, self.alt)
    elseif n == "XOR" then self.pri = bit.bxor(self.pri, self.alt)
    elseif n == "NOT" then self.pri = self.pri == 0 and 1 or 0
    elseif n == "NEG" then self.pri = wrap(-self.pri)
    elseif n == "INVERT" then self.pri = bit.bnot(self.pri)
    elseif n == "SHL" then self.pri = bit.lshift(self.pri, self.alt)
    elseif n == "SHR" then self.pri = bit.rshift(self.pri, self.alt)
    elseif n == "SSHR" then self.pri = bit.arshift(self.pri, self.alt)
    elseif n == "SHL_C_PRI" or n == "SHL_P_C_PRI" then self.pri = bit.lshift(self.pri, pp or a1)
    elseif n == "SHL_C_ALT" or n == "SHL_P_C_ALT" then self.alt = bit.lshift(self.alt, pp or a1)
    elseif n == "SHR_C_PRI" or n == "SHR_P_C_PRI" then self.pri = bit.rshift(self.pri, pp or a1)
    elseif n == "SHR_C_ALT" or n == "SHR_P_C_ALT" then self.alt = bit.rshift(self.alt, pp or a1)
    elseif n == "EQ" then self.pri = self.pri == self.alt and 1 or 0
    elseif n == "NEQ" then self.pri = self.pri ~= self.alt and 1 or 0
    elseif n == "SLESS" or n == "LESS" then self.pri = self.pri < self.alt and 1 or 0
    elseif n == "SLEQ" or n == "LEQ" then self.pri = self.pri <= self.alt and 1 or 0
    elseif n == "SGRTR" or n == "GRTR" then self.pri = self.pri > self.alt and 1 or 0
    elseif n == "SGEQ" or n == "GEQ" then self.pri = self.pri >= self.alt and 1 or 0
    elseif n == "EQ_C_PRI" or n == "EQ_P_C_PRI" then self.pri = self.pri == (pp or a1) and 1 or 0
    elseif n == "EQ_C_ALT" or n == "EQ_P_C_ALT" then self.pri = self.alt == (pp or a1) and 1 or 0
    elseif n == "INC_PRI" then self.pri = wrap(self.pri + 1)
    elseif n == "INC_ALT" then self.alt = wrap(self.alt + 1)
    elseif n == "INC" or n == "INC_P" then self:wr(pp or a1, self:rd(pp or a1) + 1)
    elseif n == "INC_S" or n == "INC_P_S" then local ad = self.frm + (pp or a1); self:wr(ad, self:rd(ad) + 1)
    elseif n == "INC_I" then self:wr(self.pri, self:rd(self.pri) + 1)
    elseif n == "DEC_PRI" then self.pri = wrap(self.pri - 1)
    elseif n == "DEC_ALT" then self.alt = wrap(self.alt - 1)
    elseif n == "DEC" or n == "DEC_P" then self:wr(pp or a1, self:rd(pp or a1) - 1)
    elseif n == "DEC_S" or n == "DEC_P_S" then local ad = self.frm + (pp or a1); self:wr(ad, self:rd(ad) - 1)
    elseif n == "DEC_I" then self:wr(self.pri, self:rd(self.pri) - 1)
    elseif n == "SIGN_PRI" then if self.pri % 256 >= 128 then self.pri = self.pri % 256 - 256 else self.pri = self.pri % 256 end
    elseif n == "MOVS" or n == "MOVS_P" then
      local nbytes = pp or a1
      for k = 0, nbytes / 4 - 1 do self:wr(self.alt + k * 4, self:rd(self.pri + k * 4)) end
    elseif n == "FILL" or n == "FILL_P" then
      local nbytes = pp or a1
      for k = 0, nbytes / 4 - 1 do self:wr(self.alt + k * 4, self.pri) end
    elseif n == "BOUNDS" or n == "BOUNDS_P" then
      if self.pri < 0 or self.pri > (pp or a1) then return nil, ("bounds %d > %d at %d"):format(self.pri, pp or a1, cip) end
    elseif n == "HALT" or n == "HALT_P" then
      if (pp or a1) == 12 then self.sleeping = nextc; return self.pri, "sleep" end
      return self.pri, "halt"
    elseif n == "NOP" or n == "BREAK" or n == "LINE" or n == "FILE" or n == "SYMBOL" or n == "SRANGE" or n == "SYMTAG" then
    elseif n == "LCTRL" or n == "SCTRL" then
      local which = a1
      if n == "LCTRL" then
        self.pri = ({ [2] = self.hea, [3] = self.h.stp - self.h.dat, [4] = self.stk, [5] = self.frm, [6] = nextc * 4 })[which] or 0
      elseif which == 2 then self.hea = self.pri elseif which == 4 then self.stk = self.pri
      elseif which == 5 then self.frm = self.pri elseif which == 6 then jump = self.pri / 4 end
    elseif n == "SWAP_PRI" then local v = self:pop(); self:push(self.pri); self.pri = v
    elseif n == "SWAP_ALT" then local v = self:pop(); self:push(self.alt); self.alt = v
    elseif n == "JUMP_PRI" then jump = self.pri / 4
    else
      return nil, ("opcode %s not implemented (cell %d)"):format(n, cip)
    end
    if jump == -1 then return self.pri, "return" end
    cip = jump or nextc
  end
  return self.pri, "return"
end

return V
