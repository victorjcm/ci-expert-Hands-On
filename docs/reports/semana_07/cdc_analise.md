# Análise de CDC — MiniSoC AES RTL v1.0

**Data:** 06/12/2026. **RTL analisado:** revisões `8ca7f03` e `a18d29e`, idênticas em `rtl/`.

**Método:** revisão estrutural do RTL, por leitura. Nenhuma ferramenta de CDC foi executada. A revisão identifica cada sinal que passa de um domínio de clock ou de reset para outro e confere o mecanismo usado. Os resultados de simulação de 05/12/2026 complementam a revisão, mas a simulação não modela metaestabilidade. Se uma ferramenta de CDC estiver disponível, ela deve confirmar estes resultados.

## 1. Domínios

| Domínio de clock | Frequência | Origem | Lógica |
| --- | --- | --- | --- |
| `clk` | 2 GHz | Porta de topo | Banco SPI, PLL, resets de controle e pontas `clk` das pontes |
| `sys_clk` | `clk`/1, /2, /4 ou /8 | `u_pll.o_sys_clk`, com gate | Engine AES, porto AES da memória e pontas `sys_clk` das pontes |
| `spi_sclk` | ≤ 25 MHz | Porta de topo | RX (borda de subida) e TX/resposta (borda de descida) do SPI |
| `mem_clk` | ≤ 200 MHz | Porta de topo | Porto externo da memória quando o mestre externo é owner |

| Reset | Tipo | Gerado em | Consumidores |
| --- | --- | --- | --- |
| `rst_n` | Porta de topo, assíncrono | — | Somente o sincronizador `ctrl_rst_n` |
| `ctrl_rst_n` | Afirmação assíncrona, liberação síncrona a `clk` | [minisoc_top.sv:84](../../../rtl/minisoc_top.sv) | SPI, PLL, `sys_release_n` |
| `sys_release_n` | Flop em `clk` | [minisoc_top.sv:97](../../../rtl/minisoc_top.sv) | Pontas `clk` das pontes e sincronizador de `sys_rst_n` |
| `sys_rst_n` | Afirmação assíncrona, liberação síncrona a `sys_clk` | [minisoc_top.sv:111](../../../rtl/minisoc_top.sv) | Engine AES e pontas `sys_clk` das pontes |
| `spi_cs_n` | Porta de topo, usada como reset assíncrono | — | Contador/shift de RX e TX do SPI |

Embora `sys_clk` derive de `clk`, os dois são tratados como assíncronos, conforme a declaração de grupos assíncronos prevista para a Semana 8.

## 2. Critérios aplicados

| Tipo de travessia | Esquema aceito |
| --- | --- |
| Controle de 1 bit | Origem registrada, sem lógica combinacional antes do 1º estágio; dois flops no destino com `ASYNC_REG`. |
| Barramento | Dado registrado na origem e estável enquanto um qualificador de 1 bit é sincronizado; o destino só captura quando o qualificador muda; a origem só altera o dado depois do ack sincronizado. |
| Reset | Afirmação assíncrona e liberação síncrona ao clock do destino, ou liberação sem atividade de clock comprovada pelo protocolo. |
| Seleção e gate de clock | Mudança somente com os clocks envolvidos em nível baixo. |

## 3. Travessias de clock

