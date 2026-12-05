// SPDX-FileCopyrightText: 2026 Chili.CHIPS
//
// SPDX-License-Identifier: BSD-3-Clause

//==========================================================================
// openCologne * NLnet-sponsored open-source design ware for GateMate
//--------------------------------------------------------------------------
// Description: Timing-closure test of the fabric side of CC_SERDES
// (openCologne#19): how fast can logic run on the SerDes core clock, at
// 62.5 and 125 MHz, and how many logic levels fit between two registers.
//
//   One CC_SERDES (ccfpga_serdes.SYNTH.sv), data path WIDTH bits at
//   LINE_RATE, 8b/10b on. Its core clock (PLL_CLK_O) clocks everything:
//
//     PRBS (WIDTH-bit LFSR) -> tx_ser ---------------> TX_DATA_I
//     RX_DATA_O -> rx_ser -> LEVELS logic levels -> rx_lvl -> PRBS check
//
//   - tx_ser and rx_ser sit right at the CC_SERDES ports. nextpnr does not
//     time those ports (openCologne-PCIE#35, nextpnr#1882): only the fabric
//     paths between registers are measured.
//   - LEVELS: each level is one CPE per bit, y[i] = x[i] ^ (inj & x[i+1] &
//     x[i+2]), its output kept, so synthesis cannot merge or rebalance the
//     levels. inj is the board button (pressed: errors); released, every
//     level passes its input on and the check sees the PRBS.
//   - The check: the received word must be the last one shifted by a bit,
//     with the LFSR feedback in bit 0; the mismatch bits are ORed in
//     registered stages of one level each. led lights on an error (sticky).
//
//   Core clock = LINE_RATE / (WIDTH x 10/8):
//     WIDTH 64, 5000 Mb/s: 62.5 MHz     WIDTH 32, 2500 Mb/s: 62.5 MHz
//     WIDTH 32, 5000 Mb/s: 125 MHz      WIDTH 16, 2500 Mb/s: 125 MHz
//
//   WORK IN PROGRESS: built for nextpnr timing only (step 1 of #19). The
//   board test (step 2) needs the SerDes bring-up of 3.iclink-sv
//   (iclink_serdes_gm: PLL, resets, comma alignment) and its pins.
//==========================================================================

