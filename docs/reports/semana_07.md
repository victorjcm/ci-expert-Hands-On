# Semana 7 — Integração do top-level e RTL v1.0

## O que foi feito

Foi implementado o top-level `minisoc_top`, que conecta o SPI, o PLL mock, o AES engine e a memória compartilhada das semanas anteriores. O top trata o reset do domínio do sistema, a passagem de comando e status entre `clk` e `sys_clk` e a confirmação do owner da memória. Também foram preparados o teste de ponta a ponta, com os 14 passos do modelo de programação, e a seleção de fontes no Makefile.

| Implementação / verificação | Ponto de entrega | Status |
| --- | --- | --- |
| [minisoc_top](../../rtl/minisoc_top.sv) expõe exatamente `clk`, `rst_n`, `spi_sclk`, `spi_cs_n`, `spi_mosi`, `spi_miso`, `mem_clk`, `mem_i_data[31:0]`, `mem_i_wr_en`, `mem_i_addr[9:0]` e `mem_o_data[31:0]`, sem parâmetros. O testbench acessa o DUT somente por essas portas. | Interfaces de topo idênticas às da seção 3 | ✅ |
| SPI e PLL ficam no domínio `clk`; engine e porto AES da memória, em `sys_clk`. Resets, pontes e sincronizadores ficam dentro de `minisoc_top.sv`, sem novos arquivos em `rtl/` nem alterações nos blocos anteriores. | Conexão dos quatro blocos | ✅ |
| O reset de controle é sincronizado em `clk`. O AES fica em reset até `PLL_ENABLE=1` e lock, e é liberado após duas bordas de `sys_clk`. A afirmação é assíncrona e funciona com `sys_clk` parado. | Sequência de reset (seção 4.2) | ✅ |
| Ponte de comando `clk → sys_clk`: snapshot de KEY, IV, COUNTER, NUM_BLOCKS, MODE e DECRYPT (356 bits), mantido estável até o ack, com handshake por toggle. | CDC de comando | ✅ |
| Mailbox de status `sys_clk → clk`: BUSY, DONE, ERROR e BLOCKS_DONE atravessam juntos como amostra de 12 bits. | CDC de status | ✅ |
| O owner efetivo da memória (saída do latch) é sincronizado em `sys_clk` antes de liberar o engine. O pedido vindo de SYSTEM_CONTROL não é usado para isso. | Troca de ownership `mem_clk ↔ sys_clk` | ✅ |
| O [testbench integrado](../../tb/minisoc_top_tb.sv) executou os 14 passos da seção 9 com os 22 vetores da Semana 6, mais casos dirigidos. | Teste de ponta a ponta | ✅ |
| O [Makefile](../../Makefile) inclui SPI, PLL e top e seleciona `minisoc_top_tb` por padrão. Os testes anteriores continuam disponíveis, por exemplo com `make run TOP=tb_minisoc_semana_06`. | Execução por um único comando | ✅ |
| [Registro de lint](semana_07/lint.txt) sem erros; 8 avisos `Lint-[NS]` no testbench, justificados abaixo. | Relatório de lint | ✅ |
| [Análise de CDC](semana_07/cdc_analise.md) por revisão estrutural do RTL: 19 travessias de clock e 9 de reset; nenhuma violação sem justificativa. Não houve ferramenta de CDC. | Relatório de CDC | ✅ revisão por leitura |
| [Microarquitetura](../architecture/microarquitetura_v1.0.md) atualizada com a integração realizada (seção 8) e [README](../../README.md) com execução e convenções da v1.0. | Documentação para o verificador | ✅ |
| Tag `rtl-v1.0` e entrega ao verificador parceiro. | RTL v1.0 | Pendente |

### Decisões de integração

| Decisão | Motivo |
| --- | --- |
| `sys_release_n` registrado em `clk` (`PLL_ENABLE & lock sincronizado`) | Evita usar como reset assíncrono um AND combinacional de sinais de domínios distintos, que poderia gerar pulsos curtos. |
| START atravessa por toggle, e não como pulso | `o_start` dura um ciclo de `clk` (0,5 ns) e seria perdido por um sincronizador comum com `sys_clk` em /8 (4 ns). |
| Snapshot da configuração, em vez de sincronizar bit a bit | Sincronizar 356 bits separadamente misturaria configurações; o payload estável até o ack garante coerência e impede que uma escrita SPI posterior altere o comando em trânsito. |
| MODE/DECRYPT capturados no ciclo de START | O SPI atualiza MODE, DECRYPT e START na mesma borda; o snapshot usa os campos da mesma escrita. |
| START descartado com PLL sem lock, com comando pendente ou com `MEM_SEL_AES=0` | Um START ignorado nunca volta como execução posterior inesperada. O engine continua ignorando START durante BUSY ou sem owner efetivo. |
| Status como amostra única de 12 bits | Sincronizar cada bit poderia mostrar combinações inexistentes, como BUSY=1 com DONE=1. Valores intermediários de BLOCKS_DONE podem ser coalescidos; o último estado estável sempre é publicado. |
| Engine liberado pelo owner efetivo da memória | O latch só troca com os dois clocks baixos e o AES ocioso; o pedido pode mudar antes da troca acontecer. |