| ID | Origem → destino | Sinais | Esquema | RTL | Resultado |
| --- | --- | --- | --- | --- | --- |
| C1 | `spi_sclk` → `clk` | `frame_req` | Toggle, 2 FFs | [minisoc_spi.sv:63-103](../../../rtl/minisoc_spi/minisoc_spi.sv) | OK |
| C2 | `spi_sclk` → `clk` | `frame_hold[39:0]` | Barramento qualificado por `frame_req_sync`/`frame_pending`; mantido até o ack | [minisoc_spi.sv:72-76, 147-190](../../../rtl/minisoc_spi/minisoc_spi.sv) | OK |
| C3 | `clk` → `spi_sclk` | `frame_ack` | 2 FFs na subida de `spi_sclk` | [minisoc_spi.sv:69-71](../../../rtl/minisoc_spi/minisoc_spi.sv) | OK |
| C4 | `clk` → `spi_sclk` (descida) | `response_req` | Toggle, 2 FFs | [minisoc_spi.sv:196-207](../../../rtl/minisoc_spi/minisoc_spi.sv) | OK |
| C5 | `clk` → `spi_sclk` (descida) | `response_hold[31:0]` | Barramento qualificado por `response_pending`; mantido até o ack | [minisoc_spi.sv:161-162, 208-213](../../../rtl/minisoc_spi/minisoc_spi.sv) | OK |
| C6 | `spi_sclk` (descida) → `clk` | `response_ack` | 2 FFs | [minisoc_spi.sv:98-99](../../../rtl/minisoc_spi/minisoc_spi.sv) | OK |
| C7 | PLL → `clk` | `pll_locked` → `locked_sync` (SPI) | 2 FFs | [minisoc_spi.sv:100-101](../../../rtl/minisoc_spi/minisoc_spi.sv) | OK |
| C8 | PLL → `clk` | `pll_locked` → `pll_locked_sync` (top) | 2 FFs | [minisoc_top.sv:97-108](../../../rtl/minisoc_top.sv) | OK |
| C9 | `clk` → `sys_clk` | `cmd_req` | Toggle, 2 FFs; pulso local `aes_start = cmd_req_sync ^ cmd_ack` entre flops do destino | [minisoc_top.sv:158-170](../../../rtl/minisoc_top.sv) | OK |
| C10 | `clk` → `sys_clk` | `cmd_key`, `cmd_iv`, `cmd_counter`, `cmd_num_blocks`, `cmd_mode`, `cmd_decrypt` (356 bits) | Barramento qualificado por `aes_start`; o engine só usa os campos em IDLE com START | [minisoc_top.sv:129-153](../../../rtl/minisoc_top.sv), [minisoc_aes_top.sv:53-55, 99-119](../../../rtl/minisoc_aes/minisoc_aes_top.sv) | OK |
| C11 | `sys_clk` → `clk` | `cmd_ack` | 2 FFs | [minisoc_top.sv:141-142](../../../rtl/minisoc_top.sv) | OK |
| C12 | `sys_clk` → `clk` | `sts_req` | Toggle, 2 FFs | [minisoc_top.sv:198-212](../../../rtl/minisoc_top.sv) | OK |
| C13 | `sys_clk` → `clk` | `sts_hold[11:0]` | Barramento qualificado por `sts_req_sync != sts_ack`; mantido até o ack | [minisoc_top.sv:180-212](../../../rtl/minisoc_top.sv) | OK |
| C14 | `clk` → `sys_clk` | `sts_ack` | 2 FFs | [minisoc_top.sv:187-188](../../../rtl/minisoc_top.sv) | OK |
| C15 | Latch da memória → `sys_clk` | `mem_owner_aes` → `aes_mem_owned` | 2 FFs | [minisoc_top.sv:218-226](../../../rtl/minisoc_top.sv) | OK |
| C16 | `clk`, `sys_clk`, `mem_clk` → latch de owner | D = `cfg_mem_sel_aes`; enable = `!mem_clk && !sys_clk && !aes_busy` | Latch transparente só com os dois clocks baixos e o AES ocioso | [minisoc_memory.sv:33-36](../../../rtl/minisoc_mem/minisoc_memory.sv) | Justificada (J1) |
| C17 | Latch → clock da memória | `port_clk = owner ? sys_clk : mem_clk` e mux de endereço, dado e write-enable | Seleção muda só com os dois clocks baixos | [minisoc_memory.sv:38-41](../../../rtl/minisoc_mem/minisoc_memory.sv) | Justificada (J2) |
| C18 | Porto da memória → `mem_clk` e `sys_clk` | `read_data_q` → `mem_o_data`, `aes_o_data` | Registrador de leitura único, usado só pelo owner | [minisoc_memory.sv:42-52](../../../rtl/minisoc_mem/minisoc_memory.sv) | Justificada (J3) |
| C19 | `clk` → descida do clock selecionado (PLL) | `lock_request && i_enable` → `gate_q`; `o_sys_clk = selected_clk & gate_q` | Clock derivado de `clk`; gate atualizado na descida | [minisoc_pll_mock.sv:68-76](../../../rtl/minisoc_pll/minisoc_pll_mock.sv) | Justificada (J4) |

Também foram revisadas as ligações que **não** cruzam domínio: `cfg_*` → PLL e ponte de comando, `ctl_status` → leitura de AES_STATUS no SPI, e o porto AES da memória com `sys_clk`. Todas ficam dentro de um único domínio; a última passa pelo mux de clock (C17) e fica para a análise de timing da Semana 8.

## 4. Travessias de reset

