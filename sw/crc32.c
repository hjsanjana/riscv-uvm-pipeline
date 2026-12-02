// CRC-32 (IEEE 802.3): table-driven vs bit-serial over a pseudo-random
// buffer, plus the standard "123456789" check value.
#include <stdint.h>

static uint32_t table[256];
static uint8_t  buf[768];

static uint32_t crc_bitwise(const uint8_t *p, int n) {
  uint32_t c = 0xFFFFFFFFu;
  for (int i = 0; i < n; i++) {
    c ^= p[i];
    for (int k = 0; k < 8; k++) c = (c >> 1) ^ (0xEDB88320u & -(c & 1u));
  }
  return ~c;
}

static uint32_t crc_table(const uint8_t *p, int n) {
  uint32_t c = 0xFFFFFFFFu;
  for (int i = 0; i < n; i++) c = table[(c ^ p[i]) & 0xFF] ^ (c >> 8);
  return ~c;
}

int main(void) {
  for (uint32_t i = 0; i < 256; i++) {
    uint32_t c = i;
    for (int k = 0; k < 8; k++) c = (c >> 1) ^ (0xEDB88320u & -(c & 1u));
    table[i] = c;
  }
  static const uint8_t check[] = "123456789";
  if (crc_table(check, 9) != 0xCBF43926u) return 1;
  if (crc_bitwise(check, 9) != 0xCBF43926u) return 2;

  uint32_t x = 0x12345678u;
  for (int i = 0; i < (int)sizeof buf; i++) {          // xorshift32
    x ^= x << 13; x ^= x >> 17; x ^= x << 5;
    buf[i] = (uint8_t)x;
  }
  if (crc_table(buf, sizeof buf) != crc_bitwise(buf, sizeof buf)) return 3;
  return 0;
}
