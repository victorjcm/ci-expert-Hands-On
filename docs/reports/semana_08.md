# Semana 8 — Síntese inicial

## O que foi feito

O RTL v1.0 foi sintetizado no Design Compiler com a biblioteca SAED32, em fluxo bottom-up: primeiro o SPI, depois o AES e por fim o chip completo, que reaproveita os dois blocos já sintetizados. O PLL e a memória entraram como caixas-pretas.

| Implementação / verificação | Ponto de entrega | Status |
| --- | --- | --- |
| Scripts [synth_spi.tcl](../../syn/synth_spi.tcl), [synth_aes.tcl](../../syn/synth_aes.tcl) e [synth.tcl](../../syn/synth.tcl), chamados por `make synth` (ou `synth_spi`, `synth_aes`, `synth_top`). Cada etapa para com erro se `analyze`, `elaborate` ou `link` falharem. | Scripts de síntese | ✅ |
| Constraints [spi.sdc](../../syn/spi.sdc), [aes.sdc](../../syn/aes.sdc) e [constraints.sdc](../../syn/constraints.sdc) (chip): quatro clocks, grupos assíncronos entre domínios, delays de I/O, driving cell e carga. | SDC | ✅ |
| Stubs [minisoc_pll_mock_bb.sv](../../syn/bbox/minisoc_pll_mock_bb.sv) e [minisoc_memory_bb.sv](../../syn/bbox/minisoc_memory_bb.sv), só com portas, com `dont_touch`. A ferramenta confirmou os dois como vazios (`LINT-55`). | PLL e memória como caixas-pretas | ✅ |
| Netlists `*_syn.v` e `.ddc` gerados em `syn/output/spi`, `syn/output/aes` e `syn/output/top`, que não são versionados. | Netlist | ✅ gerada pelo `make synth` |
| Relatórios de timing, área, potência, latches e `check_design` dos três blocos, gerados em `syn/reports/`; os principais trechos estão neste relatório. | Relatório de baseline | ✅ |
| Síntese sem erros e sem latches nos três blocos. | Critério de aceitação | ✅ |
| Timing atendido ou plano de correção documentado. | Critério de aceitação | ❌ timing não atendido; plano na seção de sugestões |

### Condições da execução

| Item | Valor |
| --- | --- |
| Data | 11/12/2026 (`make clean` + `make synth`) |
| Ferramenta | Design Compiler X-2025.06-SP2, `compile_ultra` (com `-no_autoungroup` no AES e no chip) |
| Biblioteca | `saed32rvt_tt1p05v25c`: típica, 1,05 V, 25 °C |
| Fios e clocks | wire load model (sem layout), clocks ideais |

| Clock | Período | Frequência | Origem |
| --- | --- | --- | --- |
| `clk` | 0,5 ns | 2 GHz (fixo, sem divisor) | porta `clk` |
| `sys_clk` | 0,5 ns | 2 GHz (divisor /1, pior caso) | saída do PLL (`u_pll/o_sys_clk`) |
| `spi_sclk` | 40 ns | 25 MHz | porta `spi_sclk` |
| `mem_clk` | 5 ns | 200 MHz | porta `mem_clk` |

## Resultados

### Resumo

| | SPI | AES | Chip |
| --- | --- | --- | --- |
| Erros / latches | 0 / 0 | 0 / 0 | 0 / 0 |
| Pior folga de setup | −0,16 ns (`clk`) | −5,64 ns (`sys_clk`) | −5,64 ns (`sys_clk`) |
| Endpoints violando setup | 395 | 2.611 | 3.333 |
| Hold | atendido | atendido | atendido |
| Área de células (µm²) | 8.382 | 130.317 | 143.887 |
| Área total com fios (µm²) | 10.455 | 157.723 | 177.876 |
| Células sequenciais | 559 | 2.556 | 3.518 |
| Potência | 6,69 mW | 49,3 mW | ≈ 61 mW (estimada)* |

