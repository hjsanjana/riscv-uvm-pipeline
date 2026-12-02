// -----------------------------------------------------------------------------
// disasm.cc - RV32I + Zicsr disassembler (objdump-compatible mnemonics)
// -----------------------------------------------------------------------------
#include <cstdio>
#include <string>

#include "rvgm/rv32i_model.h"

namespace rvgm {
namespace {

const char* const kAbi[32] = {
    "zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2", "s0", "s1", "a0",
    "a1",   "a2", "a3", "a4", "a5", "a6", "a7", "s2", "s3", "s4", "s5",
    "s6",   "s7", "s8", "s9", "s10", "s11", "t3", "t4", "t5", "t6"};

std::string csr_name(uint32_t c) {
  switch (c) {
    case 0x300: return "mstatus";
    case 0x301: return "misa";
    case 0x305: return "mtvec";
    case 0x340: return "mscratch";
    case 0x341: return "mepc";
    case 0x342: return "mcause";
    case 0x343: return "mtval";
    case 0xF11: return "mvendorid";
    case 0xF12: return "marchid";
    case 0xF13: return "mimpid";
    case 0xF14: return "mhartid";
    default: {
      char b[16];
      std::snprintf(b, sizeof b, "0x%03x", c);
      return b;
    }
  }
}

int32_t sx(uint32_t v, int w) {
  const uint32_t m = 1u << (w - 1);
  return static_cast<int32_t>((v ^ m) - m);
}

template <typename... Args>
std::string fmt(const char* f, Args... args) {
  char buf[96];
  std::snprintf(buf, sizeof buf, f, args...);
  return buf;
}

}  // namespace

std::string disasm(uint32_t i, uint32_t pc) {
  const uint32_t op = i & 0x7F, rd = (i >> 7) & 31, f3 = (i >> 12) & 7,
                 rs1 = (i >> 15) & 31, rs2 = (i >> 20) & 31, f7 = i >> 25;
  const char *d = kAbi[rd], *s1 = kAbi[rs1], *s2 = kAbi[rs2];
  const int32_t ii = sx(i >> 20, 12);
  const int32_t is = sx(((i >> 25) << 5) | ((i >> 7) & 31), 12);
  const int32_t ib = sx((((i >> 31) & 1) << 12) | (((i >> 7) & 1) << 11) |
                        (((i >> 25) & 63) << 5) | (((i >> 8) & 15) << 1), 13);
  const int32_t ij = sx((((i >> 31) & 1) << 20) | (((i >> 12) & 255) << 12) |
                        (((i >> 20) & 1) << 11) | (((i >> 21) & 1023) << 1), 21);
  const std::string unk = fmt(".word 0x%08x", i);

  if ((i & 3) != 3) return unk;
  switch (op) {
    case 0x37: return fmt("lui %s, 0x%x", d, i >> 12);
    case 0x17: return fmt("auipc %s, 0x%x", d, i >> 12);
    case 0x6F:
      if (rd == 0) return fmt("j 0x%x", pc + ij);
      return fmt("jal %s, 0x%x", d, pc + ij);
    case 0x67:
      if (f3) return unk;
      if (i == 0x00008067) return "ret";
      return fmt("jalr %s, %d(%s)", d, ii, s1);
    case 0x63: {
      static const char* n[8] = {"beq", "bne", nullptr, nullptr, "blt", "bge", "bltu", "bgeu"};
      if (!n[f3]) return unk;
      return fmt("%s %s, %s, 0x%x", n[f3], s1, s2, pc + ib);
    }
    case 0x03: {
      static const char* n[8] = {"lb", "lh", "lw", nullptr, "lbu", "lhu", nullptr, nullptr};
      if (!n[f3]) return unk;
      return fmt("%s %s, %d(%s)", n[f3], d, ii, s1);
    }
    case 0x23: {
      static const char* n[3] = {"sb", "sh", "sw"};
      if (f3 > 2) return unk;
      return fmt("%s %s, %d(%s)", n[f3], s2, is, s1);
    }
    case 0x13: {
      if (i == 0x00000013) return "nop";
      switch (f3) {
        case 0: return rs1 == 0 ? fmt("li %s, %d", d, ii) : fmt("addi %s, %s, %d", d, s1, ii);
        case 2: return fmt("slti %s, %s, %d", d, s1, ii);
        case 3: return fmt("sltiu %s, %s, %d", d, s1, ii);
        case 4: return fmt("xori %s, %s, %d", d, s1, ii);
        case 6: return fmt("ori %s, %s, %d", d, s1, ii);
        case 7: return fmt("andi %s, %s, %d", d, s1, ii);
        case 1: return f7 ? unk : fmt("slli %s, %s, 0x%x", d, s1, rs2);
        case 5:
          if (f7 == 0) return fmt("srli %s, %s, 0x%x", d, s1, rs2);
          if (f7 == 0x20) return fmt("srai %s, %s, 0x%x", d, s1, rs2);
          return unk;
      }
      return unk;
    }
    case 0x33: {
      static const char* n0[8] = {"add", "sll", "slt", "sltu", "xor", "srl", "or", "and"};
      if (f7 == 0) return fmt("%s %s, %s, %s", n0[f3], d, s1, s2);
      if (f7 == 0x20 && f3 == 0) return fmt("sub %s, %s, %s", d, s1, s2);
      if (f7 == 0x20 && f3 == 5) return fmt("sra %s, %s, %s", d, s1, s2);
      return unk;
    }
    case 0x0F:
      return f3 == 0 ? std::string("fence") : unk;
    case 0x73: {
      if (i == 0x00000073) return "ecall";
      if (i == 0x00100073) return "ebreak";
      if (i == 0x30200073) return "mret";
      if (f3 == 0 || f3 == 4) return unk;
      static const char* n[8] = {nullptr, "csrrw", "csrrs", "csrrc", nullptr, "csrrwi", "csrrsi", "csrrci"};
      const std::string c = csr_name(i >> 20);
      if (f3 & 4) return fmt("%s %s, %s, %u", n[f3], d, c.c_str(), rs1);
      if (f3 == 2 && rs1 == 0) return fmt("csrr %s, %s", d, c.c_str());
      if (f3 == 1 && rd == 0) return fmt("csrw %s, %s", c.c_str(), s1);
      return fmt("%s %s, %s, %s", n[f3], d, c.c_str(), s1);
    }
  }
  return unk;
}

}  // namespace rvgm
