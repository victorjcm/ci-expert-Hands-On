`default_nettype none

// Caixa-preta da memória para a síntese do chip (syn/synth.tcl).
// Mesmo nome e mesmas portas de rtl/minisoc_mem/minisoc_memory.sv,
// sem lógica. A simulação continua usando o RTL da memória.
// O latch de owner e o mux de clock ficam dentro da caixa-preta
// (J1 e J2 da análise de CDC da Semana 7).
module minisoc_memory (
    input  wire        i_mem_sel_aes,
    input  wire        i_aes_busy,
    output wire        o_mem_sel_aes,
    input  wire        mem_clk,
    input  wire [31:0] mem_i_data,
    input  wire        mem_i_wr_en,
    input  wire [9:0]  mem_i_addr,
    output wire [31:0] mem_o_data,
    input  wire        aes_clk,
    input  wire [31:0] aes_i_data,
    input  wire        aes_i_wr_en,
    input  wire [9:0]  aes_i_addr,
    output wire [31:0] aes_o_data
);
endmodule

`default_nettype wire
