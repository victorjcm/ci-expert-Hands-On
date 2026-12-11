# ============================================================
# Script de Síntese do bloco SPI (minisoc_spi)
# ============================================================
# Etapa 1 do fluxo bottom-up (SPI -> AES -> chip).
# Executar a partir da raiz do repositório: make synth_spi
# (log em syn/logs/synth_spi.log)
# Constraints: syn/spi.sdc
# Saídas: syn/reports/spi/ (relatórios) e syn/output/spi/ (ddc e netlist).
# O ddc gerado aqui é lido pela síntese do chip (syn/synth.tcl).

# ------------------------------------------------------------
# Carregar configuração
# ------------------------------------------------------------

set search_path [list . .. ./libs]
set target_library "saed32rvt_tt1v25c.db"
set link_library "* $target_library"

set DESIGN  minisoc_spi
set REP_DIR syn/reports/spi
set OUT_DIR syn/output/spi

file mkdir $REP_DIR
file mkdir $OUT_DIR

# Biblioteca de trabalho separada por etapa: a análise do SPI não se
# mistura com a do AES ou do chip.
file mkdir syn/work/spi
define_design_lib WORK -path syn/work/spi

# ------------------------------------------------------------
# Ler RTL
# ------------------------------------------------------------

# O $fatal do mailbox fica sob `ifndef SYNTHESIS. Conferir no log que o
# trecho não foi lido; se foi, acrescentar -define SYNTHESIS ao analyze.
analyze -format sverilog {
  rtl/minisoc_spi/minisoc_spi.sv
}

# ------------------------------------------------------------
# Elaborar
# ------------------------------------------------------------

# Conferir no log a tabela "Inferred memory devices": nenhum Latch.
elaborate $DESIGN
current_design $DESIGN
link

# ------------------------------------------------------------
# Constraints
# ------------------------------------------------------------

# source, e não read_sdc: o SDC usa comandos do DC fora do padrão SDC
# (load_of, puts) e a variável target_library.
source syn/spi.sdc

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
puts "INICIANDO SÍNTESE - $DESIGN"
puts "=================================================="

# Evita assign na netlist: portas ligadas à mesma net ou a constantes
# recebem buffer.
set_fix_multiple_port_nets -all -buffer_constants

compile_ultra

# ------------------------------------------------------------
# Relatórios pós-síntese
# ------------------------------------------------------------

redirect $REP_DIR/area.rpt {
  report_area
}

# Pior caminho de setup em cada grupo de clock (clk e spi_sclk).
redirect $REP_DIR/timing_setup.rpt {
  report_timing -max_paths 10
}

# Caminhos de hold. Antes da árvore de clock, o resultado é indicativo.
redirect $REP_DIR/timing_hold.rpt {
  report_timing -delay_type min -max_paths 10
}

# Potência com atividade de chaveamento padrão, sem SAIF (estimativa).
redirect $REP_DIR/power.rpt {
  report_power
}

redirect $REP_DIR/violations.rpt {
  report_constraint -all_violators
}

# Resumo de área, timing, células e violações.
redirect $REP_DIR/qor.rpt {
  report_qor
}

# Quantidade de células de cada tipo.
redirect $REP_DIR/reference.rpt {
  report_reference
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

# Nomes compatíveis com Verilog (ex.: barramentos e arrays sem escape).
change_names -rules verilog -hierarchy

write -format verilog -hierarchy -output $OUT_DIR/${DESIGN}_syn.v
write -format ddc -hierarchy -output $OUT_DIR/${DESIGN}.ddc

puts "\n=================================================="
puts "SÍNTESE CONCLUÍDA - $DESIGN"
puts "=================================================="
puts "Relatórios em $REP_DIR:"
puts "  clocks.rpt, check_timing.rpt, check_design.rpt"
puts "  area.rpt, timing_setup.rpt, timing_hold.rpt, power.rpt"
puts "  violations.rpt, qor.rpt, reference.rpt, latches.rpt"
puts "Netlist e ddc em $OUT_DIR:"
puts "  ${DESIGN}_syn.v"
puts "  ${DESIGN}.ddc"
puts "=================================================="

exit