| ID | Reset → domínio | RTL | Análise | Resultado |
| --- | --- | --- | --- | --- |
| R1 | `rst_n` → `clk` | [minisoc_top.sv:84-93](../../../rtl/minisoc_top.sv) | Sincronizador de reset de 2 flops. | OK |
| R2 | `ctrl_rst_n` → `sys_release_n` | [minisoc_top.sv:97-108](../../../rtl/minisoc_top.sv) | `sys_release_n` é registrado em `clk`. Não é um AND combinacional de sinais de domínios distintos, portanto não gera pulsos espúrios. | OK |
| R3 | `sys_release_n` → `sys_clk` | [minisoc_top.sv:111-119](../../../rtl/minisoc_top.sv) | Sincronizador de reset de 2 flops em `sys_clk`. A afirmação assíncrona funciona com o clock parado. | OK |
| R4 | `sys_release_n` → pontas `clk` das pontes | [minisoc_top.sv:129, 198](../../../rtl/minisoc_top.sv) | Sinal do próprio domínio `clk`; liberação síncrona. | OK |
| R5 | Coordenação das pontes | [minisoc_top.sv:129-212](../../../rtl/minisoc_top.sv) | As pontas `clk` (reset `sys_release_n`) e `sys_clk` (reset `sys_rst_n`) entram em reset juntas, porque `sys_rst_n` é afirmado assincronamente por `sys_release_n`. Todos os toggles reiniciam em zero. A ponta `clk` é liberada primeiro, com toggles iguais, então nenhum evento falso é criado; um START aceito nesse intervalo é consumido depois da liberação de `sys_rst_n`. | OK |
| R6 | `ctrl_rst_n` → flops de `spi_sclk` | [minisoc_spi.sv:52, 63, 196, 223](../../../rtl/minisoc_spi/minisoc_spi.sv) | Liberação assíncrona em relação a `spi_sclk`. | Justificada (J5) |
| R7 | `ctrl_rst_n` → `gate_q` do PLL | [minisoc_pll_mock.sv:68-73](../../../rtl/minisoc_pll/minisoc_pll_mock.sv) | Na liberação, `lock_request=0` e `i_enable=0` (também em reset), então D é igual ao valor de reset e nenhum flop muda de estado. | OK |
| R8 | `spi_cs_n` → RX/TX do SPI | [minisoc_spi.sv:52, 223](../../../rtl/minisoc_spi/minisoc_spi.sv) | No Mode 0, `spi_sclk` está baixo quando CS desce e a primeira subida ocorre meio período depois (20 ns a 25 MHz). | OK |
| R9 | `sys_rst_n` → write-enable da memória | [minisoc_aes_top.sv:59](../../../rtl/minisoc_aes/minisoc_aes_top.sv) | `o_mem_wr_en` inclui `rst_n` combinacionalmente. Um aborto pode cortar uma escrita em andamento. | Justificada (J6) |

## 5. Justificativas

**J1 — Latch de owner (C16).**
- `aes_busy` muda na subida de `sys_clk`, quando o termo `!sys_clk` já fechou o latch. A transição fica mascarada; a relação entre o fechamento do latch e o clock-to-q de BUSY é uma verificação de timing da Semana 8.
- `mem_clk` fica em nível baixo durante toda a troca, pelo contrato do mestre externo: `mem_clk=0` e `mem_i_wr_en=0` até 100 ns após a escrita de `MEM_SEL_AES`.
- `cfg_mem_sel_aes` muda na subida de `clk`, que pode coincidir com a subida de `sys_clk`. Com o PLL ligado, o latch pode fechar no mesmo instante em que D muda e ficar metaestável. Com o PLL desligado, `sys_clk=0` e o latch apenas segue um sinal registrado. **Mitigação:**
  1. O engine só usa o owner depois da sincronização em `sys_clk` (C15).
  2. Durante qualquer troca, os dois write-enables são 0. O latch só troca com BUSY=0, e nesse estado o engine está em IDLE, onde `o_mem_wr_en=0` ([minisoc_aes_top.sv:59](../../../rtl/minisoc_aes/minisoc_aes_top.sv)). O mestre externo mantém `mem_i_wr_en=0` pelo contrato.
  3. O pior caso é uma leitura espúria que atualiza `read_data_q`, que ninguém consome durante a janela. O conteúdo da memória não é alterado.

