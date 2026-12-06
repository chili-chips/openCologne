// SPDX-FileCopyrightText: 2026 Chili.CHIPS
//
// SPDX-License-Identifier: BSD-3-Clause

//==========================================================================
// openCologne * NLnet-sponsored open-source design ware for GateMate
//--------------------------------------------------------------------------
// Description: GateMate SerDes PHY of the IC Link, LiteICLink's SerDes PHY
// interface on CC_SERDES: a data stream of 8 bytes + 8 K flags per clock
// each way, PRBS7/15/31 instead of the data, ready flags, comma alignment.
//
//   TX: data -> PRBS TX -> CC_SERDES, which encodes 8b/10b: bytes on
//       TX_DATA_I, K flags on TX_CHAR_IS_K_I, running disparity its own
//       (TX_CHAR_DISPMODE_I = 0). LiteICLink encodes in the fabric; the line
//       is the same 8b/10b either way, and no 8-word disparity chain is left
//       in the fabric.
//   RX: CC_SERDES comma alignment and 8b/10b decoder -> data + K + invalid
//       -> lane aligner -> PRBS checker (fabric, iclink_prbs_rx). CC_SERDES
//       aligns the comma to 32 bits only (RX_ALIGN_COMMA_WORD = 1X): it
//       lands in lane 0 or lane 4, by the phase of its word counter, which
//       no one controls (DS1001 Figure 2.41). The lane aligner moves a
//       lane-4 comma to lane 0, with the next word's lanes 0 to 3. The
//       lane is taken from each comma while rx_align, from the word after
//       it (a flop: the compare does not reach the 64-bit mux at 62.5
//       MHz). A change of lane repeats half a word (to lane 4) or drops
//       half a word (to lane 0): only commas should be on the line then.
//   PRBS: over the 64 payload bits, sent as D characters through 8b/10b,
//       not raw on the line as in LiteICLink; the RX checks the decoded
//       bytes. Send commas first (rx_align), then switch to PRBS.
//
//   rx_align policy: high while the far side sends comma words, low before
//   data or PRBS. While it is high, CC_SERDES realigns on any comma off the
//   word boundary (DS1001 Table 2.50), and a line error can make one: the
//   link would slip. So: raise it at bring-up, drop it once rx_aligned and
//   a few commas have passed, raise it again to realign. The board top
//   raises it again when rx_ready drops (top.sv: ALIGN_COMMAS_LOG2).
//
//   Flops at the CC_SERDES boundary, no logic in between:
//     TX: one flop stage (tx_ser), then a falling-edge copy (tx_ser_n) drives
//         every TX datapath input of CC_SERDES. nextpnr does not time the
//         CC_SERDES ports, so the data changes half a clock before the
//         SerDes samples it, wherever the flops are placed (TX_NEG, found by
//         Goran Mahovlic; openCologne-PCIE#35). Same latency: the SerDes
//         samples what tx_ser holds;
//         the controls (resets, comma align, regfile) come from flops too;
//     RX: one flop stage (rx_ser) takes every RX datapath and status output
//         first; TX_RESET_DONE_O goes into a synchronizer flop.
//   Latency, TX data in to RX data out: 1 (tx_ser) + CC_SERDES + 1 (rx_ser)
//   + 1 (rx, the lane aligner) clocks. A lane-4 comma comes in half a word
//   early and out a clock later: the same latency.
//
//   LINE_RATE (Mb/s): 1250, 2500 or 5000, the PLL setting; the core clock
//   runs at LINE_RATE / 80.
//
//   Clocks: one core clock, clk_core = PLL_CLK_O (line rate / 80, 31.25 MHz
//   at 2.5 Gb/s), for TX and RX: RX_CLK_I takes it, and the CC_SERDES RX
//   buffer moves RX from the recovered clock (RX_CLK_O, unused) onto it.
//   Between two boards the buffer takes up the ppm by clock correction,
//   on here (iclink_phy_pkg: PHY_CLKCOR_*): the far side must send the
//   clock-correction word in bursts, as iclink_serwb_pump does. rx_buf_err
//   flags a buffer over- or underflow. clk_reg (the board clock) runs the
//   bring-up: four regfile writes (iclink_phy_pkg::cfg_seq()), then TX and
//   RX out of reset. As DS1001 2.5.7 asks, each write holds its request 4
//   clocks, then waits for REGFILE_RDY_O, at least 16 clocks from one
//   write to the next; a write with no REGFILE_RDY_O in 64 clocks is given
//   up (the SerDes then stays down: tx_ready, rx_ready low). After an SPI
//   (flash) configuration the chip ignores fabric regfile accesses until
//   CC_CFG_CTRL turns them on (DS1001 2.5.7): not done here yet.
//
//   The SerDes is one ccfpga_serdes instance: CC_SERDES behind the BFM's
//   ports on the chip (ccfpga_serdes.SYNTH.sv), the BFM in simulation
//   (ccfpga_serdes.BFM.sv). On the chip CC_SERDES has its own serial pins
//   and reference clock, so clk_ref and ser_* go unused there.
//==========================================================================