## Resultados

Teste executado com lint sem erros em **05/12/2026**, no VCS **X-2025.06-SP2_Full64**, com `make run`:

```text
MINISOC_TOP_PASS checks=165809 operations=22 aborts=2 rejected=3 vectors=22
```

| Indicador | Resultado |
| --- | --- |
| Verificações (`checks`) | 165.809 |
| Operações concluídas pelo fluxo de 14 passos (`operations`) | 22 |
| Abortos dirigidos com recuperação (`aborts`) | 2 |
| Configurações rejeitadas (`rejected`) | 3 |
| Casos lidos do arquivo de vetores (`vectors`) | 22 |
| Tempo simulado | 1.817.409.408 ps = 1,817 ms |
| Tempo de CPU da simulação informado pelo VCS | 5,890 s |

`checks` inclui as verificações repetidas dos monitores e não corresponde a 165.809 cenários distintos. O TB chegou ao `$finish`, na linha 561, sem falha de comparação no percurso executado.

Cada operação seguiu o modelo de programação da seção 9, somente pelas portas de topo: carga da memória pela MEMORY DATA, configuração via SPI, habilitação do PLL e polling de `PLL_LOCKED`, transferência da memória ao AES, START, polling de DONE, devolução da memória e leitura do resultado. Os resultados foram comparados com os vetores gerados pelo [modelo Python](../../scripts/gen_semana_06_vectors.py) da Semana 6.

| Modo | MODE | Cifra | Decriptação | Divisores do PLL | Resultado |
| --- | --- | --- | --- | --- | --- |
| ECB | 0 | 1, 2 e 256 blocos | 1, 2 e 256 blocos | /1, /2, /4 e /8 | IDs 0..5 com CASO_OK |
| CBC | 1 | 1, 2 e 256 blocos | 1, 2 e 256 blocos | /1, /2, /4 e /8 | IDs 6..11 com CASO_OK |
| CTR | 5 | 1, 2 e 256 blocos | 1, 2 e 256 blocos | /1, /2, /4 e /8 | IDs 12..17 com CASO_OK |
| CTR com overflow do contador | 5 | 2 blocos | 2 blocos | /4 e /8 | IDs 18..19 com CASO_OK |
| Exemplo FIPS em ECB | 0 | 1 bloco | 1 bloco | /1 e /2 | IDs 20..21 com CASO_OK |

Casos dirigidos:

- **START durante BUSY** (`start_em_busy`): IDs 10 (/4) e 11 (/8), CBC com 256 blocos. Um START com MODE inválido e KEY0 alterada após o snapshot foi ignorado, e o resultado não mudou.
- **MODE/DECRYPT da mesma escrita** (`decoy`): IDs 3, 7, 11, 15 e 19. AES_CONTROL foi gravado antes com MODE=7; o resultado correto mostra que o START usou os campos da própria escrita.
- **Aborto por `rst_n`**, antes do ID 4: 8 palavras gravadas (2 blocos). O restante da região e as palavras-guarda ficaram intactos.
- **Aborto por `PLL_ENABLE=0`**, antes do ID 17, em /8: 64 palavras gravadas (16 blocos). O engine continuou processando durante o frame SPI de desligamento (1,6 µs) até o commit da escrita.
- **Recuperação:** os IDs 4 e 17, executados logo após os abortos, terminaram com CASO_OK.

Antes dos vetores, o TB também verificou, com parada imediata em caso de falha:

- leitura dos 16 registradores com o PLL desligado, AES em reset e sem clock, e memória acessível e preservada após `rst_n`;
- START com PLL desligado e START com `MEM_SEL_AES=0`, descartados sem execução posterior;
- NUM_BLOCKS 0, NUM_BLOCKS 257 e MODE=2 (PCBC), rejeitados com ERROR e sem alterar a memória.

Monitores internos acompanharam toda a execução: ordem e dados das escritas do AES com owner confirmado, `mem_clk` nunca ativo com o AES como owner, liberação do reset local somente com lock e após duas bordas de `sys_clk`, coerência de AES_STATUS no domínio `clk` e contagem de STARTs entregues ao engine.

![Execução do testbench integrado: casos ECB, CBC e CTR, abortos e resultado MINISOC_TOP_PASS](semana_07/figures/execucao_2026-12-05.png)

[Ampliar o print](semana_07/figures/execucao_2026-12-05.png) · [Registro da execução](semana_07/execucao.txt) · [Registro de lint](semana_07/lint.txt)

A execução corresponde ao testbench da revisão `8ca7f03`. Na revisão seguinte, `a18d29e`, somente as mensagens do testbench foram alteradas, para mostrar KEY, IV, COUNTER e os blocos antes, depois e esperados. O RTL e as verificações não mudaram.

### Lint

