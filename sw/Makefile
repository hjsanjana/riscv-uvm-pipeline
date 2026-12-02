# Bare-metal RV32I test programs (self-checking, report through tohost)
RISCV_CC ?= riscv64-unknown-elf-gcc
BUILD    ?= build
PROGS    := crc32 qsort matmul
CFLAGS   := -march=rv32i_zicsr -mabi=ilp32 -O2 -ffreestanding -fno-builtin -nostdlib \
            -nostartfiles -static -T link.ld -Wl,--no-warn-rwx-segments -Wall -Werror

all: $(addprefix $(BUILD)/,$(PROGS))

$(BUILD)/%: %.c crt0.S link.ld
	@mkdir -p $(BUILD)
	$(RISCV_CC) $(CFLAGS) crt0.S $< -lgcc -o $@

clean:
	rm -rf $(BUILD)
