# ============================================================
# Script de Síntese do bloco AES (minisoc_aes_top)
# ============================================================
# Etapa 2 do fluxo bottom-up (SPI -> AES -> chip).
# Executar a partir da raiz do repositório: make synth_aes
# (log em syn/logs/synth_aes.log)
# Constraints: syn/aes.sdc
# Saídas: syn/reports/aes/ (relatórios) e syn/output/aes/ (ddc e netlist).
# O ddc gerado aqui é lido pela síntese do chip (syn/synth.tcl).

# ------------------------------------------------------------
# Carregar configuração
# ------------------------------------------------------------

# Biblioteca SAED32, search_path e DesignWare (comum às três etapas).
source syn/.synopsys_dc.setup

# Sem a biblioteca, a síntese não tem células para mapear: parar aqui.
if {[which $target_library] == ""} {
  puts "ERRO: $target_library nao encontrada no search_path ($search_path)."
  exit 1
}

set DESIGN  minisoc_aes_top
set REP_DIR syn/reports/aes
set OUT_DIR syn/output/aes

file mkdir $REP_DIR
file mkdir $OUT_DIR

# Biblioteca de trabalho separada por etapa.
file mkdir syn/work/aes
define_design_lib WORK -path syn/work/aes

# ------------------------------------------------------------
# Ler RTL
# ------------------------------------------------------------

# Transformações primeiro, depois expansão de chave, datapath e controle.
if {![analyze -format sverilog {
  rtl/minisoc_aes/minisoc_aes_sbox.sv
  rtl/minisoc_aes/minisoc_aes_sub_bytes.sv
  rtl/minisoc_aes/minisoc_aes_shift_rows.sv
  rtl/minisoc_aes/minisoc_aes_mix_columns.sv
  rtl/minisoc_aes/minisoc_aes_add_round_key.sv
  rtl/minisoc_aes/minisoc_aes_inv_sbox.sv
  rtl/minisoc_aes/minisoc_aes_inv_sub_bytes.sv
  rtl/minisoc_aes/minisoc_aes_inv_shift_rows.sv
  rtl/minisoc_aes/minisoc_aes_inv_mix_columns.sv
  rtl/minisoc_aes/minisoc_aes_key_exp.sv
  rtl/minisoc_aes/minisoc_aes_dp.sv
  rtl/minisoc_aes/minisoc_aes_top.sv
}]} {
  puts "ERRO: analyze de $DESIGN falhou. Ver as mensagens acima."
  exit 1
}

# ------------------------------------------------------------
# Elaborar
# ------------------------------------------------------------

# Conferir no log a tabela "Inferred memory devices": nenhum Latch.
# Qualquer erro de elaborate ou link encerra o script: sem design, os
# comandos seguintes só gerariam erros em cascata e relatórios vazios.
if {![elaborate $DESIGN]} {
  puts "ERRO: elaborate de $DESIGN falhou. Ver as mensagens acima."
  exit 1
}
current_design $DESIGN
if {![link]} {
  puts "ERRO: link de $DESIGN falhou. Ver as mensagens acima."
  exit 1
}

# ------------------------------------------------------------
# Constraints
# ------------------------------------------------------------

# source, e não read_sdc: o SDC usa comandos do DC fora do padrão SDC
# (load_of, puts) e a variável target_library.
source syn/aes.sdc

# Validação das constraints: clocks criados e cobertura do SDC
# (registradores sem clock, portas sem delay, loops combinacionais).
redirect $REP_DIR/clocks.rpt {
  report_clocks
}

redirect $REP_DIR/check_timing.rpt {
  check_timing
}

# ------------------------------------------------------------
# Verificação do design
# ------------------------------------------------------------

puts "\n=================================================="
puts "CHECK DESIGN - $DESIGN"
puts "=================================================="

redirect $REP_DIR/check_design.rpt {
  check_design
}

# ------------------------------------------------------------
# Síntese
# ------------------------------------------------------------

puts "\n=================================================="
puts "INICIANDO SINTESE - $DESIGN"
puts "=================================================="

# Evita assign na netlist: portas ligadas à mesma net ou a constantes
# recebem buffer.
set_fix_multiple_port_nets -all -buffer_constants

# -no_autoungroup mantém key_exp, dp e as transformações como blocos
# separados, para a área e a potência por subbloco.
# Mais esforço de otimização de timing (execução 2; o baseline usou
# compile_ultra sem ele). Nesta versão do DC a opção
# -timing_high_effort_script é ignorada (OPT-1342); o esforço extra é
# ligado pela variável oculta compile_timing_high_effort.
set compile_timing_high_effort true
compile_ultra -no_autoungroup

# ------------------------------------------------------------
# Relatórios pós-síntese
# ------------------------------------------------------------

redirect $REP_DIR/area.rpt {
  report_area -hierarchy
}

# Caminhos críticos de setup em sys_clk.
redirect $REP_DIR/timing_setup.rpt {
  report_timing -max_paths 10
}

# Caminhos de hold. Antes da árvore de clock, o resultado é indicativo.
redirect $REP_DIR/timing_hold.rpt {
  report_timing -delay_type min -max_paths 10
}

# Potência por subbloco, com atividade de chaveamento padrão, sem SAIF
# (estimativa).
redirect $REP_DIR/power.rpt {
  report_power -hierarchy
}

redirect $REP_DIR/violations.rpt {
  report_constraint -all_violators
}

# Resumo de área, timing, células e violações.
redirect $REP_DIR/qor.rpt {
  report_qor
}

# Quantidade de células de cada tipo por subbloco.
redirect $REP_DIR/reference.rpt {
  report_reference -hierarchy
}

# Critério de aceite: nenhum latch na lógica sintetizada.
redirect $REP_DIR/latches.rpt {
  set latches [all_registers -level_sensitive]
  echo "Latches em $DESIGN: [sizeof_collection $latches]"
  if {[sizeof_collection $latches] > 0} {
    query_objects $latches
  }
}

# ------------------------------------------------------------
# Exportar netlist e ddc
# ------------------------------------------------------------

# Nomes compatíveis com Verilog (ex.: round_keys_q sem escape).
change_names -rules verilog -hierarchy

write -format verilog -hierarchy -output $OUT_DIR/${DESIGN}_syn.v
write -format ddc -hierarchy -output $OUT_DIR/${DESIGN}.ddc

puts "\n=================================================="
puts "SINTESE CONCLUIDA - $DESIGN"
puts "=================================================="
puts "Relatorios em $REP_DIR:"
puts "  clocks.rpt, check_timing.rpt, check_design.rpt"
puts "  area.rpt, timing_setup.rpt, timing_hold.rpt, power.rpt"
puts "  violations.rpt, qor.rpt, reference.rpt, latches.rpt"
puts "Netlist e ddc em $OUT_DIR:"
puts "  ${DESIGN}_syn.v"
puts "  ${DESIGN}.ddc"
puts "=================================================="

