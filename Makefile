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
# Compactar arquivos gerados
# ==========================================
# Copia logs, waveforms e resultados de síntese existentes para uma pasta
# com data e hora e a compacta em $(ZIP_DIR). Arquivos ausentes são ignorados.
# Usa zip quando disponível; senão, tar.gz.
ZIP_DIR   = resultados
ZIP_FILES = vlogan.log vcs.log simv.log *.vcd *.fsdb \
			command.log filenames.log default.svf \
			$(SYN_DIR)/reports \
			$(SYN_DIR)/output \
			$(SYN_DIR)/logs

zip:
	@name=minisoc_$$(date +%Y-%m-%d_%H%M%S); \
	mkdir -p $(ZIP_DIR)/$$name; \
	for f in $(ZIP_FILES); do \
		if [ -e "$$f" ]; then cp -r --parents "$$f" $(ZIP_DIR)/$$name/; fi; \
	done; \
	if command -v zip >/dev/null 2>&1; then \
		(cd $(ZIP_DIR) && zip -qr $$name.zip $$name); \
		arq=$(ZIP_DIR)/$$name.zip; \
	else \
		tar -czf $(ZIP_DIR)/$$name.tar.gz -C $(ZIP_DIR) $$name; \
		arq=$(ZIP_DIR)/$$name.tar.gz; \
	fi; \
	rm -rf $(ZIP_DIR)/$$name; \
	echo "Arquivos gerados compactados em $$arq"

# ==========================================
# Abrir waveform
# ==========================================
wave:
	verdi -ssf waves.fsdb &

# ==========================================
# Síntese
# ==========================================
# Fluxo bottom-up: SPI -> AES -> chip. Cada etapa grava o log em
# $(SYN_LOG_DIR); relatórios em $(SYN_DIR)/reports/<etapa> e
# ddc/netlist em $(SYN_DIR)/output/<etapa>.
#   make synth_spi  - bloco SPI          (syn/synth_spi.tcl + syn/spi.sdc)
#   make synth_aes  - bloco AES          (syn/synth_aes.tcl + syn/aes.sdc)
#   make synth_top  - chip, usa os ddc   (syn/synth.tcl + syn/constraints.sdc)
#   make synth      - as três etapas, em ordem
SYN_LOG_DIR = $(SYN_DIR)/logs

# pipefail: o status da etapa é o do dc_shell, não o do tee. Assim um
# erro (ex.: biblioteca ausente, falha de elaborate) interrompe make synth.
SHELL := /bin/bash

synth:
	$(MAKE) synth_spi
	$(MAKE) synth_aes
	$(MAKE) synth_top

synth_spi:
	@mkdir -p $(SYN_LOG_DIR)
	set -o pipefail; dc_shell -f $(SYN_DIR)/synth_spi.tcl | tee $(SYN_LOG_DIR)/synth_spi.log

synth_aes:
	@mkdir -p $(SYN_LOG_DIR)
	set -o pipefail; dc_shell -f $(SYN_DIR)/synth_aes.tcl | tee $(SYN_LOG_DIR)/synth_aes.log

synth_top:
	@mkdir -p $(SYN_LOG_DIR)
	set -o pipefail; dc_shell -f $(SYN_DIR)/synth.tcl | tee $(SYN_LOG_DIR)/synth_top.log

# ==========================================
# Limpeza da síntese
# ==========================================
# *.mr, *.pvl e *.syn na raiz: biblioteca WORK de execuções antigas do DC,
# que usavam a raiz como pasta de trabalho. Hoje ficam em $(SYN_DIR)/work.
clean_synth:
	rm -rf \
		./alib-52 \
		./work \
		./WORK \
		$(SYN_DIR)/reports \
		$(SYN_DIR)/output \
		$(SYN_DIR)/work \
		$(SYN_DIR)/logs \
		$(SYN_DIR)/alib
	rm -f \
		*.mr \
		*.pvl \
		*.syn \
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
		work.lib++ \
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

.PHONY: syntax vectors compile run wave synth synth_spi synth_aes synth_top \
		zip clean clean_sim clean_synth
