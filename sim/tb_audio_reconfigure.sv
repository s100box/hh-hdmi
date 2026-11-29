// SPDX-License-Identifier: MIT OR Apache-2.0
// SPDX-FileCopyrightText: 2026 Howard M. Harte
`timescale 1ns / 1ps
`default_nettype none

module tb_audio_reconfigure;
  logic clk = 1'b0;
  always #5 clk = !clk;

  logic rst_n = 1'b0, slots = 1'b0;
  logic field_end = 1'b0;
  logic [1:0] rate = 2'd0;
  logic [7:0] vic = 8'd4;
  logic [12:0] div_max = 13'd1546;
  logic [7:0] div_frac = 8'd224;
  logic [15:0] sample_value = 16'h4800;
  logic [4:0] counter;
  wire packet_enable = slots && counter == 0;
  wire [23:0] header;
  wire [223:0] subs;
  wire audio_sample_tick;
  wire [1:0] audio_rate_active;

  hdmi_audio_src #(
      .CLK_PIX_HZ(74_250_000)
  ) dut (
      .clk_pix        (clk),
      .rst_n          (rst_n),
      .audio_l        (sample_value),
      .audio_r        (~sample_value),
      .aud_rate       (rate),
      .aud_depth      (2'd0),
      .vic            (vic),
      .aud_div_max_i  (div_max),
      .aud_div_frac_i (div_frac),
      .packet_enable,
      .counter,
      .video_field_end(field_end),
      .header,
      .subs,
      .audio_sample_tick,
      .audio_rate_active
  );

  int cycle = 0;
  always @(posedge clk) begin
    if (!rst_n) begin
      cycle   <= 0;
      counter <= 0;
    end else begin
      cycle   <= cycle + 1;
      counter <= counter + 1'b1;
    end
  end

  task automatic next_packet;
    do @(negedge clk); while (!slots || counter != 1);
  endtask

  task automatic check_acr(input int expected_n, input int expected_cts);
    logic [55:0] sub;
    sub = subs[55:0];
    if (header !== 24'h000001 || subs !== {4{sub}} ||
        {sub[35:32], sub[47:40], sub[55:48]} !== 20'(expected_n) ||
        {sub[11:8], sub[23:16], sub[31:24]} !== 20'(expected_cts))
      $fatal(
          1,
          "expected ACR N=%0d CTS=%0d, header=%h subpacket=%h",
          expected_n,
          expected_cts,
          header,
          sub
      );
  endtask

  task automatic check_aif(input logic [2:0] frequency_code);
    if (header !== 24'h0A0184 || subs[23:16] !== {3'd0, frequency_code, 2'b01} ||
        8'(header[7:0] + header[15:8] + header[23:16] +
           subs[7:0] + subs[15:8] + subs[23:16]) !== 8'd0)
      $fatal(
          1,
          "expected Audio InfoFrame frequency code %0d, got header=%h body=%h",
          frequency_code,
          header,
          subs[23:0]
      );
  endtask

  task automatic check_packet_held(input logic [23:0] packet_header,
                                   input logic [223:0] packet_subs);
    while (counter != 31) begin
      @(negedge clk);
      if (header !== packet_header || subs !== packet_subs)
        $fatal(1, "packet %h changed while being serialized at pixel %0d", packet_header, counter);
    end
  endtask

  task automatic check_avi(input logic [7:0] expected_vic, input logic [1:0] aspect);
    logic [7:0] sum;
    sum = header[7:0] + header[15:8] + header[23:16];
    for (int i = 0; i < 28; i++) sum += subs[8*i+:8];
    if (header !== 24'h0D0282 || subs[39:32] !== expected_vic ||
        subs[21:20] !== aspect || sum !== 8'd0)
      $fatal(1, "expected AVI VIC %0d aspect %0d with valid checksum", expected_vic, aspect);
  endtask

  task automatic first_new_samples(input int period_floor, input int fraction);
    int accepted;
    accepted = cycle;
    for (int i = 1; i <= 4; i++) begin
      do begin
        @(negedge clk);
        if (slots && counter == 1 && (header[7:0] == 8'h02 || header[7:0] == 8'h01))
          $fatal(1, "an old sample or CTS escaped the configuration change");
      end while (!audio_sample_tick);
      // The enable is visible one edge before the corresponding sample is captured.
      if (cycle + 1 - accepted != i * period_floor + ((i - 1) * fraction) / 256)
        $fatal(1, "new divider sample %0d arrived after %0d clocks", i, cycle + 1 - accepted);
      if (audio_rate_active !== rate) $fatal(1, "sample producer sees the wrong active rate");
    end
    do next_packet(); while (header[7:0] != 8'h02);
    if (header !== 24'h100F02) $fatal(1, "new sample stream did not start a new IEC block");
    for (int i = 0; i < 4; i++) begin
      if (subs[56*i+8+:16] !== sample_value || subs[56*i+32+:16] !== ~sample_value)
        $fatal(1, "sample %0d retained audio from the previous configuration", i);
    end
  endtask

  initial begin
    logic [223:0] old_acr;
    logic [223:0] old_avi;
    repeat (4) @(negedge clk);
    rst_n = 1'b1;
    slots = 1'b1;

    // EDID initially defaults to 48 kHz. Change to 32 kHz inside an ACR packet.
    do next_packet(); while (header[7:0] != 8'h01);
    check_acr(6144, 74249);
    old_acr = subs;
    repeat (8) @(negedge clk);
    rate         = 2'd2;
    div_max      = 13'd2320;
    div_frac     = 8'd80;
    sample_value = 16'h3200;
    check_packet_held(24'h000001, old_acr);
    next_packet();
    check_aif(3'd1);
    first_new_samples(2320, 80);
    do next_packet(); while (header[7:0] != 8'h01);
    check_acr(4096, 74249);

    // Leave old samples queued and switch back after the old counter has
    // passed the shorter period's terminal count. Keep video and reset running.
    slots = 1'b0;
    do @(negedge clk); while (!dut.audio_en);
    repeat (5 * 2320 + 1750) @(negedge clk);
    if (dut.fifo_empty || dut.gidx == 0 || dut.aud_div <= 13'd1546)
      $fatal(1, "shorter-period setup failed");
    rate         = 2'd0;
    div_max      = 13'd1546;
    div_frac     = 8'd224;
    sample_value = 16'h4800;
    repeat (2) @(negedge clk);
    slots = 1'b1;
    next_packet();
    check_aif(3'd3);
    first_new_samples(1546, 224);
    do next_packet(); while (header[7:0] != 8'h01);
    check_acr(6144, 74249);

    // At a 2.5-clock sample period, two CTS windows (122 clocks each) end
    // before the first slot. The third (123 clocks) ends inside that packet.
    rst_n    = 1'b0;
    slots    = 1'b0;
    rate     = 2'd1;
    div_max  = 13'd2;
    div_frac = 8'd128;
    repeat (4) @(negedge clk);
    rst_n = 1'b1;
    repeat (340) @(negedge clk);
    slots = 1'b1;
    next_packet();
    check_acr(6272, 122);
    old_acr = subs;
    check_packet_held(24'h000001, old_acr);
    next_packet();
    check_acr(6272, 123);

    // The 23rd measurement finishes on the first slot edge. The preceding
    // measurement can launch there, and the new one must remain pending.
    slots = 1'b0;
    while (cycle < 2801) @(negedge clk);
    slots = 1'b1;
    next_packet();
    if (cycle != 2817) $fatal(1, "coincident ACR setup failed");
    check_acr(6272, 122);
    next_packet();
    check_acr(6272, 123);

    // An old divider tick coincides with the slot that accepts new settings.
    // The producer must skip that edge just as the sample collector does.
    rst_n    = 1'b0;
    slots    = 1'b1;
    rate     = 2'd0;
    div_max  = 13'd33;
    div_frac = 8'd0;
    repeat (4) @(negedge clk);
    if (audio_sample_tick !== 1'b0) $fatal(1, "sample tick during reset");
    rst_n = 1'b1;
    repeat (28) @(negedge clk);
    rate    = 2'd2;
    div_max = 13'd40;
    repeat (4) @(negedge clk);
    if (cycle != 32 || !dut.audio_en || !packet_enable || audio_rate_active !== 2'd0)
      $fatal(1, "coincident sample setup failed");
    if (audio_sample_tick !== 1'b0) $fatal(1, "sample tick on a reconfiguration edge");
    next_packet();
    check_aif(3'd1);
    first_new_samples(40, 0);

    // A live video-mode change cannot edit the AVI packet already on the wire.
    rst_n    = 1'b0;
    div_max  = 13'd1546;
    div_frac = 8'd224;
    repeat (4) @(negedge clk);
    rst_n = 1'b1;
    do next_packet(); while (header[7:0] != 8'h82);
    check_avi(8'd4, 2'd2);
    old_avi = subs;
    repeat (8) @(negedge clk);
    vic = 8'd2;
    check_packet_held(24'h0D0282, old_avi);
    field_end = 1'b1;
    @(negedge clk);
    field_end = 1'b0;
    do next_packet(); while (header[7:0] != 8'h82);
    check_avi(8'd2, 2'd1);

    $display("tb_audio_reconfigure: PASS (live 48/32 kHz changes, fresh CTS, and delayed slots)");
    $finish;
  end

  initial begin
    #3000000;
    $fatal(1, "audio reconfiguration timed out");
  end
endmodule

`default_nettype wire