A análise com `+lint=all` leu todos os arquivos de `rtl/` e o testbench sem erros. Os 8 avisos `Lint-[NS]` estão todos em `tb/minisoc_top_tb.sv` (linhas 96, 124, 206, 210, 396, 402, 462 e 486) e nenhum no RTL. São esperas intencionais de tempo ou evento: intervalo entre frames SPI, janela de troca de ownership, liberação do reset, espera por bordas de `sys_clk` e confirmação de que não há escrita após o aborto. É a mesma classe de aviso das Semanas 5 e 6. O trecho do log termina no início da elaboração; o `vcs.log` completo não está incluído.

### CDC

A [análise de CDC](semana_07/cdc_analise.md) foi feita por revisão estrutural do RTL, sem ferramenta de CDC. Ela cobre as travessias pedidas no roteiro: `spi_sclk × clk`, `clk × sys_clk` (comando e status) e `mem_clk × sys_clk` (troca de ownership), além das travessias de reset.

| Resultado | Quantidade |
| --- | --- |
| Travessias de clock com esquema padrão (2 flops, toggle com ack, barramento qualificado e estável) | 15 |
| Travessias de clock justificadas | 4: latch de owner, mux de clock da memória, registrador de leitura compartilhado e gate do PLL mock |
| Travessias de reset com esquema padrão | 7 |
| Travessias de reset justificadas | 2: liberação do reset do SPI e aborto com escrita em andamento |
| Violações sem justificativa | 0 |

Nenhuma alteração de RTL foi necessária. O ponto mais sensível é o latch de owner, que pode ficar metaestável se `MEM_SEL_AES` mudar no instante em que `sys_clk` sobe. A justificativa: o engine só usa o owner depois de sincronizá-lo, e os dois write-enables estão em 0 durante qualquer troca, então o conteúdo da memória não pode ser alterado. Em silício, o mux de clock exige uma célula glitch-free ou a macro de memória, ponto a revisar na Semana 8. Se uma ferramenta de CDC for disponibilizada, seu relatório deve confirmar esta análise.

## Problemas encontrados e pontos para alinhamento

A execução de 05/12/2026 não apresentou falhas, e o RTL não foi alterado depois dela. O Block Guide não detalha alguns comportamentos, e as escolhas abaixo foram feitas na integração. Elas devem ser registradas como issues e alinhadas com o instrutor e o verificador parceiro:

- **AES_STATUS com o sistema em reset:** com o PLL desligado, sem lock ou em reset, AES_STATUS lê zero, coerente com o engine em reset. Desligar o PLL depois de uma operação apaga DONE, o que pode conflitar com a leitura de que DONE fica indicado até um novo START (seção 6.2).
- **Fim da troca de ownership:** a MEMORY DATA não tem ready/ack, e nenhum registrador mostra o owner efetivo. O contrato adotado é manter `mem_clk=0` e `mem_i_wr_en=0` até 100 ns após a escrita SPI de `MEM_SEL_AES`. A latência estimada por leitura fica abaixo de 20 ns com divisor /8.
- **START descartado sem indicação:** como DONE é sticky, um software que só verifica DONE pode confundir um START descartado com a conclusão da operação anterior.
- **Convenções do SPI:** resposta `{8'h00, dado[31:0]}` no NOP e VERSION=`0x00010000`, a conferir com o ambiente do parceiro.
- **PLL_DIV_SEL com o PLL ligado:** o divisor só muda na próxima aquisição; conferir se o modelo de PLL de referência se comporta igual.

Essas convenções estão documentadas no [README](../../README.md) e na seção 8 da [microarquitetura](../architecture/microarquitetura_v1.0.md), para que o verificador as conheça ao usar a tag.

## Limitações conhecidas da v1.0

- **PCBC, CFB e OFB ficam para a Semana 10.** Eles têm códigos definidos no Block Guide, mas são rejeitados com ERROR nesta versão. A limitação deve acompanhar a entrega ao verificador.
- O divisor do PLL só muda na próxima aquisição: para trocá-lo, desligar e religar o PLL.
- Enquanto o AES é owner, `mem_o_data` mostra as leituras do AES, porque o registrador de leitura da memória é compartilhado.
- A análise de CDC foi feita por leitura, sem ferramenta. O latch de seleção do owner e o mux de clock da memória dependem do protocolo e da implementação física da memória. Também não há resultados de frequência máxima, área ou potência.
- O teste é dirigido, sem aleatoriedade e com `mem_clk` de 100 MHz. Não cobre `MEM_SEL_AES=0` durante BUSY, troca de divisor com o PLL ligado nem reset no meio de um frame SPI.

## Próximos passos

1. Registrar como issues os pontos de alinhamento acima e levá-los ao instrutor.
2. Criar a tag `rtl-v1.0` e entregar o RTL ao verificador parceiro, com a limitação dos modos.
3. Semana 8: SDC com os quatro clocks em grupos assíncronos, `set_max_delay -datapath_only` nos barramentos das pontes, PLL e memória como caixas-pretas, e síntese do baseline de área, timing e potência.
