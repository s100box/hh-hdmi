// SPDX-License-Identifier: MIT OR Apache-2.0
// SPDX-FileCopyrightText: 2026 Howard M. Harte
`timescale 1ns / 1ps
//-----------------------------------------------------------------------------
// pll/pll_video_xcku.sv -- HDMI pixel, word and bit clocks on Xilinx
// UltraScale+ (the XCKU5P board, -2), from the 50 MHz oscillator.
//
// The UltraScale+ twin of the other pll_video wrappers: same module name and
// ports plus `clkoutw`, the pixel x 5/4 word clock hdmi_serializer_us needs.
// All three outputs are integer dividers of one VCO at 20x the pixel clock
// (pixel /20, word /16, bit /4), so their rising edges coincide every 4
// pixel = 5 word = 20 bit periods. PIX_KHZ selects the pixel clock:
//
//   74250  1280x720p60, exact CEA VIC 4. Two stages (as
//          hh-xcku5p-dev's ku5p_hdmi_clocks, proven on this board):
//            50 MHz x27 (VCO 1350) /50 -> 27 MHz, through a BUFG
//            27 MHz x55 (VCO 1485)     -> 74.25 / 92.8125 / 371.25
//   40000  800x600@60 VESA.  50 x16 (VCO 800)  -> 40 / 50 / 200
//   75000  1280x720 at 60.6 Hz. 50 x30 (VCO 1500) -> 75 / 93.75 / 375
//
// The oscillator reaches each MMCM through a BUFG of this module's own, so
// several clock wrappers can share the one input pin; nothing downstream
// depends on phase against the pin.
//-----------------------------------------------------------------------------
`default_nettype none

// verilog_lint: waive module-filename -- every board's wrapper shares one module name
module pll_video #(
    parameter int unsigned PIX_KHZ = 74250
) (
    input  wire clkin,    // 50 MHz
    output wire clkout,   // pixel clock
    output wire clkoutd,  // 5x pixel clock (serializer bit clock, DDR)
    output wire clkoutw,  // 5/4 pixel clock (serializer word clock)
    output wire lock
);

`ifdef PLL_SIM_FREE_RUN
  localparam real HalfPix = 500000.0 / PIX_KHZ;
  reg clkout_r = 1'b0;
  reg clkoutd_r = 1'b0;
  reg clkoutw_r = 1'b0;
  initial begin
    #100;
    forever #(HalfPix) clkout_r = ~clkout_r;
  end
  initial begin
    #100;
    forever #(HalfPix / 5.0) clkoutd_r = ~clkoutd_r;
  end
  initial begin
    #100;
    forever #(HalfPix * 0.8) clkoutw_r = ~clkoutw_r;
  end
  assign clkout  = clkout_r;
  assign clkoutd = clkoutd_r;
  assign clkoutw = clkoutw_r;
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
    MMCME4_BASE #(
        .BANDWIDTH       ("OPTIMIZED"),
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
    BUFG u_bufg_27 (
        .I(r_27),
        .O(ref_clk)
    );
  end else begin : g_noref
    assign ref_clk  = clkin_g;
    assign ref_lock = 1'b1;
  end

  localparam real RefPeriod = (PIX_KHZ == 74250) ? 37.037 : 20.000;
  localparam real VidMult = (PIX_KHZ == 74250) ? 55.000 : (PIX_KHZ == 40000) ? 16.000 : 30.000;

  wire v_fb, pix_raw, word_raw, bit_raw, v_lock;
  MMCME4_BASE #(
      .BANDWIDTH       ("OPTIMIZED"),
      .CLKIN1_PERIOD   (RefPeriod),
      .DIVCLK_DIVIDE   (1),
      .CLKFBOUT_MULT_F (VidMult),
      .CLKOUT0_DIVIDE_F(20.000),
      .CLKOUT1_DIVIDE  (16),
      .CLKOUT2_DIVIDE  (4),
      .STARTUP_WAIT    ("FALSE")
  ) u_mmcm_vid (
      .CLKIN1   (ref_clk),
      .CLKFBIN  (v_fb),
      .CLKFBOUT (v_fb),
      .CLKFBOUTB(),
      .CLKOUT0  (pix_raw),
      .CLKOUT0B (),
      .CLKOUT1  (word_raw),
      .CLKOUT1B (),
      .CLKOUT2  (bit_raw),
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

  BUFG u_bufg_pix (
      .I(pix_raw),
      .O(clkout)
  );
  BUFG u_bufg_word (
      .I(word_raw),
      .O(clkoutw)
  );
  BUFG u_bufg_bit (
      .I(bit_raw),
      .O(clkoutd)
  );

  assign lock = ref_lock & v_lock;
`endif

endmodule

`default_nettype wire
