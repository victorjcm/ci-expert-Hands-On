# ============================================================
# Constraints do MiniSoC AES (minisoc_top)
# ============================================================
# Adaptado de um modelo de constraints para as portas e clocks do
# Block Guide (seção 3). Os valores de delay, uncertainty e transition
# são iniciais: o Block Guide não especifica o ambiente externo.
# Lido pelo synth.tcl depois do elaborate/link (read_sdc).

# ============================================================
# Ambiente (load e driving cell para SAED32)
# ============================================================

# O nome da biblioteca precisa ser o mesmo da target_library carregada
# no synth.tcl. Confirmar no dc_shell com list_libs.
set LIB_NAME [file rootname [file tail [lindex $target_library 0]]]
set TYP_CELL "NBUFFX4_RVT"
set TYP_PIN  "A"

# ============================================================
# Clocks
# ============================================================

# 1. clk: 2 GHz, always-on (banco SPI, PLL, pontas clk das pontes).
create_clock -name clk -period 0.5 [get_ports clk]
set_clock_uncertainty 0.05 [get_clocks clk]
set_clock_transition  0.05 [get_clocks clk]

# 2. sys_clk: saída do PLL. O AES trabalha a 1 GHz (divisor /2); o
#    divisor /1 fica fora da especificação do AES. Definido na saída do
#    PLL, que será tratado como caixa-preta; por isso create_clock e não
#    create_generated_clock. Manter igual ao SYS_CLK_PERIOD de aes.sdc.
create_clock -name sys_clk -period 1.0 [get_pins u_pll/o_sys_clk]
set_clock_uncertainty 0.05 [get_clocks sys_clk]
set_clock_transition  0.05 [get_clocks sys_clk]

# Clocks externos (spi_sclk e mem_clk): incerteza de setup folgada para o
# jitter do mestre externo. A de hold cobre só o skew interno, que não
# depende do período, e usa o mesmo valor de clk e sys_clk.

# 3. spi_sclk: até 25 MHz. RX na borda de subida, TX na de descida.
create_clock -name spi_sclk -period 40 [get_ports spi_sclk]
set_clock_uncertainty -setup 0.5  [get_clocks spi_sclk]
set_clock_uncertainty -hold  0.05 [get_clocks spi_sclk]
set_clock_transition  0.1 [get_clocks spi_sclk]

# 4. mem_clk: até 200 MHz, porto externo da memória.
create_clock -name mem_clk -period 5 [get_ports mem_clk]
set_clock_uncertainty -setup 0.2  [get_clocks mem_clk]
set_clock_uncertainty -hold  0.05 [get_clocks mem_clk]
set_clock_transition  0.1 [get_clocks mem_clk]

# ============================================================
# Relação entre os domínios (análise de CDC)
# ============================================================
# Os quatro clocks são assíncronos entre si
# (docs/reports/semana_07/cdc_analise.md): nenhuma travessia é analisada
# como caminho síncrono.
#
# Travessias com payload (bundled data) não podem ficar sem constraint: o
# dado precisa assentar antes de o qualificador sincronizado ser usado.
# Por isso clk <-> sys_clk e clk <-> spi_sclk usam set_max_delay de um
# período do clock de destino, sem checagem de hold. Um set_clock_groups
# entre esses pares viraria false path e anularia o set_max_delay.
#   clk -> sys_clk : snapshot cmd_* (356 bits), cmd_req, sys_release_n
#   sys_clk -> clk : sts_hold (12 bits), sts_req, cmd_ack
#   spi_sclk -> clk: frame_hold (40 bits), frame_req, response_ack
#   clk -> spi_sclk: response_hold (32 bits), response_req, frame_ack,
#                    liberação de ctrl_rst_n nos flops de spi_sclk
# O clock pré-CTS é ideal, então o atraso de clock não entra no valor.

set_max_delay 1.0  -from [get_clocks clk]      -to [get_clocks sys_clk]
set_max_delay 0.5  -from [get_clocks sys_clk]  -to [get_clocks clk]
set_max_delay 0.5  -from [get_clocks spi_sclk] -to [get_clocks clk]
# Meio período de spi_sclk: a resposta é capturada na borda de descida.
set_max_delay 20.0 -from [get_clocks clk]      -to [get_clocks spi_sclk]

set_false_path -hold -from [get_clocks clk]      -to [get_clocks sys_clk]
set_false_path -hold -from [get_clocks sys_clk]  -to [get_clocks clk]
set_false_path -hold -from [get_clocks spi_sclk] -to [get_clocks clk]
set_false_path -hold -from [get_clocks clk]      -to [get_clocks spi_sclk]

# Pares sem payload: spi_sclk e sys_clk não se comunicam diretamente.
set_false_path -from [get_clocks spi_sclk] -to [get_clocks sys_clk]
set_false_path -from [get_clocks sys_clk]  -to [get_clocks spi_sclk]

# mem_clk só alcança a memória. A troca de owner é protegida pelo latch
# (J1) e pelo contrato do mestre externo, não por timing entre clocks.
# O mux de clock da memória propaga sys_clk e mem_clk; o grupo impede que
# um seja analisado contra o outro.
set_clock_groups -asynchronous \
    -group [get_clocks mem_clk] \
    -group [get_clocks {clk sys_clk spi_sclk}]

# ============================================================
# Sinais assíncronos
# ============================================================

# rst_n é assíncrono e passa pelo sincronizador ctrl_rst_n (2 flops).
set_false_path -from [get_ports rst_n]

# pll_locked é assíncrono e passa por 2 flops em clk (no top e no SPI).
# Com o PLL como caixa-preta, o pino não tem clock associado.
set_false_path -from [get_pins u_pll/o_locked]

# ============================================================
# Input delay
# ============================================================

# SPI Mode 0: o mestre muda MOSI e CS na borda de descida e o MiniSoC
# amostra na subida. O delay é contado a partir da descida.
set inputs_spi [get_ports {spi_mosi spi_cs_n}]
set_input_delay 5.0 -clock spi_sclk -clock_fall $inputs_spi

# Interface MEMORY DATA, síncrona a mem_clk.
set inputs_mem [get_ports {mem_i_data* mem_i_wr_en mem_i_addr*}]
set_input_delay 1.0 -clock mem_clk $inputs_mem

# ============================================================
# Output delay
# ============================================================

# MISO sai na borda de descida de spi_sclk e o mestre amostra na subida.
set outputs_spi [get_ports spi_miso]
set_output_delay 5.0 -clock spi_sclk $outputs_spi

# Leitura da memória pelo mestre externo.
set outputs_mem [get_ports {mem_o_data*}]
set_output_delay 1.0 -clock mem_clk $outputs_mem

# ============================================================
# Fanout e ambiente
# ============================================================

set_max_fanout 16 [current_design]

set inputs_no_clks [remove_from_collection [all_inputs] [get_ports {clk spi_sclk mem_clk}]]
set_driving_cell -lib_cell $TYP_CELL -pin Y $inputs_no_clks

set cap_of_buffer [load_of $LIB_NAME/$TYP_CELL/$TYP_PIN]
set my_typical_load [expr 8.0 * $cap_of_buffer]

set_load $my_typical_load [all_outputs]
puts "INFO: Load de saida configurado para $my_typical_load (FO8)"
