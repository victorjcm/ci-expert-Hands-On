`timescale 1ns/1ps
`default_nettype none

// Testbench integrado da Semana 7. Estímulos somente pelas portas de topo
// (CLK, RESET, SPI e MEMORY DATA); sinais internos do DUT são apenas
// observados para checar reset, pontes de CDC e exclusão de acesso.
// Reutiliza os vetores da Semana 6 (tb/vectors/semana_06/vectors.txt).
module minisoc_top_tb;
    localparam logic [31:0] FRONTEND_VERSION = 32'h0001_0000;
    // Contrato interno: janela em que o mestre externo fica quiescente após
    // a escrita de MEM_SEL_AES (decisão 2, ainda a confirmar).
    localparam realtime OWNER_SETTLE_NS = 100.0;

    logic clk = 1'b0;
    logic rst_n = 1'b1;
    logic spi_sclk = 1'b0, spi_cs_n = 1'b1, spi_mosi = 1'b0;
    wire  spi_miso;
    logic mem_clk = 1'b0;
    logic [31:0] mem_i_data = 32'd0;
    logic mem_i_wr_en = 1'b0;
    logic [9:0] mem_i_addr = 10'd0;
    wire  [31:0] mem_o_data;

    logic [127:0] inputs [0:255];
    logic [127:0] expected [0:255];
    logic [127:0] case_key, case_iv;
    logic [63:0] case_counter;
    int case_id, case_mode, case_decrypt, case_blocks;
    int unsigned checks = 0, completed_cases = 0, rejected_cases = 0, aborted_cases = 0;
    int unsigned write_count = 0, aes_start_count = 0, cmd_req_toggles = 0;
    bit monitor_active = 1'b0;
    logic [1:0] current_div = 2'd0;
    realtime spi_half = 20.0;      // spi_sclk de 25 MHz
    realtime release_time = 0.0;
    string vectors_path = "tb/vectors/semana_06/vectors.txt";

    // Referência de 2 GHz.
    always #0.25 clk = ~clk;

    minisoc_top dut (
        .clk(clk), .rst_n(rst_n),
        .spi_sclk(spi_sclk), .spi_cs_n(spi_cs_n), .spi_mosi(spi_mosi), .spi_miso(spi_miso),
        .mem_clk(mem_clk), .mem_i_data(mem_i_data), .mem_i_wr_en(mem_i_wr_en),
        .mem_i_addr(mem_i_addr), .mem_o_data(mem_o_data)
    );

    // ------------------------------------------------------------------
    // Utilitários
    // ------------------------------------------------------------------
    task automatic check(input logic condition, input string label_text);
        if (condition !== 1'b1)
            $fatal(1, "%s (caso=%0d)", label_text, case_id);
        checks++;
    endtask

    task automatic check_word(input string label_text,
                              input logic [31:0] actual, input logic [31:0] wanted);
        if (actual !== wanted)
            $fatal(1, "%s: esperado=%08h obtido=%08h (caso=%0d)",
                   label_text, wanted, actual, case_id);
        checks++;
    endtask

    function automatic realtime period_for(input logic [1:0] selection);
        case (selection)
            2'd0: period_for = 0.5;
            2'd1: period_for = 1.0;
            2'd2: period_for = 2.0;
            default: period_for = 4.0;
        endcase
    endfunction

    function automatic logic [31:0] guard_word(input int address);
        guard_word = 32'ha53c0000 ^ (32'h01020409 * 32'(address));
    endfunction

    function automatic logic [31:0] status_word(input int blocks, input bit error,
                                                input bit done, input bit busy);
        status_word = {20'd0, 9'(blocks), error, done, busy};
    endfunction

    // ------------------------------------------------------------------
    // SPI (Mode 0, MSB-first), mesmo protocolo da Semana 5
    // ------------------------------------------------------------------
    task automatic transfer(input logic [39:0] frame, output logic [39:0] received);
        received = 40'd0;
        spi_cs_n = 1'b0;
        for (int bit_index = 39; bit_index >= 0; bit_index--) begin
            spi_mosi = frame[bit_index];
            #(spi_half) spi_sclk = 1'b1;
            #0.001 received = {received[38:0], spi_miso};
            #(spi_half - 0.001) spi_sclk = 1'b0;
        end
        #0.001 spi_cs_n = 1'b1;
        spi_mosi = 1'b0;
        #(spi_half);
    endtask

    task automatic write_reg(input logic [5:0] address, input logic [31:0] data);
        logic [39:0] received;
        transfer({1'b0, address, 1'b0, data}, received);
        check(received === 40'd0, $sformatf("MISO inesperado na escrita de %02h", address));
    endtask

    task automatic read_reg(input logic [5:0] address, output logic [31:0] data);
        logic [39:0] received;
        transfer({1'b1, address, 1'b0, 32'd0}, received);
        check(received === 40'd0, "Resposta antecipada durante READ request");
        transfer(40'hfe00000000, received);
        check(received[39:32] === 8'd0, "Cabecalho MISO diferente de zero");
        data = received[31:0];
    endtask

    task automatic expect_reg(input logic [5:0] address, input logic [31:0] wanted);
        logic [31:0] actual;
        read_reg(address, actual);
        check_word($sformatf("registro %02h", address), actual, wanted);
    endtask

    // SYSTEM_CONTROL com o mestre externo quiescente durante a janela do contrato.
    task automatic set_system_control(input logic [1:0] div, input bit enable, input bit sel);
        check(!mem_clk && !mem_i_wr_en, "Mestre externo ativo durante escrita de SYSTEM_CONTROL");
        write_reg(6'h0e, {28'd0, div, enable, sel});
        #(OWNER_SETTLE_NS);
        check(dut.mem_owner_aes === sel, "Owner efetivo nao confirmado dentro da janela");
    endtask

    task automatic wait_lock_spi;
        logic [31:0] status;
        bit found;
        found = 1'b0;
        for (int attempt = 0; attempt < 8; attempt++) begin
            read_reg(6'h0f, status);
            if (status === 32'd1) begin
                found = 1'b1;
                break;
            end
        end
        check(found, "Timeout de PLL_LOCKED via SPI");
        check(dut.sys_rst_n === 1'b1, "Dominio do sistema ainda em reset apos PLL_LOCKED");
    endtask

    // ------------------------------------------------------------------
    // MEMORY DATA: mem_clk em repouso baixo, pulsos de 100 MHz
    // ------------------------------------------------------------------
    task automatic external_write(input int address, input logic [31:0] value);
        check(dut.mem_owner_aes === 1'b0, "Escrita externa sem ownership");
        mem_i_addr = 10'(address);
        mem_i_data = value;
        mem_i_wr_en = 1'b1;
        #5 mem_clk = 1'b1;
        #5 mem_clk = 1'b0;
        mem_i_wr_en = 1'b0;
    endtask

    task automatic external_read(input int address, output logic [31:0] value);
        check(dut.mem_owner_aes === 1'b0, "Leitura externa sem ownership");
        mem_i_addr = 10'(address);
        mem_i_wr_en = 1'b0;
        #5 mem_clk = 1'b1;
        #0.001 value = mem_o_data;
        #4.999 mem_clk = 1'b0;
    endtask

    task automatic fill_guard_memory;
        for (int address = 0; address < 1024; address++)
            external_write(address, guard_word(address));
    endtask

    task automatic check_guard_memory(input string label_text);
        logic [31:0] value;
        for (int address = 0; address < 1024; address++) begin
            external_read(address, value);
            check_word(label_text, value, guard_word(address));
        end
    endtask

    task automatic load_case_memory;
        for (int address = 0; address < 1024; address++) begin
            if (address < 4 * case_blocks)
                external_write(address, inputs[address / 4][127 - 32*(address % 4) -: 32]);
            else
                external_write(address, guard_word(address));
        end
    endtask

    task automatic check_case_memory;
        logic [31:0] value, wanted;
        for (int address = 0; address < 1024; address++) begin
            external_read(address, value);
            wanted = (address < 4 * case_blocks)
                   ? expected[address / 4][127 - 32*(address % 4) -: 32] : guard_word(address);
            check_word($sformatf("readback palavra %0d", address), value, wanted);
        end
    endtask

    // ------------------------------------------------------------------
    // Reset global
    // ------------------------------------------------------------------
    task automatic apply_reset;
        check(!mem_clk && !mem_i_wr_en, "Mestre externo ativo no reset");
        #0.01 rst_n = 1'b0;
        spi_cs_n = 1'b1;
        spi_sclk = 1'b0;
        spi_mosi = 1'b0;
        repeat (4) @(negedge clk);
        check(dut.sys_rst_n === 1'b0, "Dominio do sistema fora de reset com rst_n=0");
        #0.05 rst_n = 1'b1;
        // Contrato: nenhuma transação SPI logo após a liberação do reset.
        #20;
        check(dut.ctrl_rst_n === 1'b1, "Reset de controle nao liberado");
        check((dut.sys_rst_n === 1'b0) && (dut.sys_clk === 1'b0),
              "AES deve permanecer em reset e sem clock com PLL desligado");
        check(dut.mem_owner_aes === 1'b0, "Owner inicial deve ser o mestre externo");
        current_div = 2'd0;
    endtask

    // ------------------------------------------------------------------
    // Monitores (somente observação)
    // ------------------------------------------------------------------
    // Escritas AES: ordem in-place, dado esperado e ownership efetivo.
    always @(posedge dut.sys_clk) begin
        if (dut.aes_mem_wr_en === 1'b1) begin
            check(monitor_active, "Escrita AES fora de operacao monitorada");
            check(dut.aes_busy && dut.mem_owner_aes && dut.aes_mem_owned,
                  "Escrita AES sem BUSY/ownership");
            check(write_count < 4 * case_blocks, "Escrita alem da regiao solicitada");
            check(dut.aes_mem_addr === 10'(write_count), "Endereco fora da ordem in-place");
            check_word("dado no porto AES", dut.aes_mem_wdata,
                       expected[write_count / 4][127 - 32*(write_count % 4) -: 32]);
            write_count++;
        end
        if ((dut.sys_rst_n === 1'b1) && (dut.aes_start === 1'b1))
            aes_start_count++;
    end

    // Comandos aceitos pela origem da ponte (toggles fora do reset).
    always @(dut.cmd_req) begin
        if (dut.sys_release_n === 1'b1)
            cmd_req_toggles++;
    end

    // Mestre externo nunca pulsa mem_clk com o AES como owner.
    always @(posedge mem_clk) begin
        check(dut.mem_owner_aes === 1'b0, "mem_clk ativo com AES como owner");
    end

    // Reset local: liberação só com PLL habilitado e locked, após duas bordas.
    always @(posedge dut.sys_release_n) begin
        if (rst_n === 1'b1) begin
            release_time = $realtime;
            check((dut.cfg_pll_enable === 1'b1) && (dut.pll_locked === 1'b1),
                  "sys_release_n sem PLL habilitado e locked");
        end
    end

    always @(posedge dut.sys_rst_n) begin
        if (rst_n === 1'b1) begin
            check(($realtime - release_time >= period_for(current_div) - 0.01)
                  && ($realtime - release_time <= 2.0 * period_for(current_div) + 0.01),
                  $sformatf("sys_rst_n liberado fora de duas bordas: %0.3f ns",
                            $realtime - release_time));
        end
    end

    // Status entregue ao SPI sempre coerente (amostra única do engine).
    always @(posedge clk) begin
        if (rst_n === 1'b1) begin
            if ((dut.ctl_status[0] === 1'b1)
                && ((dut.ctl_status[1] === 1'b1) || (dut.ctl_status[2] === 1'b1)))
                $fatal(1, "AES_STATUS incoerente: %03h", dut.ctl_status);
            if (dut.ctl_status[11:3] > 9'd256)
                $fatal(1, "BLOCKS_DONE acima de 256: %0d", dut.ctl_status[11:3]);
        end
    end

    // ------------------------------------------------------------------
    // Passos do modelo de programação (seção 9)
    // ------------------------------------------------------------------
    // Passos 3 a 7. Decoy: grava MODE/DECRYPT diferentes sem START, para provar
    // que o snapshot usa os campos da mesma escrita que contém START.
    task automatic program_case(input bit decoy);
        logic [31:0] control_value;
        write_reg(6'h00, case_key[127:96]);
        write_reg(6'h01, case_key[95:64]);
        write_reg(6'h02, case_key[63:32]);
        write_reg(6'h03, case_key[31:0]);
        if (case_mode != 0) begin
            write_reg(6'h04, case_iv[127:96]);
            write_reg(6'h05, case_iv[95:64]);
            write_reg(6'h06, case_iv[63:32]);
            write_reg(6'h07, case_iv[31:0]);
        end
        if (case_mode == 5) begin
            write_reg(6'h08, case_counter[63:32]);
            write_reg(6'h09, case_counter[31:0]);
        end
        write_reg(6'h0a, 32'(case_blocks));
        control_value = decoy ? {27'd0, 3'd7, !1'(case_decrypt), 1'b0}
                              : {27'd0, 3'(case_mode), 1'(case_decrypt), 1'b0};
        write_reg(6'h0b, control_value);
        expect_reg(6'h0b, control_value);
    endtask

    // Passo 12: polling de AES_STATUS até DONE, com timeout.
    task automatic wait_done;
        logic [31:0] status;
        int last_blocks;
        bit found;
        found = 1'b0;
        last_blocks = 0;
        for (int attempt = 0; attempt < 400; attempt++) begin
            read_reg(6'h0c, status);
            check(status[31:12] === 20'd0, "Bits reservados de AES_STATUS");
            check(status[2] === 1'b0, "ERROR durante operacao valida");
            check((int'(status[11:3]) >= last_blocks) && (int'(status[11:3]) <= case_blocks),
                  "BLOCKS_DONE regrediu ou excedeu NUM_BLOCKS");
            last_blocks = int'(status[11:3]);
            if (status[1] === 1'b1) begin
                found = 1'b1;
                break;
            end
        end
        check(found, "Timeout aguardando DONE");
        check_word("AES_STATUS final", status, status_word(case_blocks, 1'b0, 1'b1, 1'b0));
    endtask

    // START durante BUSY, com MODE inválido e KEY alterada após o snapshot.
    task automatic disturb_during_busy;
        write_reg(6'h00, ~case_key[127:96]);
        write_reg(6'h0b, {27'd0, 3'd7, !1'(case_decrypt), 1'b1});
        check(dut.aes_busy === 1'b1, "Cenario invalido: START perturbador apos o fim da operacao");
    endtask

    task automatic run_case(input logic [1:0] div);
        bit disturb, decoy;
        int unsigned starts_before;
        disturb = (case_blocks == 256) && (div >= 2'd2);
        decoy = ((case_id % 4) == 3);

        set_system_control(2'd0, 1'b0, 1'b0);                 // 1
        load_case_memory();                                    // 2
        program_case(decoy);                                   // 3..7
        current_div = div;
        set_system_control(div, 1'b1, 1'b0);                   // 8
        wait_lock_spi();                                       // 9
        set_system_control(div, 1'b1, 1'b1);                   // 10
        check(dut.aes_mem_owned === 1'b1, "Owner AES nao confirmado no dominio do sistema");

        write_count = 0;
        starts_before = aes_start_count;
        monitor_active = 1'b1;
        write_reg(6'h0b, {27'd0, 3'(case_mode), 1'(case_decrypt), 1'b1});   // 11
        if (disturb)
            disturb_during_busy();
        wait_done();                                           // 12
        monitor_active = 1'b0;
        check(write_count == 4 * case_blocks, "Quantidade incorreta de escritas");
        check(aes_start_count - starts_before == (disturb ? 2 : 1),
              "Quantidade incorreta de START entregues ao engine");
        if (!disturb)
            expect_reg(6'h0b, {27'd0, 3'(case_mode), 1'(case_decrypt), 1'b0});

        set_system_control(div, 1'b1, 1'b0);                   // 13
        check(dut.aes_mem_owned === 1'b0, "Owner AES ainda confirmado apos devolucao");
        check_case_memory();                                   // 14

        // DONE permanece sticky; ao desligar o PLL, o status zera (decisão 1).
        expect_reg(6'h0c, status_word(case_blocks, 1'b0, 1'b1, 1'b0));
        set_system_control(div, 1'b0, 1'b0);
        expect_reg(6'h0f, 32'd0);
        expect_reg(6'h0c, 32'd0);
        check(dut.sys_rst_n === 1'b0, "Dominio do sistema fora de reset com PLL desligado");
        completed_cases++;
        $display("CASO_OK id=%0d mode=%0d decrypt=%0d blocks=%0d div=/%0d%s%s",
                 case_id, case_mode, case_decrypt, case_blocks, 1 << div,
                 disturb ? " start_em_busy" : "", decoy ? " decoy" : "");
    endtask

    // ------------------------------------------------------------------
    // Casos dirigidos
    // ------------------------------------------------------------------
    // START sem PLL e START sem MEM_SEL_AES: descartados, sem execução posterior.
    task automatic start_out_of_sequence;
        int unsigned toggles_before, starts_before;
        toggles_before = cmd_req_toggles;
        starts_before = aes_start_count;

        set_system_control(2'd0, 1'b0, 1'b1);
        write_reg(6'h0a, 32'd1);
        write_reg(6'h0b, 32'h00000001);
        check(cmd_req_toggles == toggles_before, "START aceito com PLL desligado");
        current_div = 2'd0;
        set_system_control(2'd0, 1'b1, 1'b1);
        wait_lock_spi();
        #(OWNER_SETTLE_NS);
        check(aes_start_count == starts_before, "START sem PLL foi executado depois do lock");
        expect_reg(6'h0c, 32'd0);

        set_system_control(2'd0, 1'b1, 1'b0);
        write_reg(6'h0b, 32'h00000001);
        #(OWNER_SETTLE_NS);
        check(cmd_req_toggles == toggles_before, "START aceito com MEM_SEL_AES=0");
        check(aes_start_count == starts_before, "START sem MEM_SEL_AES chegou ao engine");
        expect_reg(6'h0c, 32'd0);

        set_system_control(2'd0, 1'b0, 1'b0);
        check_guard_memory("memoria apos START fora de sequencia");
    endtask

    // Configurações inválidas via SPI: ERROR sem acesso à memória.
    task automatic invalid_configurations;
        int unsigned starts_before;
        current_div = 2'd3;
        set_system_control(2'd3, 1'b1, 1'b0);
        wait_lock_spi();
        set_system_control(2'd3, 1'b1, 1'b1);
        starts_before = aes_start_count;

        write_reg(6'h0a, 32'd0);
        write_reg(6'h0b, 32'h00000001);
        expect_reg(6'h0c, status_word(0, 1'b1, 1'b0, 1'b0));
        rejected_cases++;
        write_reg(6'h0a, 32'd257);
        write_reg(6'h0b, 32'h00000001);
        expect_reg(6'h0c, status_word(0, 1'b1, 1'b0, 1'b0));
        rejected_cases++;
        // PCBC: código definido no guia, rejeitado nesta v1.0 (Semana 10).
        write_reg(6'h0a, 32'd1);
        write_reg(6'h0b, {27'd0, 3'd2, 1'b0, 1'b1});
        expect_reg(6'h0c, status_word(0, 1'b1, 1'b0, 1'b0));
        rejected_cases++;
        // Cada START inválido chega ao engine, que o rejeita sem processar.
        check(aes_start_count - starts_before == 3, "START invalido nao chegou ao engine");

        set_system_control(2'd3, 1'b1, 1'b0);
        set_system_control(2'd3, 1'b0, 1'b0);
        expect_reg(6'h0c, 32'd0);
        check_guard_memory("memoria apos configuracao invalida");
    endtask

    // Aborto durante a operação, por rst_n global ou por PLL_ENABLE=0.
    // A memória preserva as palavras já gravadas, sem rollback.
    task automatic abort_case(input bit by_reset);
        int unsigned aborted_words;
        logic [31:0] value, wanted;
        bit found;

        set_system_control(2'd0, 1'b0, 1'b0);
        load_case_memory();
        program_case(1'b0);
        current_div = 2'd3;
        set_system_control(2'd3, 1'b1, 1'b0);
        wait_lock_spi();
        set_system_control(2'd3, 1'b1, 1'b1);
        write_count = 0;
        monitor_active = 1'b1;
        write_reg(6'h0b, {27'd0, 3'(case_mode), 1'(case_decrypt), 1'b1});

        found = 1'b0;
        for (int cycle = 0; cycle < 4000; cycle++) begin
            @(posedge dut.sys_clk);
            if (write_count >= 8) begin
                found = 1'b1;
                break;
            end
        end
        check(found, "Timeout antes do aborto");

        if (by_reset)
            apply_reset();
        else
            set_system_control(2'd3, 1'b0, 1'b1);
        monitor_active = 1'b0;
        aborted_words = write_count;
        check(aborted_words < 4 * case_blocks, "Operacao terminou antes do aborto");
        check((dut.sys_rst_n === 1'b0) && (dut.aes_busy === 1'b0), "Engine nao abortou");
        expect_reg(6'h0c, 32'd0);
        expect_reg(6'h0f, 32'd0);
        if (by_reset) begin
            expect_reg(6'h0e, 32'd0);
            expect_reg(6'h0a, 32'd0);
        end else begin
            set_system_control(2'd3, 1'b0, 1'b0);
        end
        #200;
        check(write_count == aborted_words, "Escrita AES apos o aborto");

        for (int address = 0; address < 1024; address++) begin
            external_read(address, value);
            if (address < aborted_words)
                wanted = expected[address / 4][127 - 32*(address % 4) -: 32];
            else if (address < 4 * case_blocks)
                wanted = inputs[address / 4][127 - 32*(address % 4) -: 32];
            else
                wanted = guard_word(address);
            check_word("memoria apos aborto", value, wanted);
        end
        aborted_cases++;
        $display("ABORTO_OK id=%0d causa=%s palavras_gravadas=%0d",
                 case_id, by_reset ? "rst_n" : "PLL_ENABLE=0", aborted_words);
    endtask

    // ------------------------------------------------------------------
    // Sequência principal
    // ------------------------------------------------------------------
    initial begin : directed_tests
        integer file_handle, scan_count, total_cases;
        logic [31:0] value;
        string extra_token;

        if ($value$plusargs("vectors=%s", vectors_path)) begin end
        file_handle = $fopen(vectors_path, "r");
        if (file_handle == 0)
            $fatal(1, "Vetores ausentes: execute make vectors; arquivo=%s", vectors_path);
        scan_count = $fscanf(file_handle, "%d", total_cases);
        check((scan_count == 1) && (total_cases == 22), "Arquivo precisa dos 22 casos previstos");
        case_id = -1;

        // Bootstrap: SPI acessível com PLL desligado e AES em reset.
        apply_reset();
        for (int address = 0; address < 16; address++)
            expect_reg(6'(address), (address == 13) ? FRONTEND_VERSION : 32'd0);

        // MEMORY DATA com PLL desligado; reset não apaga a memória.
        fill_guard_memory();
        external_read(1023, value);
        check_word("ultimo endereco fisico", value, guard_word(1023));
        apply_reset();
        external_read(0, value);
        check_word("reset nao apaga memoria", value, guard_word(0));

        start_out_of_sequence();
        invalid_configurations();

        for (int vector_index = 0; vector_index < total_cases; vector_index++) begin
            scan_count = $fscanf(file_handle, "%d %d %d %d %h %h %h",
                                 case_id, case_mode, case_decrypt, case_blocks,
                                 case_key, case_iv, case_counter);
            check((scan_count == 7) && (case_id == vector_index), "Cabecalho de vetor invalido");
            for (int block_number = 0; block_number < case_blocks; block_number++) begin
                scan_count = $fscanf(file_handle, "%h %h",
                                     inputs[block_number], expected[block_number]);
                check(scan_count == 2, "Par entrada/esperado ausente");
            end
            // Abortos antes do caso nominal; o caso seguinte prova a recuperação.
            if (vector_index == 4)
                abort_case(1'b1);
            if (vector_index == 17)
                abort_case(1'b0);
            run_case(2'(vector_index % 4));
        end
        scan_count = $fscanf(file_handle, "%s", extra_token);
        check(scan_count == -1, "Dados excedentes no arquivo de vetores");
        $fclose(file_handle);

        check((completed_cases == 22) && (aborted_cases == 2) && (rejected_cases == 3),
              "Cobertura dirigida incompleta");
        $display("MINISOC_TOP_PASS checks=%0d operations=%0d aborts=%0d rejected=%0d vectors=%0d",
                 checks, completed_cases, aborted_cases, rejected_cases, total_cases);
        $finish;
    end

    initial begin : waveform
        if ($test$plusargs("waves")) begin
            $dumpfile("minisoc_top.vcd");
            $dumpvars(0, minisoc_top_tb);
        end
    end

    initial begin : watchdog
        #8000000 $fatal(1, "Timeout global do teste integrado");
    end
endmodule

`default_nettype wire
