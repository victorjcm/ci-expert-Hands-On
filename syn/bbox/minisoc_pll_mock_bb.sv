`default_nettype none

// Caixa-preta do PLL para a síntese do chip (syn/synth.tcl).
// Mesmo nome e mesmas portas de rtl/minisoc_pll/minisoc_pll_mock.sv,
// sem lógica. A simulação continua usando o RTL do mock.
// O parâmetro LOCK_SEED foi omitido: o top não o sobrescreve.
// O clock sys_clk é criado no pino o_sys_clk (syn/constraints.sdc).
module minisoc_pll_mock (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       i_enable,
    input  wire [1:0] i_div_sel,
    output wire       o_sys_clk,
    output wire       o_locked
);
endmodule

`default_nettype wire