\* O `power.rpt` do chip mostra 2,27 W. O valor não é válido: 2,21 W são atribuídos às saídas da caixa-preta do PLL, cuja atividade a ferramenta não conhece (aviso `PWR-428`). A estimativa soma AES (48,4 mW), SPI (6,66 mW) e a lógica do top (~6,3 mW).

### SPI

```text
  Timing Path Group 'clk'                    Timing Path Group 'spi_sclk'
  Levels of Logic:               8.00        Levels of Logic:               2.00
  Critical Path Length:          0.58        Critical Path Length:          0.20
  Critical Path Slack:          -0.16        Critical Path Slack:           9.30
  Critical Path Clk Period:      0.50        Critical Path Clk Period:     40.00
  No. of Violating Paths:      395.00        No. of Violating Paths:        0.00
  No. of Hold Violations:        0.00        No. of Hold Violations:        0.00
```
<sub>`qor.rpt` do SPI, com os dois grupos lado a lado</sub>

O lado serial (`spi_sclk`) tem folga de 9,30 ns. No lado `clk`, o banco de registradores e a cópia da resposta (`response_hold`) violam por até 0,16 ns: o pior caminho tem 8 portas, entre a decisão do mailbox, a decodificação do endereço e o mux de leitura, tudo em um ciclo de 0,5 ns. 47% da área são flip-flops do banco, e 86% da potência está na rede de clock.

### AES

```text
  Startpoint: u_dp/state_q_reg[20]
  Endpoint: u_dp/state_q_reg[108]
  Path Group: sys_clk
  u_dp/state_q_reg[20]/Q (DFFARX1_RVT)                    0.11       0.11 r
  u_dp/u_inv_sub/g_sbox[1].u_inv_sbox/i_byte[4]           0.00       0.41 r
  ...  (cerca de 40 portas dentro da S-box inversa)
  u_dp/u_inv_sub/g_sbox[1].u_inv_sbox/o_byte[7]           0.00       4.44 r
  u_dp/u_add/U64/Y (XOR2X1_RVT)                           0.28       4.88 f
  ...  (InvMixColumns)
  u_dp/state_q_reg[108]/D (DFFARX1_RVT)                   0.11       6.07 r
  data required time                                                 0.42
  slack (VIOLATED)                                                  -5.64
```
<sub>`timing_setup.rpt` do AES (resumido)</sub>

| Trecho do pior caminho (decriptação) | Tempo | % |
| --- | ---: | ---: |
| flop + InvShiftRows | 0,41 ns | 7% |
| **S-box inversa** | **4,03 ns** | **66%** |
| mux + AddRoundKey | 0,44 ns | 7% |
| InvMixColumns | 0,92 ns | 15% |
| mux + chegada ao flop | 0,27 ns | 4% |

Nenhum flip-flop do AES atende 0,5 ns. Além da rodada, também violam o controle do `minisoc_aes_top` (até −4,05 ns) e as round keys (−1,61 ns). Na área, as 16 S-boxes inversas ocupam 42% do AES, e cada uma é ~3,3 vezes maior que uma S-box direta. A expansão de chave, com 1.408 flops, consome 47% da potência do AES.

### Chip completo

```text
  Timing Path Group 'clk'        Timing Path Group 'spi_sclk'   Timing Path Group 'sys_clk'
  Levels of Logic:      7.00     Levels of Logic:      2.00     Levels of Logic:     53.00
  Critical Path Length: 1.95     Critical Path Length: 1.46     Critical Path Length: 6.07
  Critical Path Slack: -1.53     Critical Path Slack:  8.04     Critical Path Slack: -5.64
  No. of Violating Paths: 764    No. of Violating Paths: 0      No. of Violating Paths: 2569
  No. of Hold Violations: 0      No. of Hold Violations: 0      No. of Hold Violations: 0
```
<sub>`qor.rpt` do chip, com os três grupos lado a lado</sub>

