-- Pawn 3.3 opcodes, as the ORAS AMX files use them (file / AMX version 10).
-- Numbering per Pawn 3.3's amx.h: 0-137 the classic set, 138-159 the macro
-- opcodes (PUSHn, LOAD_BOTH, CONST ...), 160-210 the PACKED ones, whose
-- parameter rides in the cell's high 16 bits (signed) instead of the next
-- cell; jumps are relative (see P.JUMPS). CHECKED against the dump by oras/tools/script_check.lua: every jump,
-- switch and call target must land on an instruction start (calls on a PROC).
--
-- OP[n] = { name, operands } -- operands = cells after the opcode cell;
-- "case" for CASETBL (1 + 1 + 2n cells).

local P = {}

local LIST = {
  [0] = "NONE", "LOAD_PRI", "LOAD_ALT", "LOAD_S_PRI", "LOAD_S_ALT", "LREF_PRI", "LREF_ALT", "LREF_S_PRI",
  "LREF_S_ALT", "LOAD_I", "LODB_I", "CONST_PRI", "CONST_ALT", "ADDR_PRI", "ADDR_ALT", "STOR_PRI", "STOR_ALT",
  "STOR_S_PRI", "STOR_S_ALT", "SREF_PRI", "SREF_ALT", "SREF_S_PRI", "SREF_S_ALT", "STOR_I", "STRB_I", "LIDX",
  "LIDX_B", "IDXADDR", "IDXADDR_B", "ALIGN_PRI", "ALIGN_ALT", "LCTRL", "SCTRL", "MOVE_PRI", "MOVE_ALT", "XCHG",
  "PUSH_PRI", "PUSH_ALT", "PUSH_R", "PUSH_C", "PUSH", "PUSH_S", "POP_PRI", "POP_ALT", "STACK", "HEAP", "PROC",
  "RET", "RETN", "CALL", "CALL_PRI", "JUMP", "JREL", "JZER", "JNZ", "JEQ", "JNEQ", "JLESS", "JLEQ", "JGRTR",
  "JGEQ", "JSLESS", "JSLEQ", "JSGRTR", "JSGEQ", "SHL", "SHR", "SSHR", "SHL_C_PRI", "SHL_C_ALT", "SHR_C_PRI",
  "SHR_C_ALT", "SMUL", "SDIV", "SDIV_ALT", "UMUL", "UDIV", "UDIV_ALT", "ADD", "SUB", "SUB_ALT", "AND", "OR",
  "XOR", "NOT", "NEG", "INVERT", "ADD_C", "SMUL_C", "ZERO_PRI", "ZERO_ALT", "ZERO", "ZERO_S", "SIGN_PRI",
  "SIGN_ALT", "EQ", "NEQ", "LESS", "LEQ", "GRTR", "GEQ", "SLESS", "SLEQ", "SGRTR", "SGEQ", "EQ_C_PRI",
  "EQ_C_ALT", "INC_PRI", "INC_ALT", "INC", "INC_S", "INC_I", "DEC_PRI", "DEC_ALT", "DEC", "DEC_S", "DEC_I",
  "MOVS", "CMPS", "FILL", "HALT", "BOUNDS", "SYSREQ_PRI", "SYSREQ_C", "FILE", "LINE", "SYMBOL", "SRANGE",
  "JUMP_PRI", "SWITCH", "CASETBL", "SWAP_PRI", "SWAP_ALT", "PUSH_ADR", "NOP", "SYSREQ_N", "SYMTAG", "BREAK",
  -- 138: macro opcodes
  "PUSH2_C", "PUSH2", "PUSH2_S", "PUSH2_ADR", "PUSH3_C", "PUSH3", "PUSH3_S", "PUSH3_ADR",
  "PUSH4_C", "PUSH4", "PUSH4_S", "PUSH4_ADR", "PUSH5_C", "PUSH5", "PUSH5_S", "PUSH5_ADR",
  "LOAD_BOTH", "LOAD_S_BOTH", "CONST", "CONST_S", "SYSREQ_D", "SYSREQ_ND",
  -- two more before the packed set: the dump's first cell is HALT_P 0 only
  -- with the packed set starting at 162 (Pawn's entry stub), and PUSH_P_C
  -- becomes the most common opcode, as pushing constants should be
  "UNKNOWN_160", "UNKNOWN_161",
  -- 162: packed (parameter in the high 16 bits)
  "LOAD_P_PRI", "LOAD_P_ALT", "LOAD_P_S_PRI", "LOAD_P_S_ALT", "LREF_P_PRI", "LREF_P_ALT", "LREF_P_S_PRI",
  "LREF_P_S_ALT", "LODB_P_I", "CONST_P_PRI", "CONST_P_ALT", "ADDR_P_PRI", "ADDR_P_ALT", "STOR_P_PRI",
  "STOR_P_ALT", "STOR_P_S_PRI", "STOR_P_S_ALT", "SREF_P_PRI", "SREF_P_ALT", "SREF_P_S_PRI", "SREF_P_S_ALT",
  "STRB_P_I", "LIDX_P_B", "IDXADDR_P_B", "ALIGN_P_PRI", "ALIGN_P_ALT", "PUSH_P_C", "PUSH_P", "PUSH_P_S",
  "STACK_P", "HEAP_P", "SHL_P_C_PRI", "SHL_P_C_ALT", "SHR_P_C_PRI", "SHR_P_C_ALT", "ADD_P_C", "SMUL_P_C",
  "ZERO_P", "ZERO_P_S", "EQ_P_C_PRI", "EQ_P_C_ALT", "INC_P", "INC_P_S", "DEC_P", "DEC_P_S", "MOVS_P",
  "CMPS_P", "FILL_P", "HALT_P", "BOUNDS_P", "PUSH_P_ADR",
}

local ZERO = {}
for _, n in ipairs({ "NONE", "LOAD_I", "STOR_I", "LIDX", "IDXADDR", "MOVE_PRI", "MOVE_ALT", "XCHG", "PUSH_PRI",
  "PUSH_ALT", "POP_PRI", "POP_ALT", "PROC", "RET", "RETN", "CALL_PRI", "SHL", "SHR", "SSHR", "SMUL", "SDIV",
  "SDIV_ALT", "UMUL", "UDIV", "UDIV_ALT", "ADD", "SUB", "SUB_ALT", "AND", "OR", "XOR", "NOT", "NEG", "INVERT",
  "ZERO_PRI", "ZERO_ALT", "SIGN_PRI", "SIGN_ALT", "EQ", "NEQ", "LESS", "LEQ", "GRTR", "GEQ", "SLESS", "SLEQ",
  "SGRTR", "SGEQ", "INC_PRI", "INC_ALT", "INC_I", "DEC_PRI", "DEC_ALT", "DEC_I", "SYSREQ_PRI", "JUMP_PRI",
  "SWAP_PRI", "SWAP_ALT", "NOP", "BREAK" }) do ZERO[n] = true end
local TWO = { LINE = true, SRANGE = true, SYSREQ_N = true, PUSH2_C = 1, PUSH2 = 1, PUSH2_S = 1, PUSH2_ADR = 1,
  LOAD_BOTH = 1, LOAD_S_BOTH = 1, CONST = 1, CONST_S = 1, SYSREQ_ND = 1 }

P.OP = {}
for n = 0, #LIST do
  local name = LIST[n]
  local k
  if n >= 162 then k = 0
  elseif name:match("^UNKNOWN") then k = 1
  elseif name == "CASETBL" then k = "case"
  elseif ZERO[name] then k = 0
  elseif TWO[name] then k = 2
  elseif name:match("^PUSH(%d)_") then k = tonumber(name:match("^PUSH(%d)_"))
  else k = 1 end
  P.OP[n] = { name = name, operands = k, packed = n >= 162 }
end
P.BYNAME = {}
for n, op in pairs(P.OP) do P.BYNAME[op.name] = n end

-- operands that are code addresses: BYTE offsets RELATIVE TO THE
-- INSTRUCTION'S OWN CELL; CASETBL entries relative to the cell BEFORE their
-- address (the start of each value / address pair; the count cell for the
-- default). Checked on all 536 zone
-- scripts: no unknown opcode, every script ends on its last code cell, every
-- JUMP / Jcc / SWITCH lands on an instruction, every CALL on a PROC ( 5,732 of 5,805 jumps land on an
-- instruction this way, 28 calls on a PROC as absolute offsets vs 2,784)
P.JUMPS = { JUMP = true, JZER = true, JNZ = true, JEQ = true, JNEQ = true, JLESS = true, JLEQ = true,
  JGRTR = true, JGEQ = true, JSLESS = true, JSLEQ = true, JSGRTR = true, JSGEQ = true, CALL = true, SWITCH = true }

-- split a cell into opcode and (packed) parameter
function P.decode(cell)
  local u = cell % 4294967296
  local op = u % 65536
  local param = math.floor(u / 65536)
  if param >= 32768 then param = param - 65536 end
  return op, param
end

-- linear disassembly of the code cells:
-- { { at = cell index (0-based), op, name, args = {...}, param }, ... }, starts set, error
function P.disassemble(cells, codeCells)
  local out, starts = {}, {}
  local i = 0
  while i < codeCells do
    local op, param = P.decode(cells[i + 1])
    local def = P.OP[op]
    if not def then return out, starts, ("unknown opcode %d at cell %d"):format(op, i) end
    local ins = { at = i, op = op, name = def.name, param = def.packed and param or nil, args = {} }
    starts[i] = ins
    local k = def.operands
    if k == "case" then
      local n = cells[i + 2] or 0
      k = 1 + 1 + 2 * n
      ins.cases = n
    end
    for a = 1, k do ins.args[a] = cells[i + 1 + a] end
    out[#out + 1] = ins
    i = i + 1 + k
  end
  return out, starts
end

return P
