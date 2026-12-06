# ==========================================
# Diretórios
# ==========================================
RTL_DIR   = rtl
TB_DIR    = tb
SYN_DIR   = syn

# ==========================================
# Arquivos
# ==========================================
PKG_FILES =

RTL_FILES = $(wildcard $(RTL_DIR)/minisoc_aes/*.sv) \
			$(RTL_DIR)/minisoc_mem/minisoc_memory.sv \
			$(RTL_DIR)/minisoc_pll/minisoc_pll_mock.sv \
			$(RTL_DIR)/minisoc_spi/minisoc_spi.sv \
			$(RTL_DIR)/minisoc_top.sv

# ==========================================
# Top do testbench
# ==========================================
# Padrão: teste integrado da semana 7. Os testes anteriores continuam
# disponíveis, por exemplo: make run TOP=tb_minisoc_semana_06
TOP ?= minisoc_top_tb

# O arquivo do testbench tem o mesmo nome do módulo top.
TB_FILES = $(TB_DIR)/$(TOP).sv

# ==========================================
# Flags 
# ==========================================
TIMESCALE = 1ns/1ps

VLOGAN_FLAGS = -full64 \
			   -sverilog \
			   -kdb \
			   -l vlogan.log \
			   +lint=all

VCS_FLAGS = -full64 \
			-timescale=$(TIMESCALE) \
			-l vcs.log \
			-debug_access+all \
			-kdb

# ==========================================
# Verificação de sintaxe
# ==========================================
syntax:
	vlogan $(VLOGAN_FLAGS) \
		$(PKG_FILES) \
		$(RTL_FILES) \
		$(TB_FILES)

# Geração explícita com make vectors; não é disparada por syntax/compile/run.
PYTHON ?= python3
vectors:
	$(PYTHON) scripts/gen_semana_06_vectors.py

# ==========================================
# Compilação / Elaboração
# ==========================================
compile: syntax
	vcs $(VCS_FLAGS) -top $(TOP)

# ==========================================
# Simulação
# ==========================================
run: compile
	./simv -l simv.log

# ==========================================
# Abrir waveform
# ==========================================
wave:
	verdi -ssf waves.fsdb &

# ==========================================
# Síntese
# ==========================================
# O Tcl de integração ainda requer minisoc_top, elaboração e constraints.
synth:
	dc_shell -f $(SYN_DIR)/synth.tcl

# ==========================================
# Limpeza da síntese
# ==========================================
clean_synth:
	rm -rf \
		./alib-52 \
		./work \
		./WORK \
		$(SYN_DIR)/reports \
		$(SYN_DIR)/output \
		$(SYN_DIR)/work \
		$(SYN_DIR)/alib
	rm -f \
		default.svf \
		$(SYN_DIR)/minisoc_aes_sbox_syn.v \
		$(SYN_DIR)/minisoc_aes_sbox_syn.ddc \
		$(SYN_DIR)/minisoc_aes_sbox.ddc \
		$(SYN_DIR)/minisoc_top_syn.v \
		$(SYN_DIR)/minisoc_top_syn.ddc \
		$(SYN_DIR)/minisoc_top.ddc \
		command.log \
		filenames.log \
		$(SYN_DIR)/command.log \
		$(SYN_DIR)/filenames.log

# ==========================================
# Limpeza da simulação
# ==========================================
clean_sim:
	rm -rf \
		csrc \
		simv* \
		*.daidir \
		novas* \
		AN.DB \
		ucli.key \
		verdi* \
		DVEfiles \
		.vlogan* \
		*.fsdb \
		vlogan.log \
		vcs.log \
		simv.log

# ==========================================
# Limpeza total
# ==========================================
clean: clean_sim clean_synth

.PHONY: syntax vectors compile run wave synth clean clean_sim clean_synth