module tct_top #(
    parameter int WIDTH     = 64,    // CC_SERDES data path: 64, 32 or 16 bits
    parameter int LINE_RATE = 5000,  // Mb/s: 2500 or 5000
    parameter int LEVELS    = 0      // logic levels between rx_ser and rx_lvl
) (
    input  logic btn_n,  // EVB FPGA_BUT, low when pressed: inject errors
    output logic led     // EVB FPGA_LED: a PRBS error seen
);

  // TX/RX_DATAPATH_SEL (DS1001 2.5): 00 16 bit, 01 32 bit, 1X 64 bit
  localparam logic [1:0] DATAPATH_SEL = (WIDTH == 64) ? 2'b11 : (WIDTH == 32) ? 2'b01 : 2'b00;
  // DS1001 eq. 2.3, 2.6, 2.8: M4 = TX_DATAPATH_SEL[1] + 1, M1 = fBRC / (M4 fDPC):
  // 20 for 64 and 32 bits, 10 for 16 bits; PLL_FCNTRL 58 and 26 (Table 2.17)
  localparam logic [5:0] PLL_FCNTRL = (WIDTH == 16) ? 6'd26 : 6'd58;
  // DS1001 eq. 2.4: fBRC = 100 MHz x N1 N2 N3 / M3 (N1 1, N2 5, N3 5: PLL_MAIN_DIVSEL
  // 27); M3 1: 2.5 GHz, 5 Gb/s; M3 2: 1.25 GHz, 2.5 Gb/s. PLL_OUT_DIVSEL: M3 1 00, 2 01
  localparam logic [1:0] PLL_OUT_DIVSEL = (LINE_RATE == 5000) ? 2'b00 : 2'b01;

  if (!(WIDTH inside {16, 32, 64}) || !(LINE_RATE inside {2500, 5000})) begin : g_bad
    $error("tct_top: WIDTH %0d, LINE_RATE %0d: use 64, 32 or 16 bits, 2500 or 5000 Mb/s", WIDTH,
           LINE_RATE);
  end

  // ---- Clock and reset ------------------------------------------------------------------
  logic clk_core;  // PLL_CLK_O, by this name in clocks.py
  logic usr_rstn;
  logic rst_meta;
  logic rst_n;

  CC_USR_RSTN u_usr_rstn (.USR_RSTN (usr_rstn));

  always_ff @(posedge clk_core or negedge usr_rstn) begin
    if (!usr_rstn) begin
      rst_meta <= 1'b0;
      rst_n    <= 1'b0;
    end
    else begin
      rst_meta <= 1'b1;
      rst_n    <= rst_meta;
    end
  end

  // ---- TX: a WIDTH-bit LFSR, one bit a clock --------------------------------------------
  // x^64 + x^63 + x^61 + x^60 + 1, x^32 + x^22 + x^2 + x + 1, x^16 + x^15 + x^13 + x^4 + 1
  function automatic logic fb(input logic [WIDTH-1:0] p);
    if (WIDTH == 64) begin
      return p[63] ^ p[62] ^ p[60] ^ p[59];
    end
    else if (WIDTH == 32) begin
      return p[31] ^ p[21] ^ p[1] ^ p[0];
    end
    else begin
      return p[15] ^ p[14] ^ p[12] ^ p[3];
    end
  endfunction

  logic [WIDTH-1:0] prbs;
  logic [WIDTH-1:0] tx_ser;  // at the TX_DATA_I port
  logic [   63:0] tx_data;

  always_ff @(posedge clk_core or negedge rst_n) begin
    if (!rst_n) begin
      prbs   <= '1;
      tx_ser <= '0;
    end
    else begin
      prbs   <= {prbs[WIDTH-2:0], fb(prbs)};
      tx_ser <= prbs;
    end
  end

  assign tx_data = 64'(tx_ser);

  // ---- RX: rx_ser, LEVELS levels, rx_lvl ---------------------------------------------------
  logic [   63:0] rx_data;
  logic [WIDTH-1:0] rx_ser;  // at the RX_DATA_O port
  logic [WIDTH-1:0] rx_lvl;
  logic             inj;  // the button: errors while pressed
  logic             inj_meta;

  always_ff @(posedge clk_core or negedge rst_n) begin
    if (!rst_n) begin
      rx_ser   <= '0;
      inj_meta <= 1'b0;
      inj      <= 1'b0;
    end
    else begin
      rx_ser   <= rx_data[WIDTH-1:0];
      inj_meta <= ~btn_n;
      inj      <= inj_meta;
    end
  end

  (* keep *) logic [WIDTH-1:0] lvl[LEVELS+1];

  assign lvl[0] = rx_ser;
  for (genvar l = 1; l <= LEVELS; l++) begin : g_lvl
    for (genvar i = 0; i < WIDTH; i++) begin : g_bit
      assign lvl[l][i] = lvl[l-1][i] ^ (inj & lvl[l-1][(i+1)%WIDTH] & lvl[l-1][(i+2)%WIDTH]);
    end
  end

  always_ff @(posedge clk_core or negedge rst_n) begin
    if (!rst_n) begin
      rx_lvl <= '0;
    end
    else begin
      rx_lvl <= lvl[LEVELS];
    end
  end

  // ---- The PRBS check: one level per register stage ----------------------------------------
  localparam int N1 = WIDTH / 4;
  localparam int N2 = (N1 + 3) / 4;
  localparam int N3 = (N2 + 3) / 4;

  logic [WIDTH-1:0] rx_prev;
  logic             fb_prev;
  logic [WIDTH-1:0] miss;
  logic [ 4*N2-1:0] or1;
  logic [ 4*N3-1:0] or2;
  logic [   N3-1:0] or3;
  logic             err;

  always_ff @(posedge clk_core or negedge rst_n) begin
    if (!rst_n) begin
      rx_prev <= '0;
      fb_prev <= 1'b0;
      miss    <= '0;
      or1     <= '0;
      or2     <= '0;
      or3     <= '0;
      err     <= 1'b0;
    end
    else begin
      rx_prev <= rx_lvl;
      fb_prev <= fb(rx_lvl);
      miss    <= rx_lvl ^ {rx_prev[WIDTH-2:0], fb_prev};
      for (int j = 0; j < N1; j++) begin
        or1[j] <= |miss[4*j+:4];
      end
      for (int j = 0; j < N2; j++) begin
        or2[j] <= |or1[4*j+:4];
      end
      for (int j = 0; j < N3; j++) begin
        or3[j] <= |or2[4*j+:4];
      end
      err <= err | (|or3);
    end
  end

  assign led = err;

  // ---- CC_SERDES ----------------------------------------------------------------------------
  logic        NC_clk_core_rx_o;
  logic [ 6:0] NC_scan_out_o;
  logic        NC_reset_core_pll_n_o;
  logic        NC_refclk_sel_o;
  logic        NC_refclk_rterm_o;
  logic [15:0] NC_regfile_do_o;
  logic        NC_regfile_rdy_o;
  logic        NC_tx_buf_err_o;
  logic        NC_tx_resetdone_o;
  logic        NC_rx_detect_done_o;
  logic        NC_rx_present_o;
  logic        NC_term_serio_o;
  logic        NC_rx_prbs_err_o;
  logic [ 7:0] NC_rx_char_is_k_o;
  logic [ 7:0] NC_rx_char_is_comma_o;
  logic [ 7:0] NC_rx_not_in_table_o;
  logic [ 7:0] NC_rx_disp_err_o;
  logic        NC_rx_buf_err_o;
  logic        NC_rx_byte_is_aligned_o;
  logic        NC_rx_byte_realign_o;
  logic        NC_rx_resetdone_o;
  logic        NC_rx_ei_en_o;
  logic        NC_ser;

  ccfpga_serdes #(
      .SERDES_ENABLE     (1'b1),
      .PLL_EN_ADPLL_CTRL (1'b1),
      .PLL_CONFIG_SEL    (1'b1),
      .PLL_REF_SEL       (1'b1),
      .PLL_FCNTRL        (PLL_FCNTRL),
      .PLL_MAIN_DIVSEL   (6'd27),
      .PLL_OUT_DIVSEL    (PLL_OUT_DIVSEL),
      .RX_DATAPATH_SEL   (DATAPATH_SEL),
      .TX_DATAPATH_SEL   (DATAPATH_SEL)
  ) u_serdes (
      .clk_ref_i            (1'b0),
      .clk_reg_i            (1'b0),
      .clk_cfg_i            (1'b0),
      .clk_core_tx_i        (clk_core),
      .clk_core_rx_i        (clk_core),
      .clk_core_rx_o        (NC_clk_core_rx_o),
      .reset_n_i            (usr_rstn),
      .reset_reg_n_i        (usr_rstn),
      .reset_core_tx_n_i    (usr_rstn),
      .reset_core_rx_n_i    (usr_rstn),
      .testmode_i           (1'b0),
      .scan_enable_i        (1'b0),
      .scan_in_i            (7'h0),
      .scan_out_o           (NC_scan_out_o),
      .loopback_i           (3'b000),
      .pll_reset_i          (1'b0),
      .clk_core_pll_o       (clk_core),
      .reset_core_pll_n_o   (NC_reset_core_pll_n_o),
      .refclk_sel_o         (NC_refclk_sel_o),
      .refclk_rterm_o       (NC_refclk_rterm_o),
      .RX_SERIO_P_B         (1'b0),
      .RX_SERIO_N_B         (1'b0),
      .TX_SERIO_P_B         (NC_ser),
      .TX_SERIO_N_B         (),
      .regfile_we_i         (1'b0),
      .regfile_en_i         (1'b0),
      .regfile_addr_i       (8'h0),
      .regfile_mask_i       (16'h0),
      .regfile_di_i         (16'h0),
      .regfile_do_o         (NC_regfile_do_o),
      .regfile_rdy_o        (NC_regfile_rdy_o),
      .cfg_en_i             (1'b0),
      .reset_cfg_i          (1'b0),
      .cfgfile_di_i         (16'h0),
      .cfgfile_valid_i      (1'b0),
      .cfgfile_addr_i       (8'h0),
      .tx_reset_i           (1'b0),
      .tx_pcs_reset_i       (1'b0),
      .tx_pma_reset_i       (1'b0),
      .tx_elec_idle_i       (1'b0),
      .tx_detect_rx_i       (1'b0),
      .tx_prbs_sel_i        (3'b000),
      .tx_prbs_force_err_i  (1'b0),
      .tx_powerdown_n_i     (1'b1),
      .tx_data_i            (tx_data),
      .tx_char_is_k_i       (8'h0),
      .tx_polarity_i        (1'b0),
      .tx_8b10b_en_i        (1'b1),
      .tx_8b10b_bypass_i    (8'h0),
      .tx_char_dispmode_i   (8'h0),
      .tx_char_dispval_i    (8'h0),
      .tx_buf_err_o         (NC_tx_buf_err_o),
      .tx_resetdone_o       (NC_tx_resetdone_o),
      .rx_detect_done_o     (NC_rx_detect_done_o),
      .rx_present_o         (NC_rx_present_o),
      .TERM_SERIO_O         (NC_term_serio_o),
      .rx_reset_i           (1'b0),
      .rx_pma_reset_i       (1'b0),
      .rx_eqa_reset_i       (1'b0),
      .rx_cdr_reset_i       (1'b0),
      .rx_pcs_reset_i       (1'b0),
      .rx_buf_reset_i       (1'b0),
      .rx_prbs_sel_i        (3'b000),
      .rx_prbs_cnt_reset_i  (1'b0),
      .rx_powerdown_n_i     (1'b1),
      .rx_en_ei_detector_i  (1'b0),
      .rx_comma_detect_en_i (1'b1),
      .rx_slide_i           (1'b0),
      .rx_polarity_i        (1'b0),
      .rx_8b10b_en_i        (1'b1),
      .rx_8b10b_bypass_i    (8'h0),
      .rx_mcomma_align_i    (1'b1),
      .rx_pcomma_align_i    (1'b1),
      .rx_prbs_err_o        (NC_rx_prbs_err_o),
      .rx_data_o            (rx_data),
      .rx_char_is_k_o       (NC_rx_char_is_k_o),
      .rx_char_is_comma_o   (NC_rx_char_is_comma_o),
      .rx_not_in_table_o    (NC_rx_not_in_table_o),
      .rx_disp_err_o        (NC_rx_disp_err_o),
      .rx_buf_err_o         (NC_rx_buf_err_o),
      .rx_byte_is_aligned_o (NC_rx_byte_is_aligned_o),
      .rx_byte_realign_o    (NC_rx_byte_realign_o),
      .rx_resetdone_o       (NC_rx_resetdone_o),
      .rx_ei_en_o           (NC_rx_ei_en_o)
  );

endmodule : tct_top

// -----------------------------------------------------------------------------
// Project:     openCologne
// Description: NLnet-sponsored open-source design ware for GateMate
// -----------------------------------------------------------------------------
