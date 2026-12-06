# MiniSoC AES — RTL Design Track

Acelerador AES-128 com interface SPI, PLL mock e memória compartilhada de 1024 × 32 bits, implementado em SystemVerilog conforme o **Block Guide MiniSoC AES v1.0.0**. O top-level é `rtl/minisoc_top.sv`.

## Estado da versão RTL v1.0

- Top-level com as portas da seção 3 do Block Guide: `clk`, `rst_n`, `spi_sclk`, `spi_cs_n`, `spi_mosi`, `spi_miso`, `mem_clk`, `mem_i_data[31:0]`, `mem_i_wr_en`, `mem_i_addr[9:0]` e `mem_o_data[31:0]`.
- Modos **ECB, CBC e CTR**, em cifra e decriptação, com 1 a 256 blocos processados in-place.
- **PCBC, CFB e OFB não estão implementados nesta versão** (previstos para a v1.1). São rejeitados com `AES_STATUS.ERROR=1`.

## Estrutura

```text
rtl/
  minisoc_top.sv           top-level, resets e pontes de CDC
  minisoc_aes/             engine, datapath, expansão de chave e transformações
  minisoc_mem/             memória compartilhada 1024 x 32
  minisoc_pll/             PLL mock (modelo de integração)
  minisoc_spi/             front-end SPI e banco de registradores
tb/
  minisoc_top_tb.sv        teste integrado de ponta a ponta
  tb_minisoc_*.sv          testes de bloco das semanas anteriores
  vectors/semana_06/       vetores de referência (ECB, CBC e CTR)
scripts/
  gen_semana_06_vectors.py modelo de referência em Python
docs/
  architecture/            microarquitetura
  reports/                 relatórios semanais, logs e análise de CDC
```

## Convenções de integração

Pontos que o Block Guide não fixa e que foram adotados nesta versão:

- **Leitura SPI:** a resposta do NOP é `{8'h00, DATA[31:0]}`. `VERSION = 0x00010000`.
- **Troca de ownership:** a interface MEMORY DATA não tem ack. O mestre externo deve manter `mem_clk=0` e `mem_i_wr_en=0` desde antes da escrita de `SYSTEM_CONTROL.MEM_SEL_AES` até 100 ns após a subida de `spi_cs_n` desse frame. A memória só deve voltar ao mestre externo depois de `DONE=1`.
- **Reset:** nenhuma transação SPI durante `rst_n=0` e até 10 ns após a liberação. Durante o reset, `mem_clk` deve passar por nível baixo.
- **AES_STATUS:** lê zero enquanto o domínio do sistema estiver em reset (PLL desligado, sem lock ou `rst_n`).
- **START:** é descartado, sem indicação, se o PLL não estiver travado, se `MEM_SEL_AES=0` ou durante BUSY.
- **PLL_DIV_SEL:** só vale na próxima aquisição; para trocar o divisor, desabilite e reabilite o PLL.

## Documentação

- [Microarquitetura](docs/architecture/microarquitetura_v1.0.md)
- [Relatório da Semana 7 — integração e RTL v1.0](docs/reports/semana_07.md)
- [Análise de CDC](docs/reports/semana_07/cdc_analise.md)