| Clock | Pior folga | Endpoints violando | Origem do pior caminho | Frequência máxima estimada |
| --- | ---: | ---: | --- | --- |
| `sys_clk` | −5,64 ns | 2.569 | rodada de decriptação do AES | ≈ 163 MHz |
| `clk` | −1,53 ns | 764 | enable do snapshot de comando do top, que carrega 357 flops | ≈ 490 MHz |
| `spi_sclk` | +8,04 ns | 0 | saída `spi_miso` | atende |
| `mem_clk` | — | — | sem caminhos: a memória é caixa-preta | — |

```text
  cmd_ack_sync_reg/QN (DFFARX1_RVT)        0.08       0.08 r
  U764/Y (XOR2X1_RVT)                      0.31       0.39 f
  U767/Y (OR3X2_RVT)                       0.20       0.59 f
  U776/Y (INVX0_RVT)                       0.24       0.83 r
  U499/Y (INVX0_RVT)                       0.20       1.03 f
  U827/Y (INVX0_RVT)                       0.22       1.25 r
  U894/Y (NBUFFX2_RVT)                     0.34       1.59 r
  U578/Y (AO21X1_RVT)                      0.24       1.83 r
  cmd_key_reg[68]/D (DFFARX1_RVT)          0.13       1.95 r
  slack (VIOLATED)                                   -1.53
```
<sub>`timing_setup.rpt` do chip: pior caminho de `clk`</sub>

A lógica do enable tem só duas portas. Metade do atraso (~1,0 ns) vem da árvore de buffers que leva o sinal aos 357 flops, com o wire load model do chip (`280000`).

| Parte do chip | Área de células (µm²) | % |
| --- | ---: | ---: |
| AES: datapath | 83.029 | 57,7% |
| AES: expansão de chave | 30.052 | 20,9% |
| AES: registradores e controle | 17.236 | 12,0% |
| SPI | 8.382 | 5,8% |
| Lógica do top (pontes, resets, sincronizadores) | 5.188 | 3,6% |
| **Total** | **143.887** | 100% |

A área do PLL e da memória não está incluída, porque os stubs são vazios.

### Avisos do `check_design`

| Bloco | Avisos | Motivo |
| --- | --- | --- |
| SPI | 2 `LINT-1`, 2 `LINT-2` | células e nets genéricas sem carga, removidas no `compile_ultra` |
| AES | 256 `LINT-29`, 8 `LINT-2` | ShiftRows e InvShiftRows ligam entrada direto à saída (é o comportamento do bloco) |
| Chip | 2 `LINT-1`, 3 `LINT-55` | `LINT-55` confirma que PLL e memória são caixas-pretas |

Nenhum aviso indica erro de RTL.

### O que não está coberto

- Interface AES ↔ memória e pinos do PLL no chip: sem modelo de timing das caixas-pretas, nenhum caminho termina nesses pinos. A interface com a memória só foi verificada na síntese do AES isolado.
- Apenas o corner típico; clocks ideais e fios estimados pelo wire load model.
- Potência sem atividade de simulação (SAIF), com a taxa de comutação padrão da ferramenta.

## Sugestões de melhorias

O fator comum é o período de 0,5 ns em `clk` e `sys_clk`. Descontados o clock→Q, o setup e a incerteza, sobram ~0,34 ns de lógica, o que equivale a 4 a 6 portas no SAED32. O `clk` é fixo em 2 GHz, porque não passa pelo divisor do PLL, então as violações do SPI e do top só podem ser resolvidas no RTL ou nas constraints; só o AES, em `sys_clk`, pode rodar mais devagar com os divisores. Cada bloco tem, além disso, um ponto que concentra a violação:

