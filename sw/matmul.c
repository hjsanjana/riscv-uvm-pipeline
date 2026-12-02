// 8x8 integer matrix multiply (software multiply via libgcc __mulsi3 on
// RV32I), checked against (A*B)^T == B^T * A^T computed independently.
#include <stdint.h>

#define N 8
static int32_t A[N][N], B[N][N], C[N][N], At[N][N], Bt[N][N], D[N][N];

int main(void) {
  uint32_t x = 0xC0FFEEu;
  for (int i = 0; i < N; i++)
    for (int j = 0; j < N; j++) {
      x ^= x << 13; x ^= x >> 17; x ^= x << 5;
      A[i][j] = (int32_t)(x & 0x3FF) - 512;
      x ^= x << 13; x ^= x >> 17; x ^= x << 5;
      B[i][j] = (int32_t)(x & 0x3FF) - 512;
    }
  for (int i = 0; i < N; i++)
    for (int j = 0; j < N; j++) { At[j][i] = A[i][j]; Bt[j][i] = B[i][j]; }
  for (int i = 0; i < N; i++)
    for (int j = 0; j < N; j++) {
      int32_t s = 0, t = 0;
      for (int k = 0; k < N; k++) { s += A[i][k] * B[k][j]; t += Bt[j][k] * At[k][i]; }
      C[i][j] = s; D[j][i] = t;
    }
  for (int i = 0; i < N; i++)
    for (int j = 0; j < N; j++)
      if (C[i][j] != D[j][i]) return 1 + i;
  return 0;
}
