// Recursive quicksort of 300 pseudo-random signed ints, then verify order
// and that the multiset is unchanged (sum + xor invariants).
#include <stdint.h>

#define N 300
static int32_t a[N];

static void quicksort(int32_t *v, int lo, int hi) {
  while (lo < hi) {
    int32_t pivot = v[(lo + hi) >> 1];
    int i = lo, j = hi;
    while (i <= j) {
      while (v[i] < pivot) i++;
      while (v[j] > pivot) j--;
      if (i <= j) { int32_t t = v[i]; v[i] = v[j]; v[j] = t; i++; j--; }
    }
    if (j - lo < hi - i) { quicksort(v, lo, j); lo = i; }   // recurse on the smaller side
    else                 { quicksort(v, i, hi); hi = j; }
  }
}

int main(void) {
  uint32_t x = 2463534242u, sum0 = 0, xor0 = 0, sum1 = 0, xor1 = 0;
  for (int i = 0; i < N; i++) {
    x ^= x << 13; x ^= x >> 17; x ^= x << 5;
    a[i] = (int32_t)x >> 8;
    sum0 += (uint32_t)a[i]; xor0 ^= (uint32_t)a[i];
  }
  quicksort(a, 0, N - 1);
  for (int i = 0; i < N; i++) {
    if (i && a[i - 1] > a[i]) return 1;
    sum1 += (uint32_t)a[i]; xor1 ^= (uint32_t)a[i];
  }
  return (sum0 != sum1 || xor0 != xor1) ? 2 : 0;
}
