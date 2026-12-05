# CC_SERDES fabric side: how fast, how deep

How fast can logic run on the CC_SERDES core clock of the CCGM1A1, at 62.5 and 125 MHz, and how many logic levels fit between two registers? Step 1 of [#19](https://github.com/chili-chips/openCologne/issues/19): nextpnr only, no board yet. The aim: a thin front end that trains a PCIe link to Gen2 (5 GT/s) while the rest stays at Gen1 width. Related: [#4](https://github.com/chili-chips/openCologne/issues/4), the IC Link's 5 Gb/s pump at 62.5 MHz.

## The design

[`tct_top.sv`](tct_top.sv): one CC_SERDES ([`ccfpga_serdes.SYNTH.sv`](../1.openSERDES_BFM/1.gatemate/1.model/ccfpga_serdes.SYNTH.sv)), its core clock (`PLL_CLK_O`) on all the logic:

```
PRBS (WIDTH-bit LFSR) -> tx_ser ------------------> TX_DATA_I
RX_DATA_O -> rx_ser -> LEVELS logic levels -> rx_lvl -> PRBS check -> led
```

- `tx_ser`, `rx_ser`: registers right at the CC_SERDES ports.
- `LEVELS`: one logic cell per bit per level, `y[i] = x[i] ^ (inj & x[i+1] & x[i+2])`, each level's output kept, so synthesis cannot merge them. The critical path then has exactly `LEVELS` cells (checked in the nextpnr report for 4 levels).
- `inj`: the board button. Released, every level passes its input on; pressed, errors.
- The PRBS check ORs the mismatches in registered stages of one level each: it is never the critical path.

| Parameter | Values | Core clock = line rate / (WIDTH × 10/8) |
|---|---|---|
| `WIDTH`, `LINE_RATE` | 64 at 5000 Mb/s, 32 at 2500 | 62.5 MHz |
| | 32 at 5000, 16 at 2500 | 125 MHz |
| `LEVELS` | 0 to 12 | |

The PLL settings follow DS1001 2.5 (eq. 2.3 to 2.8), cited in `tct_top.sv`.

## Run

```
bash run-sweep.sh        # 4 cases x 7 LEVELS x 3 seeds, a few minutes
```

Yosys `synth_gatemate`, then nextpnr-himbaechel (`--placer static --router router2`), the core clock by name in an `.sdc`. Builds go to `~/.cache/oc-tct/build`, outside the repo. Options: the header of [`run-sweep.sh`](run-sweep.sh).

## Results

2026-12-05: Yosys 0.71+134, nextpnr 0.11.1-144 (2b23279), CCGM1A1, 3 seeds. Fmax of the core clock, in MHz: mean (lowest seed).

| LEVELS | 64-bit | 32-bit | 16-bit |
|---|---|---|---|
| 0 | 136 (119) | 178 (152) | 226 (220) |
| 1 | 149 (142) | 166 (141) | 178 (157) |
| 2 | 127 (110) | 145 (134) | 158 (143) |
| 4 | 81 (76) | 91 (84) | 108 (103) |
| 6 | 64 (58) | 70 (68) | 70 (69) |
| 8 | 52 (50) | 55 (54) | 55 (55) |
| 12 | 36 (34) | 37 (36) | 37 (37) |

The 32-bit netlists at 2.5 and 5 Gb/s differ only in the PLL setting, so their numbers are the same.

**Logic levels that meet the clock on every seed:**

| Core clock | Widths | Levels |
|---|---|---|
| 62.5 MHz | 64, 32 | **4** (6: 2 of 3 seeds at 64 bits, 3 of 3 at 32) |
| 125 MHz | 32, 16 | **2** (4 fails on every seed) |

Each level costs about 2 ns: 0.55 ns in the cell, the rest routing.

**So:** a thin front end can run at 62.5 MHz with up to 4 logic levels per stage. At 125 MHz, 2 levels: registers and a mux, little more. These numbers come from a nearly empty chip (under 3% of the CPEs); in a full design the routes grow longer, so leave margin.

## Caveat: the ports are not timed

nextpnr does not time the CC_SERDES ports at all ([openCologne-PCIE#35](https://github.com/chili-chips/openCologne-PCIE/issues/35), [nextpnr#1882](https://github.com/YosysHQ/nextpnr/issues/1882)). The numbers above are the fabric paths between registers only. Whether `tx_ser` and `rx_ser` meet the SerDes at these clocks, only the board can tell. openCologne-PCIE drives the TX inputs from falling-edge flops for that reason, which halves the budget of that one hop.

## Next: on the board (step 2)

- The SerDes bring-up of [3.iclink-sv](../3.iclink-sv/1.hw/iclink_serdes_gm.sv): PLL, resets, comma alignment. `tct_top` ties these off and is built for timing only.
- A cable from TX to RX (test setup 1, one EVB), at 2.5 and 5 Gb/s, 32-bit and 16-bit.
- The error LED, or a counter on the UART, over minutes; the button to show that the check sees errors.
