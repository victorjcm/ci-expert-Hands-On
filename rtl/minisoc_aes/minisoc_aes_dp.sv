`timescale 1ns/1ps

// Datapath AES-128 iterativo: AddRoundKey inicial e dez rodadas.
// O controlador deve manter o banco de chaves válido e estável durante busy.
module minisoc_aes_dp (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         i_start,
    input  wire [127:0] i_block,
    input  wire         i_decrypt_primitive,
    input  wire         i_keys_ready,
    input  wire [127:0] i_round_key,
    output logic        o_busy,
    output logic        o_done,
    output logic [127:0] o_result,
    output wire [3:0]   o_round_index
);
    logic [127:0] state_q;
    logic [3:0] round_q;
    logic decrypt_q;
    wire [127:0] sub_state, shift_state, mix_state;
    wire [127:0] inv_shift_state, inv_sub_state;
    wire last_round;
    wire sel_enc_mid, sel_enc_last, sel_dec_mid, sel_dec_last;
    wire [127:0] init_state, enc_mid_state, enc_last_state;
    wire [127:0] dec_add_state, dec_mid_state, round_state;

    // Em IDLE, a chave inicial precisa estar disponível antes da aceitação.
    assign o_round_index = o_busy
                         ? (decrypt_q ? (4'd10 - round_q) : round_q)
                         : (i_decrypt_primitive ? 4'd10 : 4'd0);

    minisoc_aes_sub_bytes u_sub (
        .i_state(state_q), .o_state(sub_state));
    minisoc_aes_shift_rows u_shift (
        .i_state(sub_state), .o_state(shift_state));
    minisoc_aes_mix_columns u_mix (
        .i_state(shift_state), .o_state(mix_state));

    minisoc_aes_inv_shift_rows u_inv_shift (
        .i_state(state_q), .o_state(inv_shift_state));
    minisoc_aes_inv_sub_bytes u_inv_sub (
        .i_state(inv_shift_state), .o_state(inv_sub_state));

    // Seleções da rodada: vêm só de registradores e ficam prontas no início
    // do ciclo, bem antes do dado que passa pela S-box.
    assign last_round   = (round_q == 4'd10);
    assign sel_enc_mid  = !decrypt_q && !last_round;
    assign sel_enc_last = !decrypt_q &&  last_round;
    assign sel_dec_mid  =  decrypt_q && !last_round;
    assign sel_dec_last =  decrypt_q &&  last_round;

    // Um AddRoundKey por variante: o XOR da chave vem antes da escolha,
    // para que o caminho crítico não passe por um mux antes do XOR.
    minisoc_aes_add_round_key u_add_init (
        .i_state(i_block), .i_round_key(i_round_key), .o_state(init_state));
    minisoc_aes_add_round_key u_add_enc_mid (
        .i_state(mix_state), .i_round_key(i_round_key), .o_state(enc_mid_state));
    // Na rodada 10, a encriptação desvia MixColumns.
    minisoc_aes_add_round_key u_add_enc_last (
        .i_state(shift_state), .i_round_key(i_round_key), .o_state(enc_last_state));
    minisoc_aes_add_round_key u_add_dec (
        .i_state(inv_sub_state), .i_round_key(i_round_key), .o_state(dec_add_state));

    // Inversa convencional: XOR da chave antes de InvMixColumns.
    // Na rodada 10, a decriptação desvia InvMixColumns (usa dec_add_state).
    minisoc_aes_inv_mix_columns u_inv_mix (
        .i_state(dec_add_state), .o_state(dec_mid_state));

    // Escolha única no fim da rodada, em AND-OR: as quatro seleções são
    // mutuamente exclusivas e sempre há exatamente uma ativa.
    assign round_state = (enc_mid_state  & {128{sel_enc_mid}})
                       | (enc_last_state & {128{sel_enc_last}})
                       | (dec_mid_state  & {128{sel_dec_mid}})
                       | (dec_add_state  & {128{sel_dec_last}});

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q   <= 128'h0;
            round_q   <= 4'd0;
            decrypt_q <= 1'b0;
            o_busy    <= 1'b0;
            o_done    <= 1'b0;
            o_result  <= 128'h0;
        end else begin
            o_done <= 1'b0;
            if (o_busy) begin
                // Entrada, direção e starts posteriores não alteram o bloco em curso.
                state_q <= round_state;
                if (round_q == 4'd10) begin
                    o_result <= round_state;
                    o_busy   <= 1'b0;
                    o_done   <= 1'b1;
                end else begin
                    round_q <= round_q + 4'd1;
                end
            end else if (i_start && i_keys_ready) begin
                // AddRoundKey inicial com K0 (ou K10 na decriptação).
                state_q   <= init_state;
                round_q   <= 4'd1;
                decrypt_q <= i_decrypt_primitive;
                o_busy    <= 1'b1;
                o_result  <= 128'h0;
            end
        end
    end
endmodule
