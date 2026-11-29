// SPDX-License-Identifier: MIT OR Apache-2.0
// SPDX-FileCopyrightText: 2026 Howard M. Harte
//
// tb_pll_video -- the PLL_SIM_FREE_RUN branch of each pll/pll_video_*
// wrapper (gate.sh compiles each in turn): lock high, the pixel clock at its
// rate and the DDR bit clock at 5x. The Gowin wrappers are fixed at 74.25 MHz;
// the Xilinx ones take PIX_KHZ (-DPLL_PIX_KHZ=<kHz>), and the UltraScale+ one
// also makes the 5/4 word clock (-DPLL_HAS_WORD). The primitive branch
// requires vendor timing analysis and board qualification.
`timescale 1ns / 1ps
`default_nettype none

module tb_pll_video;
  wire clkout, clkoutd, clkoutw, lock;
`ifdef PLL_HAS_WORD
  localparam real PixMhz = `PLL_PIX_KHZ / 1000.0;
  pll_video #(
      .PIX_KHZ(`PLL_PIX_KHZ)
  ) dut (
      .clkin  (1'b0),
      .clkout (clkout),
      .clkoutd(clkoutd),
      .clkoutw(clkoutw),
      .lock   (lock)
  );
`elsif PLL_PIX_KHZ
  localparam real PixMhz = `PLL_PIX_KHZ / 1000.0;
  pll_video #(
      .PIX_KHZ(`PLL_PIX_KHZ)
  ) dut (
      .clkin  (1'b0),
      .clkout (clkout),
      .clkoutd(clkoutd),
      .lock   (lock)
  );
  assign clkoutw = 1'b0;
`else
  localparam real PixMhz = 74.25;
  pll_video dut (
      .clkin  (1'b0),
      .clkout (clkout),
      .clkoutd(clkoutd),
      .lock   (lock)
  );
  assign clkoutw = 1'b0;
`endif

  integer errors = 0;
  realtime t0, t1;

  // Period of one clock, rising edge to rising edge, averaged over 100 cycles.
  task automatic check_period(input string name, input real want_ns, input int which);
    real got;
    if (which == 0) begin
      @(posedge clkout) t0 = $realtime;
      repeat (100) @(posedge clkout);
    end else if (which == 2) begin
      @(posedge clkoutw) t0 = $realtime;
      repeat (100) @(posedge clkoutw);
    end else begin
      @(posedge clkoutd) t0 = $realtime;
      repeat (100) @(posedge clkoutd);
    end
    t1  = $realtime;
    got = (t1 - t0) / 100.0;
    if (got < want_ns * 0.999 || got > want_ns * 1.001) begin
      $display("FAIL: %s period %.4f ns, want %.4f ns", name, got, want_ns);
      errors = errors + 1;
    end
  endtask

  initial begin
    #200;
    if (lock !== 1'b1) begin
      $display("FAIL: lock = %b", lock);
      errors = errors + 1;
    end
    check_period("clkout", 1000.0 / PixMhz, 0);
    check_period("clkoutd", 200.0 / PixMhz, 1);
`ifdef PLL_HAS_WORD
    check_period("clkoutw", 800.0 / PixMhz, 2);
`endif
    if (errors == 0) $display("PASS: pll_video free-run clocks and lock");
    else $display("tb_pll_video: %0d error(s)", errors);
    $finish;
  end
endmodule

`default_nettype wire