**Risco residual:** em silício, o mux de clock deve ser uma célula de seleção glitch-free ou ficar dentro da macro de memória. A memória será tratada como caixa-preta na Semana 8 (LIM-MEM-01).

**J2 — Mux de clock e de porto (C17).** A seleção vem do latch J1 e só muda com `sys_clk` e `mem_clk` baixos, então não há pulso truncado quando o latch resolve normalmente. No caso metaestável de J1, um pulso curto em `port_clk` encontra os dois write-enables em 0 e só afeta o registrador de leitura. A mesma mitigação e o mesmo risco residual se aplicam.

**J3 — Registrador de leitura compartilhado (C18).** `read_data_q` é registrado pelo clock do owner atual. O outro mestre não deve usar o valor: o engine só lê sendo owner confirmado, e o mestre externo não lê enquanto o AES é owner (contrato). Após a devolução, `mem_o_data` mantém a última leitura do AES até a primeira leitura externa.

**J4 — PLL mock (C19).**
- Os clocks divididos e `sys_clk` derivam de `clk`; em análise de timing são clocks gerados, não domínios independentes.
- O gate muda na descida do clock selecionado, com o clock em nível baixo, o que evita pulsos truncados. As larguras de pulso nos quatro divisores foram verificadas na Semana 5.
- O mock é um modelo de integração, não uma macro de implementação (LIM-PLL-01), e será caixa-preta na síntese.

**J5 — Liberação do reset do SPI (R6).** `ctrl_rst_n` é liberado sem relação com `spi_sclk`. Pelo contrato, não há transação SPI durante `rst_n=0` nem nos 10 ns seguintes à liberação. Com `spi_sclk` parado e `spi_cs_n=1`, nenhuma borda de `spi_sclk` ocorre perto da liberação.

**J6 — Aborto com escrita em andamento (R9).** Reset global, `PLL_ENABLE=0` ou perda de lock reafirmam `sys_rst_n` assincronamente, e `o_mem_wr_en` cai no mesmo instante. Uma escrita em curso pode ser perdida. O aborto já é documentado como sem rollback, e as palavras gravadas antes permanecem. A simulação confirmou isso nos dois abortos dirigidos.

## 6. Evidência complementar de simulação

A execução de 05/12/2026 (`MINISOC_TOP_PASS`, [registro](execucao.txt)) exercitou todas as travessias C1 a C17 nos quatro divisores do PLL, com monitores para:

- escritas do AES somente com owner confirmado e BUSY ativo;
- ausência de pulsos de `mem_clk` com o AES como owner;
- liberação de `sys_rst_n` somente com PLL habilitado e travado, entre um e dois períodos de `sys_clk`;
- AES_STATUS coerente no domínio `clk`: nunca BUSY com DONE ou ERROR, e BLOCKS_DONE ≤ 256;
- contagem de STARTs entregues ao engine e ausência de START executado fora de sequência.

A simulação confirma a função dos protocolos, não a ausência de metaestabilidade.

## 7. Restrições para a Semana 8

- Declarar `clk`, `spi_sclk` e `mem_clk` e o clock gerado `sys_clk` na saída do PLL, com `set_clock_groups -asynchronous` entre `clk`, `sys_clk`, `spi_sclk` e `mem_clk`.
- `set_max_delay -datapath_only` para os barramentos C2, C5, C10 e C13, limitado a um período do clock de destino.
- Checar recovery/removal dos sincronizadores de reset (R1 e R3).
- Tratar `minisoc_pll_mock` e `minisoc_memory` como caixas-pretas, conforme a orientação do instrutor, revisando J1, J2 e J4 com as células reais.

## 8. Conclusão

Foram revisadas **19 travessias de clock** e **9 de reset**:

- **15 travessias de clock** usam esquemas padronizados: sincronizador de 2 flops, toggle com ack e barramento qualificado e estável.
- **4 travessias de clock** são justificadas: latch de owner, mux de clock da memória, registrador de leitura compartilhado e gate do PLL mock.
- **7 travessias de reset** seguem o esquema padrão, e **2** são justificadas: liberação do reset do SPI e aborto com escrita em andamento.

**Não foi identificada violação de CDC sem justificativa**, e nenhuma alteração de RTL foi necessária. As justificativas J1, J2 e J4 dependem da implementação física da memória e do PLL e devem ser revistas na Semana 8. Esta conclusão vem de revisão por leitura. Ela não substitui um relatório gerado por ferramenta, que deve ser anexado se uma ferramenta de CDC for disponibilizada.