| Bloco | Problema encontrado | Sugestão | Impacto esperado |
| --- | --- | --- | --- |
| AES | S-box inversa calculada por exponenciação em GF(2⁸): 4,03 ns e 42% da área do AES | Trocar pela tabela da FIPS-197 (Figura 14), como a S-box direta | maior ganho isolado de timing e de área |
| AES | Uma rodada inteira por ciclo: mesmo sem a S-box inversa, o caminho passa de 0,5 ns | Pipeline dentro da rodada (por exemplo, registrar entre SubBytes e MixColumns) | muda a latência; exige nova verificação |
| AES | Controle com incremento de 64 bits (`counter_q`), comparações de 32 bits (`config_valid`) e XOR/mux de 128 bits em um ciclo | Dividir o incremento, registrar as comparações um ciclo antes | reduz −4,05 ns no controle |
| AES | Expansão de chave: mux 11:1 de 128 bits + S-box + cadeia de XOR | Calcular a próxima chave a partir de um registrador fixo, sem o mux | reduz −1,61 ns |
| Top | Um enable para 357 flops do snapshot (árvore de buffers ~1 ns) | Registrar e duplicar o enable antes de distribuir | reduz −1,53 ns em `clk` |
| SPI | Decisão do mailbox, decodificação e mux de leitura em um ciclo | Separar a decodificação e a ação em dois ciclos (o frame fica estável vários ciclos) | resolve −0,16 ns |
| AES | `sys_clk` a 2 GHz no divisor /1 | Confirmar com o instrutor qual divisor do PLL deve ser considerado no timing (`clk` é fixo em 2 GHz) | define se o AES precisa de mudanças de arquitetura |
| Chip | Wire load model `280000` pessimista para nets locais; potência do chip inválida | Síntese em modo topográfico (precisa das bibliotecas físicas do SAED32) e SAIF da simulação | números de timing e potência mais realistas |

**Correção aplicada depois da síntese:** a S-box inversa ([minisoc_aes_inv_sbox.sv](../../rtl/minisoc_aes/minisoc_aes_inv_sbox.sv)) já foi trocada pela tabela da FIPS-197. A nova versão ainda não foi simulada nem sintetizada, então os resultados acima são da versão calculada. As demais sugestões ficam registradas e não foram implementadas.

## Recomendações de melhorias nos constraints

**1. Limite de fanout baixo.** O `set_max_fanout 8` obriga a ferramenta a dividir qualquer sinal que vá para muitos flops em uma árvore de buffers com vários estágios. Isso não aparece como violação, porque o limite é sempre respeitado, mas aparece como atraso: no top, o enable que carrega o snapshot de comando atravessa vários inversores pequenos antes de chegar aos flops, e essa árvore responde por cerca de metade do pior caminho de `clk`. Um limite maior pode reduzir os estágios, mas também deixa cada estágio mais carregado, então só uma nova síntese mostra se compensa.

**2. Liberação do reset não é verificada.** A checagem de recovery/removal está desligada no fluxo, então a ferramenta não analisa o instante em que os resets assíncronos são soltos. O reset do AES, que chega a milhares de flops em um ciclo de 0,5 ns, provavelmente teria problema de timing que hoje não aparece em nenhum relatório.

**3. Sem limite de transição.** Os SDC não definem `set_max_transition`, então vale o limite padrão da biblioteca, que é folgado para clocks de 0,5 ns. Com isso, a ferramenta aceita bordas lentas em nets muito carregadas, e o modelo de fio tende a subestimá-las. Um limite próprio para os domínios de 2 GHz deixaria a netlist mais realista. Não melhora a folga diretamente, mas evita que a síntese esconda bordas lentas que apareceriam depois do layout.

**4. Travessias de clock mais apertadas que o necessário.** Os dados que atravessam de um domínio para outro ficam parados por dois ou três ciclos antes de serem usados, mas o SDC exige que cheguem em um só. Isso cria violações que não existem de fato no SPI e, provavelmente, no status do top e na síntese isolada do AES. Um limite de dois períodos, só para esses dados, seria uma correção legítima.

**5. Memória e PLL sem timing.** Como são caixas-pretas vazias, nenhum caminho entra ou sai delas: a interface entre o AES e a memória não é verificada no chip, e as constraints da porta externa da memória ficam sem efeito. O resultado é que parte do chip simplesmente não está sendo analisada.

## Pendências

- Executar `make run` para validar a S-box inversa em tabela.
- Repetir `make synth` e comparar com este baseline.
- Confirmar com o instrutor qual divisor do PLL deve ser considerado no timing de `sys_clk` (`clk` é fixo em 2 GHz).
