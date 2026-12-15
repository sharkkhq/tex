# tex — TEX1 Tail-First Streamable GPU Texture Container

SAPPHIRE  ?= $(HOME)/Projects/sapphire/sapphire
HYDRO     ?= $(HOME)/Projects/sapphire/hydro
QEMU_A64  ?= qemu-aarch64
BUILD_DIR ?= build

.PHONY: all hydro check test exe clean

all: check test exe

$(BUILD_DIR):
	@mkdir -p $(BUILD_DIR)

hydro: tex/tex.asm tex/tex_mip.asm tex/tex_codec.asm tests/test_core.asm

tex/tex.asm: src/tex.hydro
	@mkdir -p tex
	$(HYDRO) compile -t portable --reproducible $< -o $@

tex/tex_mip.asm: src/tex_mip.hydro tex/tex.asm
	@mkdir -p tex
	$(HYDRO) compile -t portable --reproducible $< -o $@

tex/tex_codec.asm: src/tex_codec.hydro tex/tex.asm
	@mkdir -p tex
	$(HYDRO) compile -t portable --reproducible $< -o $@

tests/test_core.asm: tests/test_core.hydro tex/tex.asm tex/tex_mip.asm tex/tex_codec.asm
	$(HYDRO) compile -t portable --reproducible $< -o $@

check: hydro
	$(SAPPHIRE) check --target sysv_x64,aapcs64,darwin_a64 --contracts tests/host_test.asm
	$(SAPPHIRE) check --emit exe --prune --target sysv_x64,aapcs64,darwin_a64 --contracts tests/exe_smoke.asm

$(BUILD_DIR)/tex_test_x64: tests/host_test.asm tex/tex.asm tex/tex_mip.asm tex/tex_codec.asm tests/test_core.asm | $(BUILD_DIR)
	$(SAPPHIRE) build --target sysv_x64 -o $@ tests/host_test.asm
	@chmod +x $@

$(BUILD_DIR)/tex_test_arm64: tests/host_test.asm tex/tex.asm tex/tex_mip.asm tex/tex_codec.asm tests/test_core.asm | $(BUILD_DIR)
	$(SAPPHIRE) build --target aapcs64 -o $@ tests/host_test.asm
	@chmod +x $@

test: $(BUILD_DIR)/tex_test_x64 $(BUILD_DIR)/tex_test_arm64
	./$(BUILD_DIR)/tex_test_x64
	$(QEMU_A64) ./$(BUILD_DIR)/tex_test_arm64

exe: hydro | $(BUILD_DIR)
	$(SAPPHIRE) build --emit exe --target sysv_x64 --prune -o $(BUILD_DIR)/tex_smoke_x64.exe tests/exe_smoke.asm
	$(SAPPHIRE) build --emit exe --target aapcs64  --prune -o $(BUILD_DIR)/tex_smoke_arm64.exe tests/exe_smoke.asm

clean:
	rm -rf $(BUILD_DIR)
