# ============================================================
# Constraints do bloco AES (minisoc_aes_top) - síntese isolada
# ============================================================
# Etapa 2 do fluxo bottom-up (SPI -> AES -> chip).
# Lido por syn/synth_aes.tcl depois do elaborate/link.
#
# O bloco tem um único clock: a porta clk, que no chip é o sys_clk
# gerado pelo PLL. Não há travessia de clock dentro do bloco.
# As portas recebem um orçamento de delay, conferido depois na síntese
# do chip.

# ============================================================
# Ambiente (load e driving cell para SAED32)
# ============================================================

# O nome da biblioteca precisa ser o mesmo da target_library carregada
# no script de síntese.
set LIB_NAME [file rootname [file tail [lindex $target_library 0]]]
set TYP_CELL "NBUFFX4_RVT"
set TYP_PIN  "A"

# ============================================================
# Clock
# ============================================================

# sys_clk: o AES trabalha a 1 GHz (divisor /2 do PLL sobre os 2 GHz de
# clk). O divisor /1 fica fora da especificação do AES. Se mudar, alterar
# também o período de sys_clk em syn/constraints.sdc.
set SYS_CLK_PERIOD 1.0
create_clock -name sys_clk -period $SYS_CLK_PERIOD [get_ports clk]
set_clock_uncertainty 0.05 [get_clocks sys_clk]
set_clock_transition  0.05 [get_clocks sys_clk]

# Orçamento das portas: 30% do período fica para a lógica fora do bloco.
set IO_DELAY [expr 0.3 * $SYS_CLK_PERIOD]

# ============================================================
# Input delay
# ============================================================

# rst_n: no chip é sys_rst_n, um flop em sys_clk (afirmação assíncrona,
# liberação síncrona). O input delay faz a ferramenta checar
# recovery/removal. rst_n também entra combinacionalmente em o_mem_wr_en.
set_input_delay $IO_DELAY -clock sys_clk [get_ports rst_n]

# i_start: XOR de dois flops da ponte de comando (cmd_req_sync ^ cmd_ack).
# i_mem_owned: saída do sincronizador de owner (aes_mem_owned).
set_input_delay $IO_DELAY -clock sys_clk [get_ports {i_start i_mem_owned}]

# Snapshot do comando: no chip vem de flops em clk, estáveis até o ack,
# e a travessia é limitada pelo set_max_delay clk -> sys_clk do chip.
# No bloco, tratado como entrada síncrona com o mesmo orçamento.
set_input_delay $IO_DELAY -clock sys_clk \
    [get_ports {i_key* i_iv* i_counter* i_num_blocks* i_mode* i_decrypt}]

# i_mem_data: leitura da memória (caixa-preta no chip). O orçamento
# representa o clock-to-q estimado da macro.
set_input_delay $IO_DELAY -clock sys_clk [get_ports i_mem_data*]

# ============================================================
# Output delay
# ============================================================

# Porto AES da memória: o orçamento representa o setup estimado da macro.
set_output_delay $IO_DELAY -clock sys_clk \
    [get_ports {o_mem_addr* o_mem_data* o_mem_wr_en}]

# Status: no chip vai para a ponte de status (sts_hold) e, no caso de
# o_busy, também para o enable do latch de owner da memória.
set_output_delay $IO_DELAY -clock sys_clk \
    [get_ports {o_busy o_done o_error o_blocks_done*}]

# ============================================================
# Fanout e ambiente
# ============================================================

set_max_fanout 16 [current_design]

set inputs_no_clks [remove_from_collection [all_inputs] [get_ports clk]]
set_driving_cell -lib_cell $TYP_CELL -pin Y $inputs_no_clks

set cap_of_buffer [load_of $LIB_NAME/$TYP_CELL/$TYP_PIN]
set my_typical_load [expr 8.0 * $cap_of_buffer]

set_load $my_typical_load [all_outputs]
puts "INFO: Load de saida configurado para $my_typical_load (FO8)"
