// SPDX-License-Identifier: MIT OR Apache-2.0
// SPDX-FileCopyrightText: 2026 Howard M. Harte
//
// tb_tmds_out -- hdmi_tmds_out's simulation branch (PLL_SIM_FREE_RUN): the
// four lanes go to the right pins. Each lane carries a distinct constant
// symbol; the bench samples every pin on both edges of the 5x clock and
// checks that its bit stream is that lane's symbol, LSB first and repeating,
// that each _n pin is the complement of its _p, and that the clock lane
// carries 10'b1111100000. The vendor branches (serializer primitives and
// differential buffers) require vendor tools and board qualification.
`timescale 1ns / 1ps
`default_nettype none

module tb_tmds_out;
  logic clk_pix = 1'b0;
  logic clk_5x = 1'b0;
  logic rst_n = 1'b0;

  // 5x clock at 1 ns half-period; the pixel clock is its /5, edge-aligned.
  always #1 clk_5x = ~clk_5x;
  integer div = 0;
  always @(posedge clk_5x) begin
    div <= (div == 4) ? 0 : div + 1;
    if (div == 4) clk_pix <= 1'b1;
    if (div == 1) clk_pix <= 1'b0;
  end

  localparam logic [9:0] SymR = 10'b1101000101;
  localparam logic [9:0] SymG = 10'b0010111001;
  localparam logic [9:0] SymB = 10'b1000000011;
  localparam logic [9:0] SymC = 10'b1111100000;

  wire tmds_clk_p, tmds_clk_n;
  wire [2:0] tmds_d_p, tmds_d_n;
  hdmi_tmds_out dut (
      .clk_pix   (clk_pix),
      .clk_5x    (clk_5x),
      .clk_word  (1'b0),
      .rst_n     (rst_n),
      .tmds_r    (SymR),
      .tmds_g    (SymG),
      .tmds_b    (SymB),
      .tmds_clk_p(tmds_clk_p),
      .tmds_clk_n(tmds_clk_n),
      .tmds_d_p  (tmds_d_p),
      .tmds_d_n  (tmds_d_n)
  );

  integer errors = 0;
  wire [3:0] pad_p = {tmds_clk_p, tmds_d_p};
  wire [3:0] pad_n = {tmds_clk_n, tmds_d_n};

  // Capture 40 consecutive bits per lane (two per 5x cycle).
  logic [159:0] cap = '0;
  integer nbits = 0;
  logic capturing = 1'b0;
  task automatic sample ();
    if (capturing && nbits < 40) begin
      for (int i = 0; i < 4; i++) cap[i*40+nbits] = pad_p[i];
      nbits = nbits + 1;
    end
    if (capturing && pad_n !== ~pad_p) begin
      $display("FAIL: _n pins %b are not the complement of _p %b", pad_n, pad_p);
      errors = errors + 1;
    end
  endtask
  always @(posedge clk_5x) #0.1 sample ();
  always @(negedge clk_5x) #0.1 sample ();

  // A 40-bit capture of a repeating 10-bit symbol matches it at one of ten
  // bit offsets.
  function automatic bit repeats(input logic [39:0] bits, input logic [9:0] sym);
    bit ok;
    for (int off = 0; off < 10; off++) begin
      ok = 1'b1;
      for (int k = 0; k < 30; k++) if (bits[off+k] !== sym[k%10]) ok = 1'b0;
      if (ok) return 1'b1;
    end
    return 1'b0;
  endfunction

  initial begin
    repeat (8) @(posedge clk_pix);
    rst_n = 1'b1;
    repeat (8) @(posedge clk_pix);
    capturing = 1'b1;
    wait (nbits == 40);
    capturing = 1'b0;
    if (!repeats(cap[0+:40], SymB)) begin
      $display("FAIL: lane 0 (blue) stream %b", cap[0+:40]);
      errors = errors + 1;
    end
    if (!repeats(cap[40+:40], SymG)) begin
      $display("FAIL: lane 1 (green) stream %b", cap[40+:40]);
      errors = errors + 1;
    end
    if (!repeats(cap[80+:40], SymR)) begin
      $display("FAIL: lane 2 (red) stream %b", cap[80+:40]);
      errors = errors + 1;
    end
    if (!repeats(cap[120+:40], SymC)) begin
      $display("FAIL: clock lane stream %b", cap[120+:40]);
      errors = errors + 1;
    end
    if (errors == 0) $display("PASS: hdmi_tmds_out lanes, order and polarity");
    else $display("tb_tmds_out: %0d error(s)", errors);
    $finish;
  end
endmodule

`default_nettype wire
