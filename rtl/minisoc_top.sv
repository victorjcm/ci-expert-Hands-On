`timescale 1ns/1ps
`default_nettype none

// Top-level do MiniSoC AES: conecta SPI, PLL mock, AES engine e memória.
// Expõe somente CLK, RESET, SPI e MEMORY DATA (Block Guide, seção 3).
//
// Domínios:
//   clk      - always-on: banco SPI, PLL e pontas de controle das pontes.
//   sys_clk  - gerado pelo PLL: engine AES e porto AES da memória.
//   spi_sclk - recepção/transmissão serial, tratada dentro do SPI.
//   mem_clk  - porto externo da memória quando o mestre externo é owner.
//
// Condições de uso assumidas (contrato interno da Semana 7):
//   - Sem transação SPI durante rst_n=0 e logo após sua liberação.
//   - Na troca de MEM_SEL_AES, o mestre externo mantém mem_clk=0 e
//     mem_i_wr_en=0 até a troca concluir; durante rst_n=0, mem_clk passa
//     por nível baixo para o latch resolver o owner inicial externo.
module minisoc_top (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        spi_sclk,
    input  wire        spi_cs_n,
    input  wire        spi_mosi,
    output wire        spi_miso,
    input  wire        mem_clk,
    input  wire [31:0] mem_i_data,
    input  wire        mem_i_wr_en,
    input  wire [9:0]  mem_i_addr,
    output wire [31:0] mem_o_data
);
    // ------------------------------------------------------------------
    // Sinais internos
    // ------------------------------------------------------------------
    // Resets.
    (* ASYNC_REG = "TRUE" *) logic ctrl_rst_meta, ctrl_rst_n;
    (* ASYNC_REG = "TRUE" *) logic pll_locked_meta, pll_locked_sync;
    logic sys_release_n;
    (* ASYNC_REG = "TRUE" *) logic sys_rst_meta, sys_rst_n;

    // Banco de configuração do SPI (clk).
    wire [127:0] cfg_key, cfg_iv;
    wire [63:0]  cfg_counter;
    wire [31:0]  cfg_num_blocks;
    wire [2:0]   cfg_mode;
    wire         cfg_decrypt, cfg_start;
    wire         cfg_mem_sel_aes, cfg_pll_enable;
    wire [1:0]   cfg_pll_div_sel;

    // PLL.
    wire sys_clk, pll_locked;

    // Ponte de comando clk -> sys_clk.
    logic [127:0] cmd_key, cmd_iv;
    logic [63:0]  cmd_counter;
    logic [31:0]  cmd_num_blocks;
    logic [2:0]   cmd_mode;
    logic         cmd_decrypt;
    logic         cmd_req, cmd_ack;
    (* ASYNC_REG = "TRUE" *) logic cmd_ack_meta, cmd_ack_sync;
    (* ASYNC_REG = "TRUE" *) logic cmd_req_meta, cmd_req_sync;
    wire          aes_start;

    // Ponte de status sys_clk -> clk.
    wire  [11:0] aes_status;
    logic [11:0] sts_hold, ctl_status;
    logic        sts_req, sts_ack;
    (* ASYNC_REG = "TRUE" *) logic sts_ack_meta, sts_ack_sync;
    (* ASYNC_REG = "TRUE" *) logic sts_req_meta, sts_req_sync;

    // AES engine e memória.
    wire        aes_busy, aes_done, aes_error;
    wire [8:0]  aes_blocks_done;
    wire [9:0]  aes_mem_addr;
    wire [31:0] aes_mem_wdata, aes_mem_rdata;
    wire        aes_mem_wr_en;
    wire        mem_owner_aes;
    (* ASYNC_REG = "TRUE" *) logic owner_meta, aes_mem_owned;

    // ------------------------------------------------------------------
    // Resets
    // ------------------------------------------------------------------
    // Reset de controle: afirmação assíncrona e liberação após duas bordas
    // de clk. Alimenta SPI e PLL, que precisam funcionar sem sys_clk.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ctrl_rst_meta <= 1'b0;
            ctrl_rst_n    <= 1'b0;
        end else begin
            ctrl_rst_meta <= 1'b1;
            ctrl_rst_n    <= ctrl_rst_meta;
        end
    end

    // Liberação do domínio do sistema, registrada em clk: evita compor um
    // reset assíncrono por AND combinacional de sinais de domínios distintos.
    // Disable ou perda de lock reafirmam o reset sem depender de sys_clk.
    always_ff @(posedge clk or negedge ctrl_rst_n) begin
        if (!ctrl_rst_n) begin
            pll_locked_meta <= 1'b0;
            pll_locked_sync <= 1'b0;
            sys_release_n   <= 1'b0;
        end else begin
            pll_locked_meta <= pll_locked;
            pll_locked_sync <= pll_locked_meta;
            sys_release_n   <= cfg_pll_enable && pll_locked_sync;
        end
    end

    // Reset local do AES (seção 4.2): afirmação assíncrona, mesmo com
    // sys_clk parado, e liberação após duas bordas válidas de sys_clk.
    always_ff @(posedge sys_clk or negedge sys_release_n) begin
        if (!sys_release_n) begin
            sys_rst_meta <= 1'b0;
            sys_rst_n    <= 1'b0;
        end else begin
            sys_rst_meta <= 1'b1;
            sys_rst_n    <= sys_rst_meta;
        end
    end

    // ------------------------------------------------------------------
    // Ponte de comando clk -> sys_clk
    // ------------------------------------------------------------------
    // Origem: snapshot da configuração e toggle de requisição. Payload fica
    // estável até o ack voltar. No ciclo de cfg_start, MODE e DECRYPT já
    // contêm os valores da mesma escrita de AES_CONTROL.
    // START descartado, sem enfileiramento, quando: domínio do sistema em
    // reset (PLL desligado/sem lock), comando pendente ou MEM_SEL_AES=0.
    always_ff @(posedge clk or negedge sys_release_n) begin
        if (!sys_release_n) begin
            cmd_key        <= 128'd0;
            cmd_iv         <= 128'd0;
            cmd_counter    <= 64'd0;
            cmd_num_blocks <= 32'd0;
            cmd_mode       <= 3'd0;
            cmd_decrypt    <= 1'b0;
            cmd_req        <= 1'b0;
            cmd_ack_meta   <= 1'b0;
            cmd_ack_sync   <= 1'b0;
        end else begin
            cmd_ack_meta <= cmd_ack;
            cmd_ack_sync <= cmd_ack_meta;
            if (cfg_start && cfg_mem_sel_aes && (cmd_req == cmd_ack_sync)) begin
                cmd_key        <= cfg_key;
                cmd_iv         <= cfg_iv;
                cmd_counter    <= cfg_counter;
                cmd_num_blocks <= cfg_num_blocks;
                cmd_mode       <= cfg_mode;
                cmd_decrypt    <= cfg_decrypt;
                cmd_req        <= ~cmd_req;
            end
        end
    end

    // Destino: dois estágios de sincronização do toggle. O pulso local dura
    // um ciclo e o ack é devolvido na mesma borda em que o engine amostra o
    // snapshot. O engine continua ignorando START durante BUSY ou sem owner.
    always_ff @(posedge sys_clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            cmd_req_meta <= 1'b0;
            cmd_req_sync <= 1'b0;
            cmd_ack      <= 1'b0;
        end else begin
            cmd_req_meta <= cmd_req;
            cmd_req_sync <= cmd_req_meta;
            cmd_ack      <= cmd_req_sync;
        end
    end

    assign aes_start = cmd_req_sync ^ cmd_ack;

    // ------------------------------------------------------------------
    // Ponte de status sys_clk -> clk
    // ------------------------------------------------------------------
    // Os 12 bits atravessam juntos, na ordem de AES_STATUS[11:0].
    assign aes_status = {aes_blocks_done, aes_error, aes_done, aes_busy};

    // Origem: publica quando não há publicação pendente e o status difere
    // da última amostra. Mudanças intermediárias podem ser coalescidas.
    always_ff @(posedge sys_clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            sts_hold     <= 12'd0;
            sts_req      <= 1'b0;
            sts_ack_meta <= 1'b0;
            sts_ack_sync <= 1'b0;
        end else begin
            sts_ack_meta <= sts_ack;
            sts_ack_sync <= sts_ack_meta;
            if ((sts_req == sts_ack_sync) && (aes_status != sts_hold)) begin
                sts_hold <= aes_status;
                sts_req  <= ~sts_req;
            end
        end
    end

    // Destino: copia a amostra estável e devolve o ack. Com o domínio do
    // sistema em reset, AES_STATUS lê zero, coerente com o engine.
    always_ff @(posedge clk or negedge sys_release_n) begin
        if (!sys_release_n) begin
            sts_req_meta <= 1'b0;
            sts_req_sync <= 1'b0;
            sts_ack      <= 1'b0;
            ctl_status   <= 12'd0;
        end else begin
            sts_req_meta <= sts_req;
            sts_req_sync <= sts_req_meta;
            if (sts_req_sync != sts_ack) begin
                ctl_status <= sts_hold;
                sts_ack    <= sts_req_sync;
            end
        end
    end

    // ------------------------------------------------------------------
    // Confirmação do owner efetivo da memória no domínio do AES
    // ------------------------------------------------------------------
    // Usa a saída do latch da memória, não o pedido de SYSTEM_CONTROL.
    always_ff @(posedge sys_clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            owner_meta    <= 1'b0;
            aes_mem_owned <= 1'b0;
        end else begin
            owner_meta    <= mem_owner_aes;
            aes_mem_owned <= owner_meta;
        end
    end

    // ------------------------------------------------------------------
    // Instâncias
    // ------------------------------------------------------------------
    minisoc_spi u_spi (
        .clk           (clk),
        .rst_n         (ctrl_rst_n),
        .spi_sclk      (spi_sclk),
        .spi_cs_n      (spi_cs_n),
        .spi_mosi      (spi_mosi),
        .spi_miso      (spi_miso),
        .o_key         (cfg_key),
        .o_iv          (cfg_iv),
        .o_counter     (cfg_counter),
        .o_num_blocks  (cfg_num_blocks),
        .o_mode        (cfg_mode),
        .o_decrypt     (cfg_decrypt),
        .o_start       (cfg_start),
        .i_aes_busy    (ctl_status[0]),
        .i_aes_done    (ctl_status[1]),
        .i_aes_error   (ctl_status[2]),
        .i_blocks_done (ctl_status[11:3]),
        .o_mem_sel_aes (cfg_mem_sel_aes),
        .o_pll_enable  (cfg_pll_enable),
        .o_pll_div_sel (cfg_pll_div_sel),
        .i_pll_locked  (pll_locked)
    );

    minisoc_pll_mock u_pll (
        .clk       (clk),
        .rst_n     (ctrl_rst_n),
        .i_enable  (cfg_pll_enable),
        .i_div_sel (cfg_pll_div_sel),
        .o_sys_clk (sys_clk),
        .o_locked  (pll_locked)
    );

    minisoc_aes_top u_aes (
        .clk           (sys_clk),
        .rst_n         (sys_rst_n),
        .i_start       (aes_start),
        .i_key         (cmd_key),
        .i_iv          (cmd_iv),
        .i_counter     (cmd_counter),
        .i_mode        (cmd_mode),
        .i_decrypt     (cmd_decrypt),
        .i_num_blocks  (cmd_num_blocks),
        .i_mem_owned   (aes_mem_owned),
        .o_busy        (aes_busy),
        .o_done        (aes_done),
        .o_error       (aes_error),
        .o_blocks_done (aes_blocks_done),
        .o_mem_addr    (aes_mem_addr),
        .o_mem_data    (aes_mem_wdata),
        .o_mem_wr_en   (aes_mem_wr_en),
        .i_mem_data    (aes_mem_rdata)
    );

    minisoc_memory u_mem (
        .i_mem_sel_aes (cfg_mem_sel_aes),
        .i_aes_busy    (aes_busy),
        .o_mem_sel_aes (mem_owner_aes),
        .mem_clk       (mem_clk),
        .mem_i_data    (mem_i_data),
        .mem_i_wr_en   (mem_i_wr_en),
        .mem_i_addr    (mem_i_addr),
        .mem_o_data    (mem_o_data),
        .aes_clk       (sys_clk),
        .aes_i_data    (aes_mem_wdata),
        .aes_i_wr_en   (aes_mem_wr_en),
        .aes_i_addr    (aes_mem_addr),
        .aes_o_data    (aes_mem_rdata)
    );
endmodule

`default_nettype wire
