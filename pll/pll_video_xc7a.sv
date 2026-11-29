// SPDX-License-Identifier: MIT OR Apache-2.0
// SPDX-FileCopyrightText: 2026 Howard M. Harte
`timescale 1ns / 1ps
//-----------------------------------------------------------------------------
// pll/pll_video_xc7a.sv -- HDMI pixel and 5x clocks on Xilinx 7-series
// (MicroPhase A7-Lite, xc7a200t-2), from the 50 MHz oscillator.
//
// The Xilinx twin of pll_video_60k.v / pll_video_138k.v: same module name and
// ports, so a board top instantiates any of them unchanged. PIX_KHZ selects
// the pixel clock:
//
//   74250  1280x720p60, exact CEA VIC 4. Two stages, as on the Gowin parts:
//            50 MHz x27 (VCO 1350) /50      -> 27 MHz, through a BUFG
//            27 MHz x41.25 (VCO 1113.75) /3 -> 371.25,  /15 -> 74.25
//          One stage cannot do it: 74.25 = 50 x 297/200, and the only 1/8-step
//          multiplier that fits puts the VCO outside 600-1440 MHz.
//   40000  800x600@60 VESA.  50 x20 (VCO 1000) /5 -> 200,   /25 -> 40
//   75000  1280x720 at 60.6 Hz. 50 x22.5 (VCO 1125) /3 -> 375, /15 -> 75
//
// OSERDESE2 needs CLK and CLKDIV from one MMCM through the same buffer type
// (DRC REQP-1580), hence one BUFG each on two outputs of the same MMCM.
// The oscillator reaches each MMCM through a BUFG of this module's own, so
// several clock wrappers can share the one input pin wherever the placer puts
// them; nothing downstream depends on phase against the pin.
//-----------------------------------------------------------------------------
`default_nettype none

// verilog_lint: waive module-filename -- every board's wrapper shares one module name
module pll_video #(
    parameter int unsigned PIX_KHZ = 74250
) (
    input  wire clkin,    // 50 MHz
    output wire clkout,   // pixel clock
    output wire clkoutd,  // 5x pixel clock (serializer bit clock, DDR)
    output wire lock
);

`ifdef PLL_SIM_FREE_RUN
  localparam real HalfPix = 500000.0 / PIX_KHZ;
  reg clkout_r = 1'b0;
  reg clkoutd_r = 1'b0;
  initial begin
    #100;
    forever #(HalfPix) clkout_r = ~clkout_r;
  end
  initial begin
    #100;
    forever #(HalfPix / 5.0) clkoutd_r = ~clkoutd_r;
  end
  assign clkout  = clkout_r;
  assign clkoutd = clkoutd_r;
  assign lock    = 1'b1;
  /* verilator lint_off UNUSED */
  wire _unused = clkin;
  /* verilator lint_on UNUSED */
`else
  if (PIX_KHZ != 74250 && PIX_KHZ != 40000 && PIX_KHZ != 75000) begin : g_bad
    $error("pll_video: unsupported PIX_KHZ (74250, 40000 or 75000)");
  end

  wire clkin_g;
  BUFG u_bufg_in (
      .I(clkin),
      .O(clkin_g)
  );

  // ---- reference into the video MMCM ----------------------------------------
  wire ref_clk, ref_lock;
  if (PIX_KHZ == 74250) begin : g_ref
    wire r_fb, r_27;
    MMCME2_BASE #(
        .CLKIN1_PERIOD   (20.000),
        .DIVCLK_DIVIDE   (1),
        .CLKFBOUT_MULT_F (27.000),
        .CLKOUT0_DIVIDE_F(50.000),
        .STARTUP_WAIT    ("FALSE")
    ) u_mmcm_ref (
        .CLKIN1   (clkin_g),
        .CLKFBIN  (r_fb),
        .CLKFBOUT (r_fb),
        .CLKFBOUTB(),
        .CLKOUT0  (r_27),
        .CLKOUT0B (),
        .CLKOUT1  (),
        .CLKOUT1B (),
        .CLKOUT2  (),
        .CLKOUT2B (),
        .CLKOUT3  (),
        .CLKOUT3B (),
        .CLKOUT4  (),
        .CLKOUT5  (),
        .CLKOUT6  (),
        .LOCKED   (ref_lock),
        .PWRDWN   (1'b0),
        .RST      (1'b0)
    );
    // A cascaded MMCM is reached through a global buffer.
    BUFG u_bufg_27 (
        .I(r_27),
        .O(ref_clk)
    );
  end else begin : g_noref
    assign ref_clk  = clkin_g;
    assign ref_lock = 1'b1;
  end

  localparam real RefPeriod = (PIX_KHZ == 74250) ? 37.037 : 20.000;
  localparam real VidMult = (PIX_KHZ == 74250) ? 41.250 : (PIX_KHZ == 40000) ? 20.000 : 22.500;
  localparam int FastDiv = (PIX_KHZ == 40000) ? 5 : 3;

  wire v_fb, v_fast, v_slow, v_lock;
  MMCME2_BASE #(
      .BANDWIDTH      ("OPTIMIZED"),
      .CLKIN1_PERIOD  (RefPeriod),
      .DIVCLK_DIVIDE  (1),
      .CLKFBOUT_MULT_F(VidMult),
      .CLKOUT1_DIVIDE (FastDiv),
      .CLKOUT2_DIVIDE (FastDiv * 5),
      .STARTUP_WAIT   ("FALSE")
  ) u_mmcm_vid (
      .CLKIN1   (ref_clk),
      .CLKFBIN  (v_fb),
      .CLKFBOUT (v_fb),
      .CLKFBOUTB(),
      .CLKOUT0  (),
      .CLKOUT0B (),
      .CLKOUT1  (v_fast),
      .CLKOUT1B (),
      .CLKOUT2  (v_slow),
      .CLKOUT2B (),
      .CLKOUT3  (),
      .CLKOUT3B (),
      .CLKOUT4  (),
      .CLKOUT5  (),
      .CLKOUT6  (),
      .LOCKED   (v_lock),
      .PWRDWN   (1'b0),
      .RST      (~ref_lock)
  );

  BUFG u_bufg_5x (
      .I(v_fast),
      .O(clkoutd)
  );
  BUFG u_bufg_pix (
      .I(v_slow),
      .O(clkout)
  );

  assign lock = ref_lock & v_lock;
`endif

endmodule

`default_nettype wire
