// -----------------------------------------------------------------------------
// elf_loader.cc - minimal ELF32 little-endian RISC-V loader (PT_LOAD + tohost)
// -----------------------------------------------------------------------------
#include <cstring>
#include <fstream>
#include <iterator>
#include <stdexcept>
#include <vector>

#include "rvgm/rv32i_model.h"

namespace rvgm {
namespace {

template <typename T>
T rd(const std::vector<uint8_t>& b, size_t off) {
  if (off + sizeof(T) > b.size()) throw std::runtime_error("ELF: truncated file");
  T v;
  std::memcpy(&v, b.data() + off, sizeof(T));
  return v;
}

}  // namespace

uint32_t load_elf(SparseMemory& mem, const std::string& path, uint32_t* tohost_addr) {
  std::ifstream f(path, std::ios::binary);
  if (!f) throw std::runtime_error("ELF: cannot open " + path);
  std::vector<uint8_t> b((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());

  if (b.size() < 52 || std::memcmp(b.data(), "\x7f" "ELF", 4) != 0)
    throw std::runtime_error("ELF: bad magic");
  if (b[4] != 1) throw std::runtime_error("ELF: not ELFCLASS32");
  if (b[5] != 1) throw std::runtime_error("ELF: not little-endian");
  if (rd<uint16_t>(b, 18) != 243) throw std::runtime_error("ELF: not EM_RISCV");

  const uint32_t entry = rd<uint32_t>(b, 24);
  const uint32_t phoff = rd<uint32_t>(b, 28);
  const uint32_t shoff = rd<uint32_t>(b, 32);
  const uint16_t phentsize = rd<uint16_t>(b, 42), phnum = rd<uint16_t>(b, 44);
  const uint16_t shentsize = rd<uint16_t>(b, 46), shnum = rd<uint16_t>(b, 48);

  for (uint16_t i = 0; i < phnum; ++i) {
    const size_t ph = phoff + size_t(i) * phentsize;
    if (rd<uint32_t>(b, ph) != 1) continue;  // PT_LOAD
    const uint32_t off = rd<uint32_t>(b, ph + 4), paddr = rd<uint32_t>(b, ph + 12);
    const uint32_t filesz = rd<uint32_t>(b, ph + 16), memsz = rd<uint32_t>(b, ph + 20);
    if (size_t(off) + filesz > b.size()) throw std::runtime_error("ELF: segment out of range");
    for (uint32_t k = 0; k < memsz; ++k)
      mem.write8(paddr + k, k < filesz ? b[off + k] : 0);
  }

  // Optional: find the "tohost" symbol in .symtab
  if (tohost_addr && shoff && shnum) {
    for (uint16_t i = 0; i < shnum; ++i) {
      const size_t sh = shoff + size_t(i) * shentsize;
      if (rd<uint32_t>(b, sh + 4) != 2) continue;  // SHT_SYMTAB
      const uint32_t symoff = rd<uint32_t>(b, sh + 16), symsz = rd<uint32_t>(b, sh + 20);
      const uint32_t link = rd<uint32_t>(b, sh + 24), entsz = rd<uint32_t>(b, sh + 36);
      const size_t strsh = shoff + size_t(link) * shentsize;
      const uint32_t stroff = rd<uint32_t>(b, strsh + 16);
      for (uint32_t s = 0; entsz && s < symsz / entsz; ++s) {
        const size_t sym = symoff + size_t(s) * entsz;
        const uint32_t name = rd<uint32_t>(b, sym);
        if (stroff + name >= b.size()) continue;
        if (std::strcmp(reinterpret_cast<const char*>(b.data() + stroff + name), "tohost") == 0)
          *tohost_addr = rd<uint32_t>(b, sym + 4);
      }
    }
  }
  return entry;
}

}  // namespace rvgm
