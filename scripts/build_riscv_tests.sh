#!/usr/bin/env bash
# Build the official riscv-tests rv32ui / rv32mi suites against the minimal
# M-mode environment in riscv-tests-env/.  Usage: build_riscv_tests.sh [OUTDIR]
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"   # repo root
OUT="${1:-$HERE/build/riscv-tests}"
SRC="${RISCV_TESTS_SRC:-$HERE/build/src}"
CC="${RISCV_CC:-riscv64-unknown-elf-gcc}"

# Pinned upstream revisions (BSD licensed, fetched at build time)
RISCV_TESTS_REV=fbf2e99730936310d54ed356467d2178d05d3328
RISCV_ENV_REV=a1c373ec89a3500630bafabf406108a8fc568bcc

fetch() {  # url dir rev
  if [ ! -d "$2/.git" ]; then
    git init -q "$2"
    git -C "$2" remote add origin "$1"
  fi
  if [ "$(git -C "$2" rev-parse -q --verify HEAD 2>/dev/null || true)" != "$3" ]; then
    git -C "$2" fetch -q --depth 1 origin "$3"
    git -C "$2" checkout -q FETCH_HEAD
  fi
}
mkdir -p "$SRC" "$OUT"
fetch https://github.com/riscv-software-src/riscv-tests "$SRC/riscv-tests"    "$RISCV_TESTS_REV"
fetch https://github.com/riscv/riscv-test-env           "$SRC/riscv-test-env" "$RISCV_ENV_REV"

# Not applicable to this hart (documented in README):
#   fence_i - Zifencei is not implemented, FENCE.I is illegal by design
#   ma_data - expects misaligned accesses to complete; this hart traps instead
UI_SKIP="fence_i ma_data"
# rv32mi tests that need only M-mode plus the implemented CSRs
MI_TESTS="mcsr shamt ma_addr lh-misaligned lw-misaligned sh-misaligned sw-misaligned"

CFLAGS=(-march=rv32i_zicsr -mabi=ilp32 -static -mcmodel=medany -fvisibility=hidden
        -nostdlib -nostartfiles -Wl,--no-warn-rwx-segments
        -I"$HERE/riscv-tests-env" -I"$SRC/riscv-test-env"
        -I"$SRC/riscv-tests/isa/macros/scalar"
        -T"$HERE/riscv-tests-env/link.ld")

n=0
for f in "$SRC"/riscv-tests/isa/rv32ui/*.S; do
  t=$(basename "$f" .S)
  [[ " $UI_SKIP " == *" $t "* ]] && continue
  "$CC" "${CFLAGS[@]}" "$f" -o "$OUT/rv32ui-p-$t"
  n=$((n + 1))
done
for t in $MI_TESTS; do
  "$CC" "${CFLAGS[@]}" "$SRC/riscv-tests/isa/rv32mi/$t.S" -o "$OUT/rv32mi-p-$t"
  n=$((n + 1))
done
echo "built $n tests into $OUT"
