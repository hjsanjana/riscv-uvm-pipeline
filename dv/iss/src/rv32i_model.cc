// -----------------------------------------------------------------------------
// rv32i_model.cc - RV32I + Zicsr instruction-set model
// -----------------------------------------------------------------------------
#include "rvgm/rv32i_model.h"

namespace rvgm {

// ---------------------------------------------------------------------------
// SparseMemory
// ---------------------------------------------------------------------------
uint32_t SparseMemory::read32(uint32_t addr) const {
  auto it = pages_.find(addr >> kPageBits);
  if (it == pages_.end()) return 0;
  return (*it->second)[(addr & ((1u << kPageBits) - 1)) >> 2];
}

void SparseMemory::write32(uint32_t addr, uint32_t data, uint32_t wstrb) {
  auto& page = pages_[addr >> kPageBits];
  if (!page) {
    page = std::make_unique<Page>();
    page->fill(0);
  }
  uint32_t& word = (*page)[(addr & ((1u << kPageBits) - 1)) >> 2];
  for (int b = 0; b < 4; ++b) {
    if (wstrb & (1u << b)) {
      const uint32_t m = 0xFFu << (8 * b);
      word = (word & ~m) | (data & m);
    }
  }
}

void SparseMemory::write8(uint32_t addr, uint8_t data) {
  const uint32_t lane = addr & 3;
  write32(addr & ~3u, static_cast<uint32_t>(data) << (8 * lane), 1u << lane);
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------
namespace {
inline uint32_t bits(uint32_t v, int hi, int lo) {
  return (v >> lo) & ((hi - lo == 31) ? 0xFFFFFFFFu : ((1u << (hi - lo + 1)) - 1));
}
inline int32_t sext(uint32_t v, int width) {
  const uint32_t m = 1u << (width - 1);
  return static_cast<int32_t>((v ^ m) - m);
}
inline uint32_t lane_mask(uint32_t bmask) {
  uint32_t m = 0;
  for (int b = 0; b < 4; ++b)
    if (bmask & (1u << b)) m |= 0xFFu << (8 * b);
  return m;
}
}  // namespace

// ---------------------------------------------------------------------------
// Rv32iModel
// ---------------------------------------------------------------------------
void Rv32iModel::reset(uint32_t reset_pc) {
  x_.fill(0);
  pc_ = reset_pc;
  instret_ = 0;
  mie_ = mpie_ = false;
  mtvec_ = mscratch_ = mepc_ = mcause_ = mtval_ = 0;
}

bool Rv32iModel::csr_exists(uint32_t a) {
  switch (a) {
    case kMstatus: case kMisa: case kMtvec: case kMscratch: case kMepc:
    case kMcause: case kMtval: case kMvendorid: case kMarchid: case kMimpid:
    case kMhartid:
      return true;
    default:
      return false;
  }
}

bool Rv32iModel::read_csr(uint32_t a, uint32_t& v) const {
  switch (a) {
    case kMstatus:  v = (3u << 11) | (uint32_t(mpie_) << 7) | (uint32_t(mie_) << 3); return true;
    case kMisa:     v = kMisaValue; return true;
    case kMtvec:    v = mtvec_; return true;
    case kMscratch: v = mscratch_; return true;
    case kMepc:     v = mepc_; return true;
    case kMcause:   v = mcause_; return true;
    case kMtval:    v = mtval_; return true;
    case kMvendorid: case kMarchid: case kMimpid: case kMhartid:
      v = 0; return true;
    default:
      v = 0; return false;
  }
}

void Rv32iModel::write_csr(uint32_t a, uint32_t v) {
  switch (a) {
    case kMstatus:  mie_ = (v >> 3) & 1; mpie_ = (v >> 7) & 1; break;
    case kMtvec:    mtvec_ = v & ~3u; break;     // direct mode only
    case kMscratch: mscratch_ = v; break;
    case kMepc:     mepc_ = v & ~3u; break;      // IALIGN = 32
    case kMcause:   mcause_ = v; break;
    case kMtval:    mtval_ = v; break;
    default: break;                               // misa: WARL, ignored
  }
}

void Rv32iModel::take_trap(Retire& r, uint32_t cause, uint32_t tval) {
  mepc_ = pc_ & ~3u;
  mcause_ = cause;
  mtval_ = tval;
  mpie_ = mie_;
  mie_ = false;
  r.trap = true;
  r.trap_cause = cause;
  r.rd_addr = r.rd_wdata = 0;
  r.mem_addr = r.mem_rmask = r.mem_wmask = r.mem_rdata = r.mem_wdata = 0;
  r.next_pc = mtvec_;
}

Retire Rv32iModel::step() {
  Retire r;
  r.pc = pc_;
  const uint32_t insn = mem_.read32(pc_ & ~3u);
  r.insn = insn;

  const uint32_t opcode = bits(insn, 6, 0);
  const uint32_t rd = bits(insn, 11, 7);
  const uint32_t f3 = bits(insn, 14, 12);
  const uint32_t rs1 = bits(insn, 19, 15);
  const uint32_t rs2 = bits(insn, 24, 20);
  const uint32_t f7 = bits(insn, 31, 25);
  const uint32_t a = reg(rs1);
  const uint32_t b = reg(rs2);

  const uint32_t imm_i = sext(bits(insn, 31, 20), 12);
  const uint32_t imm_s = sext((bits(insn, 31, 25) << 5) | bits(insn, 11, 7), 12);
  const uint32_t imm_b = sext((bits(insn, 31, 31) << 12) | (bits(insn, 7, 7) << 11) |
                              (bits(insn, 30, 25) << 5) | (bits(insn, 11, 8) << 1), 13);
  const uint32_t imm_u = insn & 0xFFFFF000u;
  const uint32_t imm_j = sext((bits(insn, 31, 31) << 20) | (bits(insn, 19, 12) << 12) |
                              (bits(insn, 20, 20) << 11) | (bits(insn, 30, 21) << 1), 21);

  uint32_t next_pc = pc_ + 4;
  bool write_rd = false;
  uint32_t result = 0;
  bool illegal = false;

  auto finish = [&]() -> Retire {
    if (write_rd && rd != 0) {
      x_[rd] = result;
      r.rd_addr = rd;
      r.rd_wdata = result;
    }
    r.next_pc = next_pc;
    pc_ = next_pc;
    ++instret_;
    return r;
  };
  auto trap = [&](uint32_t cause, uint32_t tval) -> Retire {
    take_trap(r, cause, tval);
    pc_ = r.next_pc;
    ++instret_;
    return r;
  };

  if ((insn & 3u) != 3u) return trap(kExcIllegalInsn, insn);

  switch (opcode) {
    case 0x37:  // LUI
      write_rd = true; result = imm_u; break;
    case 0x17:  // AUIPC
      write_rd = true; result = pc_ + imm_u; break;

    case 0x6F: {  // JAL
      const uint32_t tgt = pc_ + imm_j;
      if (tgt & 2u) return trap(kExcInsnMisaligned, tgt);
      write_rd = true; result = pc_ + 4; next_pc = tgt;
      break;
    }
    case 0x67: {  // JALR
      if (f3 != 0) { illegal = true; break; }
      const uint32_t tgt = (a + imm_i) & ~1u;
      if (tgt & 2u) return trap(kExcInsnMisaligned, tgt);
      write_rd = true; result = pc_ + 4; next_pc = tgt;
      break;
    }
    case 0x63: {  // BRANCH
      bool take;
      switch (f3) {
        case 0: take = a == b; break;
        case 1: take = a != b; break;
        case 4: take = int32_t(a) < int32_t(b); break;
        case 5: take = int32_t(a) >= int32_t(b); break;
        case 6: take = a < b; break;
        case 7: take = a >= b; break;
        default: illegal = true; take = false; break;
      }
      if (illegal) break;
      if (take) {
        const uint32_t tgt = pc_ + imm_b;
        if (tgt & 2u) return trap(kExcInsnMisaligned, tgt);
        next_pc = tgt;
      }
      break;
    }
    case 0x03: {  // LOAD
      if (f3 == 3 || f3 == 6 || f3 == 7) { illegal = true; break; }
      const uint32_t addr = a + imm_i;
      const uint32_t size = f3 & 3;  // 0=B 1=H 2=W
      if ((size == 1 && (addr & 1)) || (size == 2 && (addr & 3)))
        return trap(kExcLoadMisaligned, addr);
      const uint32_t off = addr & 3;
      const uint32_t bmask = (size == 0 ? 0x1u : size == 1 ? 0x3u : 0xFu) << off;
      const uint32_t word = mem_.read32(addr & ~3u);
      const uint32_t sh = word >> (8 * off);
      switch (f3) {
        case 0: result = sext(sh & 0xFF, 8); break;
        case 1: result = sext(sh & 0xFFFF, 16); break;
        case 2: result = word; break;
        case 4: result = sh & 0xFF; break;
        case 5: result = sh & 0xFFFF; break;
      }
      write_rd = true;
      r.mem_addr = addr & ~3u; r.mem_rmask = bmask; r.mem_rdata = word;
      break;
    }
    case 0x23: {  // STORE
      if (f3 > 2) { illegal = true; break; }
      const uint32_t addr = a + imm_s;
      if ((f3 == 1 && (addr & 1)) || (f3 == 2 && (addr & 3)))
        return trap(kExcStoreMisaligned, addr);
      const uint32_t off = addr & 3;
      const uint32_t bmask = (f3 == 0 ? 0x1u : f3 == 1 ? 0x3u : 0xFu) << off;
      const uint32_t data = f3 == 0 ? (b & 0xFF) * 0x01010101u
                          : f3 == 1 ? (b & 0xFFFF) * 0x00010001u : b;
      mem_.write32(addr & ~3u, data, bmask);
      r.mem_addr = addr & ~3u; r.mem_wmask = bmask; r.mem_wdata = data & lane_mask(bmask);
      break;
    }
    case 0x13: {  // OP-IMM
      const uint32_t sh = bits(insn, 24, 20);
      write_rd = true;
      switch (f3) {
        case 0: result = a + imm_i; break;
        case 2: result = int32_t(a) < int32_t(imm_i); break;
        case 3: result = a < imm_i; break;
        case 4: result = a ^ imm_i; break;
        case 6: result = a | imm_i; break;
        case 7: result = a & imm_i; break;
        case 1:
          if (f7 != 0) illegal = true;
          result = a << sh; break;
        case 5:
          if (f7 == 0x00) result = a >> sh;
          else if (f7 == 0x20) result = uint32_t(int32_t(a) >> sh);
          else illegal = true;
          break;
      }
      break;
    }
    case 0x33: {  // OP
      const bool alt = f7 == 0x20;
      if (f7 != 0x00 && !(alt && (f3 == 0 || f3 == 5))) { illegal = true; break; }
      write_rd = true;
      switch (f3) {
        case 0: result = alt ? a - b : a + b; break;
        case 1: result = a << (b & 31); break;
        case 2: result = int32_t(a) < int32_t(b); break;
        case 3: result = a < b; break;
        case 4: result = a ^ b; break;
        case 5: result = alt ? uint32_t(int32_t(a) >> (b & 31)) : a >> (b & 31); break;
        case 6: result = a | b; break;
        case 7: result = a & b; break;
      }
      break;
    }
    case 0x0F:  // MISC-MEM: FENCE is a NOP, FENCE.I not implemented
      if (f3 != 0) illegal = true;
      break;

    case 0x73: {  // SYSTEM
      if (f3 == 0) {
        if (insn == 0x00000073u) return trap(kExcEcallM, 0);
        if (insn == 0x00100073u) return trap(kExcBreakpoint, 0);
        if (insn == 0x30200073u) {  // MRET
          next_pc = mepc_;
          mie_ = mpie_;
          mpie_ = true;
          break;
        }
        illegal = true;
        break;
      }
      if (f3 == 4) { illegal = true; break; }
      const uint32_t csr = bits(insn, 31, 20);
      const uint32_t op = f3 & 3;              // 1=RW 2=RS 3=RC
      const bool wr = (op == 1) || (rs1 != 0);
      if (!csr_exists(csr) || (wr && (csr >> 10) == 3)) { illegal = true; break; }
      const uint32_t src = (f3 & 4) ? rs1 : a;
      uint32_t old = 0;
      read_csr(csr, old);
      if (wr) write_csr(csr, op == 1 ? src : op == 2 ? (old | src) : (old & ~src));
      write_rd = true;
      result = old;
      break;
    }
    default:
      illegal = true;
  }

  if (illegal) return trap(kExcIllegalInsn, insn);
  return finish();
}

}  // namespace rvgm
