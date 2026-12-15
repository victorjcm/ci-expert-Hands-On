# ============================================================
# Constraints do bloco SPI (minisoc_spi) - síntese isolada
# ============================================================
# Etapa 1 do fluxo bottom-up (SPI -> AES -> chip).
# Lido por syn/synth_spi.tcl depois do elaborate/link.
#
# Clocks, travessias e portas seriais repetem syn/constraints.sdc (chip).
# As portas que no chip ligam a minisoc_top (o_key, i_aes_busy etc.)
# recebem um orçamento de delay, conferido depois na síntese do chip.

# ============================================================
# Ambiente (load e driving cell para SAED32)
# ============================================================

# O nome da biblioteca precisa ser o mesmo da target_library carregada
# no script de síntese.
set LIB_NAME [file rootname [file tail [lindex $target_library 0]]]
set TYP_CELL "NBUFFX4_RVT"
set TYP_PIN  "A"

# ============================================================
# Clocks
# ============================================================

# clk: 2 GHz, always-on. Banco de registradores, mailboxes do lado clk
# e sincronizadores.
set CLK_PERIOD 0.5
create_clock -name clk -period $CLK_PERIOD [get_ports clk]
set_clock_uncertainty 0.05 [get_clocks clk]
set_clock_transition  0.05 [get_clocks clk]

# spi_sclk: até 25 MHz. RX na borda de subida; resposta e TX na descida.
# Setup: margem folgada para o jitter do mestre externo.
# Hold: só o skew interno, que não depende do período; mesmo valor de clk.
create_clock -name spi_sclk -period 40 [get_ports spi_sclk]
set_clock_uncertainty -setup 0.5  [get_clocks spi_sclk]
set_clock_uncertainty -hold  0.05 [get_clocks spi_sclk]
set_clock_transition  0.1 [get_clocks spi_sclk]

# ============================================================
# Travessias clk <-> spi_sclk (mesmas do chip)
# ============================================================
# Os dois clocks são assíncronos (docs/reports/semana_07/cdc_analise.md).
# Os mailboxes têm payload, então a travessia não pode ficar sem
# constraint: set_max_delay de um período do clock de destino, sem
# checagem de hold. Um set_clock_groups anularia o set_max_delay.
#   spi_sclk -> clk: frame_hold (40 bits), frame_req, response_ack
#   clk -> spi_sclk: response_hold (32 bits), response_req, frame_ack,
#                    liberação de rst_n nos flops de spi_sclk

set_max_delay 0.5  -from [get_clocks spi_sclk] -to [get_clocks clk]
# Meio período de spi_sclk: a resposta é capturada na borda de descida.
set_max_delay 20.0 -from [get_clocks clk]      -to [get_clocks spi_sclk]

set_false_path -hold -from [get_clocks spi_sclk] -to [get_clocks clk]
set_false_path -hold -from [get_clocks clk]      -to [get_clocks spi_sclk]

# ============================================================
# Sinais assíncronos e reset
# ============================================================

# i_pll_locked vem do PLL sem relação de clock e passa por 2 flops em clk.
set_false_path -from [get_ports i_pll_locked]

# Orçamento das portas internas: 30% do período de clk fica para a
# lógica fora do bloco (no chip, flops e lógica de minisoc_top).
set IO_DELAY [expr 0.3 * $CLK_PERIOD]

# rst_n: no chip é ctrl_rst_n, um flop em clk (afirmação assíncrona,
# liberação síncrona). O input delay em clk faz a ferramenta checar
# recovery/removal nos flops de clk. Para os flops de spi_sclk vale o
# set_max_delay clk -> spi_sclk acima (J5 da análise de CDC).
set_input_delay $IO_DELAY -clock clk [get_ports rst_n]

# ============================================================
# Input delay
# ============================================================

# SPI Mode 0: o mestre muda MOSI e CS na borda de descida e o bloco
# amostra na subida. O delay é contado a partir da descida.
# spi_cs_n também é reset assíncrono do RX/TX (recovery/removal em spi_sclk).
set_input_delay 5.0 -clock spi_sclk -clock_fall [get_ports {spi_mosi spi_cs_n}]

# Status do AES: no chip vem de ctl_status, registrado em clk.
set_input_delay $IO_DELAY -clock clk \
    [get_ports {i_aes_busy i_aes_done i_aes_error i_blocks_done*}]

# ============================================================
# Output delay
# ============================================================

# MISO sai na borda de descida de spi_sclk e o mestre amostra na subida.
set_output_delay 5.0 -clock spi_sclk [get_ports spi_miso]

# Configuração: no chip vai para o snapshot cmd_* (enable de 356 flops),
# para o PLL e para sys_release_n, todos em clk.
set_output_delay $IO_DELAY -clock clk \
    [get_ports {o_key* o_iv* o_counter* o_num_blocks* o_mode* o_decrypt \
                o_start o_mem_sel_aes o_pll_enable o_pll_div_sel*}]

# ============================================================
# Fanout e ambiente
# ============================================================

set_max_fanout 16 [current_design]

set inputs_no_clks [remove_from_collection [all_inputs] [get_ports {clk spi_sclk}]]
set_driving_cell -lib_cell $TYP_CELL -pin Y $inputs_no_clks

set cap_of_buffer [load_of $LIB_NAME/$TYP_CELL/$TYP_PIN]
set my_typical_load [expr 8.0 * $cap_of_buffer]

set_load $my_typical_load [all_outputs]
puts "INFO: Load de saida configurado para $my_typical_load (FO8)"
