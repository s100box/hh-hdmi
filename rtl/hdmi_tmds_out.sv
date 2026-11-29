// SPDX-License-Identifier: MIT OR Apache-2.0
// SPDX-FileCopyrightText: 2026 Howard M. Harte
`timescale 1ns / 1ps
//----------------------------------------------------------------------------
// hdmi_tmds_out.sv -- the four TMDS lanes from 10-bit symbols to the pins.
//
// Four serializers and four differential output buffers in one instance, so a
// machine's top stays the same file on every board: Gowin OSER10 with
// ELVDS_OBUF (TLVDS_OBUF with GOWIN_TLVDS = 1), VENDOR_XILINX, VENDOR_XILINX_US
// or PLL_SIM_FREE_RUN (doc/hh-hdmi-design.md section 10). clk_pix and clk_5x
// come from one PLL; clk_word (pixel x 5/4, same MMCM) is used only by the
// UltraScale+ branch, so tie it low elsewhere. rst_n may be asynchronous. The
// clock lane carries 10'b1111100000 through the same serializer as the data,
// so its skew to the data lanes is the serializers' own.
//----------------------------------------------------------------------------
`default_nettype none

module hdmi_tmds_out #(
    parameter bit GOWIN_TLVDS = 1'b0  // Gowin only: TLVDS_OBUF instead of ELVDS_OBUF
) (
    input wire logic clk_pix,
    input wire logic clk_5x,
    input wire logic clk_word,  // UltraScale+ only (pixel x 5/4)
    input wire logic rst_n,

    input wire logic [9:0] tmds_r,  // lane 2
    input wire logic [9:0] tmds_g,  // lane 1
    input wire logic [9:0] tmds_b,  // lane 0

    output wire logic       tmds_clk_p,
    output wire logic       tmds_clk_n,
    output wire logic [2:0] tmds_d_p,
    output wire logic [2:0] tmds_d_n
);

  // Lane order: [0] blue, [1] green, [2] red, [3] clock.
  wire [9:0] sym[4];
  assign sym[0] = tmds_b;
  assign sym[1] = tmds_g;
  assign sym[2] = tmds_r;
  assign sym[3] = 10'b1111100000;

  wire [3:0] ser;
  wire [3:0] pad_p, pad_n;
  assign tmds_d_p   = pad_p[2:0];
  assign tmds_d_n   = pad_n[2:0];
  assign tmds_clk_p = pad_p[3];
  assign tmds_clk_n = pad_n[3];

`ifdef PLL_SIM_FREE_RUN
  `define _HDMI_OUT_SIM
`elsif VENDOR_XILINX_US
  `define _HDMI_OUT_XUS
`elsif VENDOR_XILINX
  `define _HDMI_OUT_X7
`endif

`ifdef _HDMI_OUT_XUS
  // ---- UltraScale+ : gearbox + OSERDESE3, resets synchronized per domain ----
  (* ASYNC_REG = "TRUE" *)logic [2:0] rst_pix_sr = 3'b000;
  (* ASYNC_REG = "TRUE" *)logic [2:0] rst_word_sr = 3'b000;
  always_ff @(posedge clk_pix or negedge rst_n) begin
    if (!rst_n) rst_pix_sr <= 3'b000;
    else rst_pix_sr <= {rst_pix_sr[1:0], 1'b1};
  end
  always_ff @(posedge clk_word or negedge rst_n) begin
    if (!rst_n) rst_word_sr <= 3'b000;
    else rst_word_sr <= {rst_word_sr[1:0], 1'b1};
  end

  for (genvar i = 0; i < 4; i++) begin : g_lane
    hdmi_serializer_us u_ser (
        .clk_pix   (clk_pix),
        .rst_pix_n (rst_pix_sr[2]),
        .parallel  (sym[i]),
        .clk_word  (clk_word),
        .rst_word_n(rst_word_sr[2]),
        .clk_bit   (clk_5x),
        .serial    (ser[i]),
        .aligned   (),
        .slip      ()
    );
    OBUFDS u_obuf (
        .I (ser[i]),
        .O (pad_p[i]),
        .OB(pad_n[i])
    );
  end
`else
  for (genvar i = 0; i < 4; i++) begin : g_lane
    hdmi_serializer u_ser (
        .clk_pix   (clk_pix),
        .clk_pix_5x(clk_5x),
        .reset_n   (rst_n),
        .parallel  (sym[i]),
        .serial    (ser[i])
    );
`ifdef _HDMI_OUT_SIM
    assign pad_p[i] = ser[i];
    assign pad_n[i] = ~ser[i];
`elsif _HDMI_OUT_X7
    OBUFDS u_obuf (
        .I (ser[i]),
        .O (pad_p[i]),
        .OB(pad_n[i])
    );
`else
    if (GOWIN_TLVDS) begin : g_tlvds
      TLVDS_OBUF u_obuf (
          .I (ser[i]),
          .O (pad_p[i]),
          .OB(pad_n[i])
      );
    end else begin : g_elvds
      ELVDS_OBUF u_obuf (
          .I (ser[i]),
          .O (pad_p[i]),
          .OB(pad_n[i])
      );
    end
`endif
  end

  /* verilator lint_off UNUSED */
  wire _unused = &{1'b0, clk_word};
  /* verilator lint_on UNUSED */
`endif

  `undef _HDMI_OUT_SIM
  `undef _HDMI_OUT_XUS
  `undef _HDMI_OUT_X7

endmodule

`default_nettype wire