module iclink_serdes_gm
  import iclink_pkg::*;
  import iclink_phy_pkg::*;
#(
    parameter int LINE_RATE = 2500
) (
    // the BFM's reference and serial pins; ccfpga_serdes.SYNTH.sv does not
    // use them: CC_SERDES has its own
    input  logic                       clk_ref,        // SerDes reference, 100 MHz
    input  logic                       ser_rxp,
    input  logic                       ser_rxn,
    output logic                       ser_txp,
    output logic                       ser_txn,

    input  logic                       clk_reg,        // bring-up clock, the board clock
    input  logic                       arst_n,         // reset, released on clk_reg
    input  phy_ctrl_t                  ctrl,           // any clock

    output logic                       clk_core,       // PLL_CLK_O: TX, RX and the logic on both
    output logic                       tx_ready,       // on clk_core: TX out of reset
    input  phy_word_t                  tx,             // on clk_core, taken every clock

    output logic                       rx_ready,       // on clk_core: RX out of reset, CDR locked
    output logic                       rx_aligned,     // on clk_core: comma alignment acquired
    output phy_word_t                  rx,             // on clk_core, every clock
    output logic      [PHY_NWORDS-1:0] rx_invalid,     // on clk_core: bad code or disparity
    output logic                       rx_buf_err,     // on clk_core: RX buffer over/underflow
    output logic      [          31:0] rx_prbs_errors  // on clk_core: clocks with a PRBS error
);

  //-----------------------------------------------------------------------
  // Bring-up on clk_reg: the regfile writes, then TX and RX out of reset
  //-----------------------------------------------------------------------
  localparam cfg_seq_t CFG_SEQ = cfg_seq(LINE_RATE);

  if (!(LINE_RATE inside {1250, 2500, 5000})) begin : g_bad_rate
    $error("iclink_serdes_gm: LINE_RATE %0d: use 1250, 2500 or 5000", LINE_RATE);
  end : g_bad_rate

  typedef enum logic [2:0] {
    CFG_IDLE,
    CFG_WRITE,
    CFG_WAIT,
    CFG_NEXT,
    CFG_DONE
  } cfg_state_t;

  cfg_state_t                  cfg_state;
  logic       [ CFG_IDX_W-1:0] cfg_idx;
  logic       [CFG_WAIT_W-1:0] cfg_wait;
  logic                        reg_en;  // regfile write request, held 4 clocks
  cfg_write_t                  reg_wr;
  logic                        reg_rdy;  // REGFILE_RDY_O, read only by reg_rdy_q
  logic                        reg_rdy_q;  // ... registered first
  logic                        reg_ack;  // this write has its REGFILE_RDY_O
  logic                        pll_reset;  // PLL in reset until the board clock runs
  logic                        serdes_reset;  // TX and RX in reset until the bring-up is done

  always_ff @(posedge clk_reg or negedge arst_n) begin
    if (!arst_n) begin
      cfg_state    <= CFG_IDLE;
      cfg_idx      <= '0;
      cfg_wait     <= '0;
      reg_en       <= 1'b0;
      reg_wr       <= '0;
      reg_rdy_q    <= 1'b0;
      reg_ack      <= 1'b0;
      pll_reset    <= 1'b1;
      serdes_reset <= 1'b1;
    end
    else begin
      reg_en    <= 1'b0;
      reg_rdy_q <= reg_rdy;
      pll_reset <= 1'b0;

      unique case (cfg_state)
        CFG_IDLE: begin  // cfg_wait wraps to 0: the clocks of the first write
          cfg_wait <= cfg_wait + 1'b1;
          if (cfg_wait == '1) begin
            cfg_state <= CFG_WRITE;
          end
        end

        CFG_WRITE: begin  // the request, held 4 clocks (cfg_wait 0 to 3)
          reg_en   <= 1'b1;
          reg_wr   <= CFG_SEQ[cfg_idx];
          cfg_wait <= cfg_wait + 1'b1;
          if (reg_rdy_q) begin
            reg_ack <= 1'b1;
          end
          if (cfg_wait == CFG_WAIT_W'(3)) begin
            cfg_state <= CFG_WAIT;
          end
        end

        CFG_WAIT: begin  // REGFILE_RDY_O, and 16 clocks from the request on
          cfg_wait <= cfg_wait + 1'b1;
          if (reg_rdy_q) begin
            reg_ack <= 1'b1;
          end
          if ((reg_ack && (cfg_wait >= CFG_WAIT_W'(16))) || (cfg_wait == '1)) begin
            cfg_state <= CFG_NEXT;  // acknowledged, or given up
          end
        end

        CFG_NEXT: begin
          cfg_wait <= '0;
          reg_ack  <= 1'b0;
          if (cfg_idx == CFG_IDX_W'(CFG_WRITES - 1)) begin
            cfg_state <= CFG_DONE;
          end
          else begin
            cfg_idx   <= cfg_idx + 1'b1;
            cfg_state <= CFG_WRITE;
          end
        end

        CFG_DONE: begin
          serdes_reset <= 1'b0;
        end
        default: begin  // values 5 .. 7 are no state: never
        end
      endcase
    end
  end

  //-----------------------------------------------------------------------
  // TX: PRBS or data -> tx_ser flops -> CC_SERDES, which encodes 8b/10b
  //-----------------------------------------------------------------------
  logic tx_ready_meta;
  // ctrl.tx_prbs, synchronized (ctrl is on any clock): PRBS TX's select
  // takes it as is, and it synchronizes its pass/PRBS choice once more, as
  // LiteX's PRBSTX does
  prbs_cfg_t tx_prbs_meta, tx_prbs;
  prbs_cfg_t tx_prbs_on;  // PRBS TX's own choice, the same clock as its data: the K mask
  logic [PHY_DW-1:0] tx_payload;
  logic tx_resetdone;  // CC_SERDES output, read only by the sync below
  phy_word_t tx_ser;  // the TX datapath into CC_SERDES ...
  phy_word_t tx_ser_n;  // ... from these falling-edge flops (TX_NEG)

  always_ff @(posedge clk_core or negedge arst_n) begin
    if (!arst_n) begin
      tx_ready_meta <= 1'b0;
      tx_ready      <= 1'b0;
      tx_prbs_meta  <= PRBS_OFF;
      tx_prbs       <= PRBS_OFF;
    end
    else begin
      tx_ready_meta <= tx_resetdone;
      tx_ready      <= tx_ready_meta;
      tx_prbs_meta  <= ctrl.tx_prbs;
      tx_prbs       <= tx_prbs_meta;
    end
  end

  iclink_prbs_tx #(
      .WIDTH (PHY_DW)
  ) u_prbs_tx (
      .clk      (clk_core),
      .arst_n   (tx_ready),
      .config_i (tx_prbs),
      .i        (tx.d),
      .o        (tx_payload),
      .config_o (tx_prbs_on)
  );

  // CC_SERDES encodes: bytes and K flags go straight to it
  always_ff @(posedge clk_core or negedge arst_n) begin
    if (!arst_n) begin
      tx_ser <= '0;
    end
    else begin
      tx_ser.d <= tx_payload;
      tx_ser.k <= (tx_prbs_on == PRBS_OFF) ? tx.k : '0;  // PRBS bytes are D characters
    end
  end

  // TX_NEG: half a clock before the SerDes samples, on its untimed ports
  always_ff @(negedge clk_core or negedge arst_n) begin
    if (!arst_n) begin
      tx_ser_n <= '0;
    end
    else begin
      tx_ser_n <= tx_ser;
    end
  end

  //-----------------------------------------------------------------------
  // RX: CC_SERDES -> rx_ser flops -> data, K, invalid; PRBS check
  //-----------------------------------------------------------------------
  // the RX datapath out of CC_SERDES, read only by the rx_ser flops
  typedef struct packed {
    byte_t [PHY_NWORDS-1:0] d;             // [90:27]
    logic [PHY_NWORDS-1:0]  k;             // [26:19]
    logic [PHY_NWORDS-1:0]  not_in_table;  // [18:11]
    logic [PHY_NWORDS-1:0]  disp_err;      // [10:3]
    logic                   aligned;       // [2]
    logic                   buf_err;       // [1]
    logic                   resetdone;     // [0]
  } rx_ser_t;
  rx_ser_t                  rx_hm;  // hard-macro outputs
  rx_ser_t                  rx_ser;  // the same, registered first
  logic    [PHY_NWORDS-1:0] NC_rx_comma;  // RX_CHAR_IS_COMMA_O: K tells the same

  logic                     rx_ready_meta;
  logic rx_pause_meta, rx_pause;
  logic rx_align_meta, rx_align;  // into CC_SERDES, from a flop

  always_ff @(posedge clk_core or negedge arst_n) begin
    if (!arst_n) begin
      rx_ser        <= '0;
      rx_ready_meta <= 1'b0;
      rx_ready      <= 1'b0;
      rx_aligned    <= 1'b0;
      rx_buf_err    <= 1'b0;
      rx_pause_meta <= 1'b0;
      rx_pause      <= 1'b0;
      rx_align_meta <= 1'b0;
      rx_align      <= 1'b0;
    end
    else begin
      rx_ser        <= rx_hm;
      rx_ready_meta <= rx_ser.resetdone;
      rx_ready      <= rx_ready_meta;
      rx_aligned    <= rx_ser.aligned;
      rx_buf_err    <= rx_ser.buf_err;
      rx_pause_meta <= ctrl.rx_prbs_pause;
      rx_pause      <= rx_pause_meta;
      rx_align_meta <= ctrl.rx_align;
      rx_align      <= rx_align_meta;
    end
  end

  // lane aligner: a comma in lane 4 moves to lane 0; lanes 4 to 7 of the
  // last word, then lanes 0 to 3 of this one. RX_ALIGN_COMMA_WORD = 1X
  // steps 32 bits, so two lane positions: 64 bits only
  localparam int HALF = PHY_NWORDS / 2;

  if (PHY_NWORDS != 8) begin : g_nwords
    $error("iclink_serdes_gm: the lane aligner needs PHY_NWORDS = 8");
  end : g_nwords

  byte_t [HALF-1:0] last_d;  // lanes 4 to 7 of the last word
  logic [HALF-1:0] last_k, last_bad;
  logic rx_lane4;  // the comma is in lane 4
  logic comma_at0, comma_at4;

  always_comb begin
    comma_at0 = rx_ser.k[0] & (rx_ser.d[0] == PHY_COMMA);
    comma_at4 = rx_ser.k[HALF] & (rx_ser.d[HALF] == PHY_COMMA);
  end

  always_ff @(posedge clk_core or negedge rx_ready) begin
    if (!rx_ready) begin
      rx         <= '0;
      rx_invalid <= '0;
      last_d     <= '0;
      last_k     <= '0;
      last_bad   <= '0;
      rx_lane4   <= 1'b0;
    end
    else begin
      last_d   <= rx_ser.d[PHY_NWORDS-1:HALF];
      last_k   <= rx_ser.k[PHY_NWORDS-1:HALF];
      last_bad <= rx_ser.not_in_table[PHY_NWORDS-1:HALF] | rx_ser.disp_err[PHY_NWORDS-1:HALF];
      if (rx_align && (comma_at0 || comma_at4)) begin
        rx_lane4 <= comma_at4 & ~comma_at0;
      end
      if (rx_lane4) begin
        rx.d       <= {rx_ser.d[HALF-1:0], last_d};
        rx.k       <= {rx_ser.k[HALF-1:0], last_k};
        rx_invalid <= {rx_ser.not_in_table[HALF-1:0] | rx_ser.disp_err[HALF-1:0], last_bad};
      end
      else begin
        rx.d       <= rx_ser.d;
        rx.k       <= rx_ser.k;
        rx_invalid <= rx_ser.not_in_table | rx_ser.disp_err;
      end
    end
  end

  iclink_prbs_rx #(
      .WIDTH     (PHY_DW),
      .PIPE_IDLE (1'b1)     // the 64-bit idle compare, a clock of its own
  ) u_prbs_rx (
      .clk      (clk_core),
      .arst_n   (rx_ready),
      .config_i (ctrl.rx_prbs),
      .pause    (rx_pause),
      .i        (rx.d),
      .errors   (rx_prbs_errors)
  );

  //-----------------------------------------------------------------------
  // The SerDes
  //-----------------------------------------------------------------------
  // ccfpga_serdes: CC_SERDES on the chip (ccfpga_serdes.SYNTH.sv), the BFM
  // in simulation (ccfpga_serdes.BFM.sv); the file list picks one. The
  // bring-up above writes the regfile, the SerDes enable included.
  logic        reset_core_pll_n;

  // the BFM's outputs that are not needed
  logic        NC_clk_core_rx_o;  // the recovered clock: the RX buffer crosses it
  logic [ 6:0] NC_scan_out_o;
  logic        NC_refclk_sel_o;
  logic        NC_refclk_rterm_o;
  logic [15:0] NC_regfile_do_o;
  logic        NC_tx_buf_err_o;
  logic        NC_rx_detect_done_o;
  logic        NC_rx_present_o;
  logic        NC_term_serio_o;
  logic        NC_rx_prbs_err_o;
  logic        NC_rx_byte_realign_o;
  logic        NC_rx_ei_en_o;

  ccfpga_serdes #(
      .SERDES_ENABLE     (1),
      .SERDES_AUTO_INIT  (0),                   // the bring-up above sets the PLL up
      .ALIGN_COMMA_WORD  (2'b11),               // the comma in lane 0 or 4: the lane aligner
      .RX_CLKCOR_USE     (1),                   // two boards: the ppm between them
      .RX_CLKCOR_MIN_LAT (PHY_CLKCOR_MIN_LAT),
      .RX_CLKCOR_MAX_LAT (PHY_CLKCOR_MAX_LAT),
      .RX_CLKCOR_SEQ_1_0 (PHY_CLKCOR_SEQ),
      .RX_CLKCOR_SEQ_1_1 (PHY_CLKCOR_SEQ),
      .RX_CLKCOR_SEQ_1_2 (PHY_CLKCOR_SEQ),
      .RX_CLKCOR_SEQ_1_3 (PHY_CLKCOR_SEQ)
  ) u_serdes (
      .clk_ref_i            (clk_ref),
      .clk_reg_i            (clk_reg),
      .clk_cfg_i            (clk_reg),
      .clk_core_tx_i        (clk_core),
      .clk_core_rx_i        (clk_core),
      .clk_core_rx_o        (NC_clk_core_rx_o),
      .reset_n_i            (arst_n),
      .reset_reg_n_i        (arst_n),
      .reset_core_tx_n_i    (reset_core_pll_n),
      .reset_core_rx_n_i    (reset_core_pll_n),
      .testmode_i           (1'b0),
      .scan_enable_i        (1'b0),
      .scan_in_i            (7'h0),
      .scan_out_o           (NC_scan_out_o),
      .loopback_i           (3'b000),
      .pll_reset_i          (pll_reset),
      .clk_core_pll_o       (clk_core),
      .reset_core_pll_n_o   (reset_core_pll_n),
      .refclk_sel_o         (NC_refclk_sel_o),
      .refclk_rterm_o       (NC_refclk_rterm_o),
      .RX_SERIO_P_B         (ser_rxp),
      .RX_SERIO_N_B         (ser_rxn),
      .TX_SERIO_P_B         (ser_txp),
      .TX_SERIO_N_B         (ser_txn),
      .regfile_we_i         (reg_en),
      .regfile_en_i         (reg_en),
      .regfile_addr_i       (reg_wr.addr),
      .regfile_mask_i       (16'hFFFF),
      .regfile_di_i         (reg_wr.data),
      .regfile_do_o         (NC_regfile_do_o),
      .regfile_rdy_o        (reg_rdy),
      .cfg_en_i             (1'b0),                  // the regfile does it all
      .reset_cfg_i          (1'b0),
      .cfgfile_di_i         (16'h0),
      .cfgfile_valid_i      (1'b0),
      .cfgfile_addr_i       (8'h0),
      .tx_reset_i           (serdes_reset),
      .tx_pcs_reset_i       (1'b0),
      .tx_pma_reset_i       (1'b0),
      .tx_elec_idle_i       (1'b0),
      .tx_detect_rx_i       (1'b0),
      .tx_prbs_sel_i        (3'b000),
      .tx_prbs_force_err_i  (1'b0),
      .tx_powerdown_n_i     (1'b1),
      .tx_data_i            (tx_ser_n.d),            // TX_NEG (openCologne-PCIE#35)
      .tx_char_is_k_i       (tx_ser_n.k),            // TX_NEG (openCologne-PCIE#35)
      .tx_polarity_i        (1'b0),
      .tx_8b10b_en_i        (1'b1),
      .tx_8b10b_bypass_i    ('0),
      .tx_char_dispmode_i   ('0),
      .tx_char_dispval_i    ('0),
      .tx_buf_err_o         (NC_tx_buf_err_o),
      .tx_resetdone_o       (tx_resetdone),
      .rx_detect_done_o     (NC_rx_detect_done_o),
      .rx_present_o         (NC_rx_present_o),
      .TERM_SERIO_O         (NC_term_serio_o),
      .rx_reset_i           (serdes_reset),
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
      .rx_8b10b_bypass_i    ('0),
      .rx_mcomma_align_i    (rx_align),
      .rx_pcomma_align_i    (rx_align),
      .rx_prbs_err_o        (NC_rx_prbs_err_o),
      .rx_data_o            (rx_hm.d),
      .rx_char_is_k_o       (rx_hm.k),
      .rx_char_is_comma_o   (NC_rx_comma),
      .rx_not_in_table_o    (rx_hm.not_in_table),
      .rx_disp_err_o        (rx_hm.disp_err),
      .rx_buf_err_o         (rx_hm.buf_err),
      .rx_byte_is_aligned_o (rx_hm.aligned),
      .rx_byte_realign_o    (NC_rx_byte_realign_o),
      .rx_resetdone_o       (rx_hm.resetdone),
      .rx_ei_en_o           (NC_rx_ei_en_o)
  );

endmodule : iclink_serdes_gm

// -----------------------------------------------------------------------------
// Project:     openCologne
// Description: NLnet-sponsored open-source design ware for GateMate
// -----------------------------------------------------------------------------
