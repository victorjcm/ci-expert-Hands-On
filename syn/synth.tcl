# ============================================================
# Script de Síntese do MiniSoC AES (minisoc_top)
# ============================================================
# Etapa 3 do fluxo bottom-up (SPI -> AES -> chip).
# Executar a partir da raiz do repositório: make synth_top
# (log em syn/logs/synth_top.log). make synth roda as três etapas.
# Constraints: syn/constraints.sdc
# Requer os ddc das etapas anteriores (make synth_spi e make synth_aes).
# PLL e memória entram como caixas-pretas (syn/bbox/).
# Saídas: syn/reports/top/ (relatórios) e syn/output/top/ (ddc e netlist).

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

set DESIGN  minisoc_top
set REP_DIR syn/reports/top
set OUT_DIR syn/output/top

set SPI_DDC syn/output/spi/minisoc_spi.ddc
set AES_DDC syn/output/aes/minisoc_aes_top.ddc

foreach ddc [list $SPI_DDC $AES_DDC] {
  if {![file exists $ddc]} {
    puts "ERRO: $ddc nao encontrado. Rodar antes make synth_spi e make synth_aes."
    exit 1
  }
}

file mkdir $REP_DIR
file mkdir $OUT_DIR

# Biblioteca de trabalho separada por etapa.
file mkdir syn/work/top
define_design_lib WORK -path syn/work/top

# ------------------------------------------------------------
# Ler blocos já sintetizados e o RTL de integração
# ------------------------------------------------------------

# SPI e AES vêm mapeados das etapas 1 e 2. O RTL deles não é lido aqui.
read_ddc $SPI_DDC
read_ddc $AES_DDC

# Stubs do PLL e da memória (só portas) no lugar do RTL, e o top.
if {![analyze -format sverilog {
  syn/bbox/minisoc_pll_mock_bb.sv
  syn/bbox/minisoc_memory_bb.sv
  rtl/minisoc_top.sv
}]} {
  puts "ERRO: analyze de $DESIGN falhou. Ver as mensagens acima."
  exit 1
}

# ------------------------------------------------------------
# Elaborar
# ------------------------------------------------------------

# Conferir no log a tabela "Inferred memory devices" do top: nenhum Latch.
# O link resolve u_spi e u_aes com os designs lidos dos ddc.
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

# Blocos preservados: o compile do top mapeia só a lógica de integração
# (resets, pontes de comando e status, sincronizador de owner).
# Caixas-pretas preservadas: sem dont_touch, os stubs vazios seriam removidos.
set_dont_touch [get_cells {u_spi u_aes u_pll u_mem}]

# ------------------------------------------------------------
# Constraints
# ------------------------------------------------------------

# Lido depois do link: o SDC usa os pinos u_pll/o_sys_clk e u_pll/o_locked.
# source, e não read_sdc: o SDC usa comandos do DC fora do padrão SDC
# (load_of, puts) e a variável target_library.
source syn/constraints.sdc

# Validação das constraints: clocks criados e cobertura do SDC
# (registradores sem clock, portas sem delay, loops combinacionais).
# Os pinos das caixas-pretas aparecem sem constraint: não há modelo de
# timing do PLL e da memória.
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

# Avisos esperados: saídas não acionadas nos stubs u_pll e u_mem.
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

# Mais esforço de otimização de timing (execução 2; o baseline usou
# compile_ultra sem ele). Nesta versão do DC a opção
# -timing_high_effort_script é ignorada (OPT-1342); o esforço extra é
# ligado pela variável oculta compile_timing_high_effort. Só a lógica
# do top é otimizada: SPI e AES estão com dont_touch.
set compile_timing_high_effort true
compile_ultra -no_autoungroup

# ------------------------------------------------------------
# Relatórios pós-síntese
# ------------------------------------------------------------

redirect $REP_DIR/area.rpt {
  report_area -hierarchy
}

# Pior caminho de setup em cada grupo de clock (clk, sys_clk, spi_sclk,
# mem_clk), incluindo as fronteiras entre os blocos.
redirect $REP_DIR/timing_setup.rpt {
  report_timing -max_paths 10
}

# Caminhos de hold. Antes da árvore de clock, o resultado é indicativo.
redirect $REP_DIR/timing_hold.rpt {
  report_timing -delay_type min -max_paths 10
}

# Potência por bloco, com atividade de chaveamento padrão, sem SAIF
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

# Quantidade de células de cada tipo por bloco (ex.: flops do snapshot).
redirect $REP_DIR/reference.rpt {
  report_reference -hierarchy
}

# Critério de aceite: nenhum latch na lógica sintetizada. O latch de
# owner da memória fica dentro da caixa-preta.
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

# Netlist hierárquica do chip: inclui SPI e AES mapeados e os módulos
# vazios do PLL e da memória.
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

