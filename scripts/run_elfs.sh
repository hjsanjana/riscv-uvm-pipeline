#!/usr/bin/env bash
# Run every ELF in a directory on the RTL (lock-step with the golden model).
#   run_elfs.sh <sim> <elf-dir> [max_cpi_json]
set -uo pipefail
SIM="$1"; DIR="$2"; BUDGET="${3:-}"
LOGS="$DIR/logs"; mkdir -p "$LOGS"
pass=0; fail=0; failed=()
printf "%-28s %-6s %10s %10s %7s\n" TEST RESULT CYCLES RETIRED CPI
for elf in $(find "$DIR" -maxdepth 1 -type f -perm -u+x | sort); do
  name=$(basename "$elf")
  extra=""
  if [ -n "$BUDGET" ] && [ -f "$BUDGET" ]; then
    b=$(python3 -c "import json,sys; print(json.load(open('$BUDGET')).get('$name',''))")
    [ -n "$b" ] && extra="+max_cpi=$b"
  fi
  "$SIM" +UVM_TESTNAME=rv_elf_test +elf="$elf" $extra > "$LOGS/$name.log" 2>&1
  read -r cyc ret cpi < <(sed -n 's/.*cycles \([0-9]*\)  retired \([0-9]*\)  CPI \([0-9.]*\).*/\1 \2 \3/p' "$LOGS/$name.log" | head -1)
  if grep -q "TEST PASSED" "$LOGS/$name.log"; then
    r=PASS; pass=$((pass+1))
  else
    r=FAIL; fail=$((fail+1)); failed+=("$name")
  fi
  printf "%-28s %-6s %10s %10s %7s\n" "$name" "$r" "${cyc:-?}" "${ret:-?}" "${cpi:-?}"
done
echo "----"
echo "$pass passed, $fail failed"
[ $fail -eq 0 ] || { printf '  failed: %s\n' "${failed[@]}"; exit 1; }
