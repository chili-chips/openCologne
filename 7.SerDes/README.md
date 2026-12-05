[![8b10b-Formal:Pass](https://badgen.net/badge/8b10b%20Formal/Pass/green)](https://github.com/chili-chips/openSERDES_BFM/tree/main/1.gatemate/2.formal)
[![BFM-Sim:Pass](https://badgen.net/badge/BFM%20Sim/Pass/green)](https://github.com/chili-chips/openSERDES_BFM#self-test)
[![IC-Link-Sim:Pass](https://badgen.net/badge/IC%20Link%20Sim/Pass/green)](3.iclink-sv/2.sim)
[![Timing:Met](https://badgen.net/badge/Timing/Met/green)](3.iclink-sv/3.build/README.md#timing-results)
[![Board-1.25Gbps:WIP](https://badgen.net/badge/Board%201.25Gbps/WIP/orange)](0.doc/test-setups.md)
[![Board-2.5Gbps:TODO](https://badgen.net/badge/Board%202.5Gbps/TODO/red)](0.doc/test-setups.md)
[![Board-5Gbps:TODO](https://badgen.net/badge/Board%205Gbps/TODO/red)](0.doc/test-setups.md)

# SerDes App for GateMate

Design a high-speed serial, **memory-mapped Chip-to-Chip (C2C) Interconnect**. The goal of such IP is to set the stage for creating compute clusters and Hyper Cubes made of GateMate FPGAs, all physically interconnected with SerDes, with this C2C on top of it, serving as logical and transport layer.

## Plan of Record
Having thoroughly studied all options, the developers presented them in a project meeting on _July 11, 2025_, where team unanimously decided for the GateMate Chip2Chip SerDes:
- not to mimic the semi-proprietary _Xilinx/AMD Aurora_
- not to be based on _BerkeleyLab ChitChat_ 
- not to be based on _MesaBusProtocol_
- not to invent _our own scheme_ (which was the original plan of Chili.CHIPS*ba developers)
- but rather to port `LiteX IC Link`, thus honoring Cologne Chip guidance and strong preference **<== WINNER!**

The _IC Link_ brings a ready CPU interface and full LiteX integration, so Cologne Chip customers get it quickly, with little code. That makes it the C2C link Cologne Chip benefits from most for their SerDes.

Given that GateMate proprietary (aka "legacy") PnR is rather unreliable and insensitive to timing constraints, while the new opensource PnR (Project Peppercorn) has already saved the day for our WP9-[BetrustedSOC](https://github.com/chili-chips/openCologne/tree/main/9.BetrustedSOC), the _C2C SerDes_ will be delivered solely and exclusively for the _nextpnr_ ([build](3.iclink-sv/3.build/README.md)).

## Where to start

Start with the standalone [SerDes loopback test](2.prbs-loopback/README.md), to get used to the hardware platform, SerDes settings, cabling and work with RF-class signaling in general. 

<div align="center">
  <img alt="CologneChip EVK with SMA RF connectors, for SerDes PRBS loopback" width="60%" src="0.doc/EVK-PRBS-Loopback-via-SMA-RF-cable.png">
  <img alt="CologneChip EVK with SMA RF connectors, for SerDes PRBS loopback" width="70%" src="0.doc/SerDes-Loopback.jpg">
  <img alt="CologneChip SerDes characterization jig" width="70%" src="0.doc/CologneChip-Serdes-Characterization-Jig.png">
</div>

## We are the next step

Then go to [3.iclink-sv](3.iclink-sv/README.md): the IC Link in SystemVerilog, with simulation and build. The same tests run in sim and on boards: the sim mirrors each hardware setup. Details, and the GateMate-to-ECP5 steps: [test setups](0.doc/test-setups.md).

<div align="center">
  <img width="80%" alt="Test jig: simulation with two eduBOS5 SoCs and two SerDes BFMs, lines crossed; setup 1 one GateMate EVB with TX cabled to its own RX; setup 2 two ULX5M-GS boards crossed at 1.25, 2.5 and 5 Gb/s, with a host PC on the UART console; setup 3 a ULX5M-GS (GateMate) to a ULX4M-LD (Lattice ECP5, LiteICLink) at 2.5 Gb/s, the most both sides take" src="0.doc/iclink-testjig.drawio.png">
</div>

| # | Hardware | Link |
|---|---|---|
| 1 | one GateMate EVB | one way: its SerDes TX cabled to its own RX |
| 2 | two ULX5M-GS boards | two way, at 1.25, 2.5 and 5 Gb/s |
| 3 | ULX5M-GS (GateMate) and ULX4M-LD (Lattice ECP5) | two way, GateMate to LiteICLink on ECP5, at 2.5 Gb/s |

Simulation: [2.sim](3.iclink-sv/2.sim/README.md), on our SerDes BFM, [openSERDES_BFM](https://github.com/chili-chips/openSERDES_BFM), a submodule in `1.openSERDES_BFM` (clone with `--recurse-submodules`). It was developed here and now has its own repository, shared with [openCologne-PCIE](https://github.com/chili-chips/openCologne-PCIE); it runs with open tools only.

<div align="center">
  <a href="https://github.com/chili-chips/openSERDES_BFM"><img width="13%" alt="openSERDES_BFM logo" src="../0.doc/artwork/openSERDES_BFM.hex.png"></a>
</div>

| Folder | What | Status |
|---|---|---|
| [0.doc](0.doc) | diagrams, and the design notes below | |
| [1.openSERDES_BFM](https://github.com/chili-chips/openSERDES_BFM) | submodule: the SerDes for simulation (BFM) and for the chip (`CC_SERDES` wrapper), one module: [below](#one-serdes-module-chip-and-simulation) | done |
| [2.prbs-loopback](2.prbs-loopback) | standalone SerDes loopback test | works |
| [3.iclink-sv](3.iclink-sv/README.md) | the IC Link in SystemVerilog: our reference example, with the full QA flow | WIP |
| [4.timing-closure-test](4.timing-closure-test/README.md) | how fast the fabric side of CC_SERDES runs, at 62.5 and 125 MHz, and how many logic levels fit ([#19](https://github.com/chili-chips/openCologne/issues/19)) | nextpnr done, board to do |
| [9.liteiclink-migen](9.liteiclink-migen/README.md) | the earlier LiteICLink port in Python (Migen): GateMate PHY `serdes_gm.py`, LiteX target, demo firmware | archived prototype, does not build |

Design notes, in `0.doc`:

| Note | What |
|---|---|
| [FIFO pump](0.doc/fifo-pump.md) | the CPU-to-CPU message link: packets, flow control, End2End Flow with measured levels, the planned CSRs and firmware |
| [Clock correction](0.doc/clock-correction.md) | what the `CC_SERDES` RX buffer can and cannot do between two boards, what we did, what it means for PCIe |
| [Serial Wishbone protocol](0.doc/serwb-protocol.md) | the frame, Etherbone, the interoperability proof, preamble look-alikes, SerWB against PCIe |
| [Test setups](0.doc/test-setups.md) | the three hardware setups, GateMate to Lattice ECP5 |


## IC Link in SystemVerilog

We build on LiteX's [LiteICLink](https://github.com/enjoy-digital/liteiclink) rather than a new protocol. Its **Serial Wishbone (SerWB)** is a Wishbone bridge over a serial link: a bus master on one chip reads and writes memory and CSRs on the other. Upstream LiteICLink has transceiver PHYs for Xilinx (GTP, GTX, GTH, GTY) and Lattice ECP5, but none for GateMate.

LiteICLink is Python (Migen). We hand-port it to **SystemVerilog**, to our [RTL coding rules](../RTL-CODING-RULES.md), so it goes through our full QA flow: lint, Verible, LEQ ([3.build](3.iclink-sv/3.build/README.md#rtl-quality-assurance)). The protocol stays LiteICLink's, so it interoperates with it. LiteX takes it in as an external core, through a thin Migen wrapper ([4.litex](3.iclink-sv/4.litex/README.md)):

| Layer | What | From |
|---|---|---|
| C2C bus | SerWB master/slave, Wishbone over the link | LiteICLink, ported to SV |
| Packet, scrambler | SerWB datapath | LiteICLink, ported to SV |
| PHY | **on GateMate's `CC_SERDES` transceiver**: 8b10b, comma alignment, reset/lock sequence | **new**, SV, from the `serdes_gm.py` prototype |
| LiteX integration | Migen wrapper for the SV core | new, offered to LiteX |
| SoC | one per chip: [eduBOS5](https://github.com/chili-chips/openPCIE/tree/main/2.rtl/0.common.opensource/src/CPU.eduBOS5) RV32I, RAM, UART; two eduBOS5 instances talk to each other over the link | eduBOS5 from openPCIE |
| CSRs | register map in SystemRDL, RTL and C headers generated by [PeakRDL](https://peakrdl.readthedocs.io), not LiteX's CSR generator | PeakRDL |

The SoC needs no LiteX, so neither does the core. LiteX users take only the SV core, through the wrapper.

**Design goals.**
- **An enabler, not the end goal.** The link serves the design around it: compute clusters, a CPU, an application. It must stay small and leave most of the FPGA, and its four global clocks, to that design. Area counts as much as speed.
- **The SerDes hard macro, used to the full.** Whatever `CC_SERDES` can do, it does, and the fabric doesn't: the 8b/10b encoder and decoder, comma alignment, the RX buffer that moves RX onto our clock, and RX clock correction between two boards. In the fabric: PRBS, a lane aligner and one flop stage at the macro. The Lattice reference, LiteICLink on ECP5, encodes and decodes 8b/10b in the FPGA fabric. On GateMate that fabric encoder chained its running disparity through 8 words a clock and was our critical path; in the hard macro it costs no fabric and no timing.
- **One clock, 100% synchronous** (done for the PHY and the [FIFO pump](0.doc/fifo-pump.md)). TX, RX, the FIFOs and the CPU all run on one clock, `clk_core`: `PLL_CLK_O`, line rate / 80, from the SerDes PLL. `RX_CLK_I` takes it too, and the `CC_SERDES` RX buffer moves RX from the recovered clock onto it. The board clock runs only the PHY bring-up, and in the EVB top its self-test, heartbeat and LED. At 5 Gb/s the pump moves on every other `clk_core` (`half_clk_strobe`), still on the one clock. On ULX5M-GS the SerDes reference has its own oscillator, so a CC_PLL from the board clock would drift against it. CC_SERDES's TX buffer takes up phase only; RX clock correction takes up the ppm between the two boards ([what it can and cannot do](0.doc/clock-correction.md)). No async FIFO and no clock-domain crossing in the fabric. Both ends are alike: no clock master or slave.

## Design internals and status

One GateMate. Solid boxes are done; dashed ones, tagged NEXT, come next.

<div align="center">
  <img width="80%" alt="Design internals of one GateMate: SoC (eduBOS5, Wishbone bus, RAM and UART, PeakRDL CSRs), Serial Wishbone (Etherbone, packetizer (done), optional scrambler, FIFO pump (done)), and the PHY (PRBS, lane aligner, I/O flops, CC_SERDES hard macro with the 8b/10b inside) to a 2.5 Gb/s serial line" src="0.doc/iclink-internals.drawio.png">
</div>

| Block | RTL | From | Status |
|---|---|---|---|
| CPU, RAM, UART | eduBOS5 SoC; the CPU in [`1.hw/eduBOS5`](3.iclink-sv/1.hw/eduBOS5/README.md) | openPCIE | the CPU RTL copied from openPCIE (`54c5409`); the SoC next |
| CSRs | generated by PeakRDL from SystemRDL | new | PeakRDL chosen; the register map next |
| Etherbone master / slave | Wishbone reads and writes as Etherbone records; buffered writes | LiteICLink `serwb/etherbone.py` | next |
| Packetizer / Depacketizer | `iclink_serwb_tx.sv`, `iclink_serwb_rx.sv`: frames words into packets, CRC32, a timeout on RX | LiteICLink `serwb/packet.py`, bit-exact | done |
| FIFO pump | `iclink_serwb_pump.sv` (+ `_fifo`, `iclink_serwb_line`): CPU-to-CPU words on SerWB port 2, flow control, synchronous FIFOs, clock-correction bursts | new, on LiteICLink's packet format | done: RTL, unit tests, in the board top (setup 1) at 2.5 and 5 Gb/s, two boards 200 ppm apart in simulation (2.5 Gb/s); the 5 Gb/s build does not meet timing yet ([multicycle paths](3.iclink-sv/3.build/README.md#multicycle-paths-at-5-gbs)) |
| Scrambler / Descrambler | optional, off by default in LiteICLink: spreads the spectrum of idle and repetitive data | LiteICLink `serwb/scrambler.py` | next |
| PRBS7/15/31 | `iclink_prbs_tx.sv`, `iclink_prbs_rx.sv` (+ gen, chk): link test in place of data | LiteICLink `prbs.py`, bit-exact | done |
| 8b/10b | inside `CC_SERDES`, both ways: the TX encoder, the RX decoder and comma alignment; then a lane aligner in the fabric moves a comma from lane 4 to lane 0. Our LiteX port (`2.sim/iclink_8b10b_enc.sv`, `_dec.sv`) stays in simulation, as the reference | `CC_SERDES`; reference: LiteX `code_8b10b.py`, bit-exact | done |
| PHY | `iclink_serdes_gm.sv`: bring-up (4 regfile writes, then resets), ready flags, RX clock correction, one flop stage on every `CC_SERDES` datapath input and output ([the PHY](3.iclink-sv/1.hw/README.md#the-phy)) | new | done |
| EVB board top | `top.sv`: PRBS self-test, SerDes link test (setup 1), FIFO pump test, LED | new | done; bitstream meets timing ([results](3.iclink-sv/3.build/README.md#timing-results)); board bring-up at 1.25 Gb/s in progress, 2.5 and 5 Gb/s next |
| LiteX wrapper | `4.litex/serdes_gatemate.py`, demo SoC | new | builds, meets timing; not yet run on the board |

- **Datapath:** 8 bytes + 8 K flags per clock each way, 64 payload bits.
- **Line rates:** 1.25, 2.5 (default) and 5 Gb/s, by the parameter `LINE_RATE`, from one 100 MHz reference ([clocks and line rate](3.iclink-sv/1.hw/README.md#clocks-and-line-rate)).
- **Latency,** TX data in to RX data out: 28 clocks on the BFM, at every line rate (0.9 us at 2.5 Gb/s).

---
# One SerDes module, chip and simulation

A design instantiates `ccfpga_serdes`. The file list picks its body: `ccfpga_serdes.SYNTH.sv` (`CC_SERDES`, the hard macro) for the chip, `ccfpga_serdes.BFM.sv` (our BFM) for simulation. Both are in `1.openSERDES_BFM/1.gatemate/1.model`; why, and how to bring it up: [openSERDES_BFM, Target 1](https://github.com/chili-chips/openSERDES_BFM/blob/main/1.gatemate/README.md). Users: [3.iclink-sv](3.iclink-sv/README.md) here and openCologne-PCIE's `phy_top`.

---
## Community Outreach
- [2025-08-10](https://www.linkedin.com/feed/update/urn:li:activity:7359764905572376577?commentUrn=urn%3Ali%3Acomment%3A%28activity%3A7359764905572376577%2C7360217016948985856%29&dashCommentUrn=urn%3Ali%3Afsd_comment%3A%287360217016948985856%2Curn%3Ali%3Aactivity%3A7359764905572376577%29)
- [2025-02-21](https://www.linkedin.com/posts/patrick-urban-086177251_gatemate-fpga-colognechip-activity-7298662301677551616-4sw0?utm_source=share&utm_medium=member_desktop&rcm=ACoAAAJv-TcBSi_5ff0VNMrInrT-xg44YF3jnyU)

---
**Issues filed upstream**, from the 7.SerDes work:

| Tool / project | Issue | What | State |
|---|---|---|---|
| LiteX | litex#2686 | `PRBSRX`: `pause` and `with_errors_saturation` have no effect | closed (fixed, [litex#2712](https://github.com/enjoy-digital/litex/pull/2712)) |
| Verilator | verilator#8894 | no error for a (local)param used before its declaration | closed (fixed: `USEBEFOREDECL`) |
| JanusHDL | [#6](https://github.com/chili-chips/openCologne/issues/6), [#7](https://github.com/chili-chips/openCologne/issues/7) | 0.17.0, wrong results: an element of a packed array of packed structs is written as 1 bit; element writes in a constant function land as 1-bit writes | closed (fixed in 0.21.0) |
| JanusHDL | [#8](https://github.com/chili-chips/openCologne/issues/8) to [#13](https://github.com/chili-chips/openCologne/issues/13) | 0.17.0, not supported yet: typedef return of a constant function, packed struct pattern as a localparam, `W'(x)`, queue of queues, queue of `realtime`, write to a struct member element ([side by side](3.iclink-sv/2.sim/README.md)) | closed (fixed in 0.21.0) |
| Verilator | [verilator#9228](https://github.com/verilator/verilator/issues/9228) | splitting an `always_ff` calls `$urandom` once per copy: signals set under one random condition diverge (`TB_SERWB_TX`; workaround in `tb_serwb_tx.sv`, `tb_serwb_rx.sv`) | closed (fixed on master) |
| Verilator | [verilator#9226](https://github.com/verilator/verilator/issues/9226) | a continuous-assign alias read through a function returns a later value | open (hidden by default since 5f0d585da, fails with `-fno-coalesce`) |
| Verilator | verilator#8896 | `always @*` with an intra-assignment delay never finishes | open, now [verilator#9196](https://github.com/verilator/verilator/issues/9196) |
| Verilator | verilator#8897 | a dynamic array of events: the C++ does not compile | closed (fixed) |
| Icarus Verilog | [iverilog#1783](https://github.com/steveicarus/iverilog/issues/1783) | an event control on a dynamic-array element never wakes | open |
| Icarus Verilog | iverilog#1645 | queue of unpacked structs | open, part of [iverilog#266](https://github.com/steveicarus/iverilog/issues/266) |
| Icarus Verilog | [iverilog#1781](https://github.com/steveicarus/iverilog/issues/1781) | queue slice `q[1:$]` | closed (fixed on master) |
| Icarus Verilog | [iverilog#1782](https://github.com/steveicarus/iverilog/issues/1782) | `name()` on an enum-typed parameter | closed (fixed on master) |
| Icarus Verilog | iverilog#1648 | unpacked array of queues | open; a fix is proposed, [iverilog#1690](https://github.com/steveicarus/iverilog/pull/1690) |
| Icarus Verilog | [iverilog#1779](https://github.com/steveicarus/iverilog/issues/1779) | static array of events | open |
| Icarus Verilog | iverilog#1650 | function `output` arguments | open, as [iverilog#597](https://github.com/steveicarus/iverilog/issues/597) |
| Icarus Verilog | [iverilog#1780](https://github.com/steveicarus/iverilog/issues/1780) | typed assignment pattern `s_t'{a: ...}` | closed (fixed on master) |
| Icarus Verilog | iverilog#1652 | field write to an element of an array of packed structs | closed (fixed on master) |
| Icarus Verilog | iverilog#1653 | `?:` with `$sformatf()` and a string literal crashes `ivl` | closed (fixed on master) |
| Icarus Verilog | iverilog#438 (comment) | `wait` on a function call: internal error | open |
| Verible | verible#217 (comment) | lint: a parameter used before its declaration | open |
| Project Peppercorn | [prjpeppercorn#37](https://github.com/YosysHQ/prjpeppercorn/issues/37) | `gmpack`: smaller bitstreams (pattern addressing for repeated tiles, compression) | closed: 10-26% smaller with 68a0abb; no compression (no decompressor) |
| Project Peppercorn | [prjpeppercorn#36](https://github.com/YosysHQ/prjpeppercorn/issues/36) | nextpnr for GateMate (upstream 0.11.1) has no multicycle paths: `--sdc` takes only `create_clock`, and `set_false_path` does nothing. The 5 Gb/s pump needs `set_multicycle_path 2 -setup -from -to` (clock-enabled logic, `half_clk_strobe`), with `-to` on pins: a block RAM's read address may take 2 clocks while its write side takes 1. Our fork's [`multicycle-sdc`](https://github.com/chili-chips/nextpnr/tree/multicycle-sdc) branch has cell-level `-to`; the pump is the test case | open |
| nextpnr | [nextpnr#1908](https://github.com/YosysHQ/nextpnr/issues/1908) | GateMate delay estimate (100 ps + 100 ps a tile) about 5x below routed delays on short hops: the placer optimizes against delays it underestimates | closed: fixed in nextpnr main `6db0c517` (0.11.1-94, [nextpnr#1912](https://github.com/YosysHQ/nextpnr/pull/1912)), in no release yet; routed / estimate 1.03x (median) |
| nextpnr | [nextpnr#1793](https://github.com/YosysHQ/nextpnr/pull/1793) (comment) | Fmax of opposite-edge paths: our GateMate data and fork for that open fix | open |
| Vivado XSIM | [AMD forum](https://adaptivesupport.amd.com/s/question/0D5Pd000026YeziKAC/xsim-20261-simulation-engine-not-responding-at-an-event-control-in-a-forked-process-of-a-behavioral-model) | 2026.1: "Simulation engine not responding" at an event control in a forked process of the SerDes BFM (`tb_rules`, 64 bits); workaround in `ccfpga_serdes.BFM.sv` | open |

State as of 2026-11-13, retested on the latest tools. Numbers without a link were filed from an account that is no longer available. JanusHDL has no public tracker (it is closed source, so it can read encrypted IP): its issues are in our repos, under the [`JanusHDL` label](https://github.com/issues?q=org%3Achili-chips+label%3AJanusHDL).

## References
- Cologne Chip latest [datasheet](https://colognechip.com/docs/ds1001-gatemate1-datasheet-latest.pdf)
- Cologne Chip [SerDes LB example](https://github.com/pu-cc/gm_serdes_lb) -- Includes **serdestool.py** tool for register map helpers
- [Intergalaktik 2-chip SerDes test](https://github.com/chili-chips/openCologne-PCIE/tree/main/1.pcb#ver1)
- Xilinx PG046 - [Aurora 8B/10B](https://docs.amd.com/r/en-US/pg046-aurora-8b10b/Introduction?tocId=Tqe8wtK9r1zAUq13hUnVEw)
    - Xilinx SP002 - [Aurora 8B/10B Protocol Spec](https://docs.amd.com/v/u/en-US/aurora_8b10b_protocol_spec_sp002)
- BerkeleyLab [ChitChat](https://berkeleylab.github.io/Bedrock/_gen_md/serial_io/chitchat/README_md.html) protocol
- LiteX [IC Link](https://github.com/enjoy-digital/liteiclink)
- [MesaBusProtocol](https://github.com/blackmesalabs/MesaBusProtocol)
- T. Ibrahimović, N. Osmić, [eduBOS5: A Case Study in Structured SystemVerilog and PPA Optimization for Resource-Constrained RISC-V FPGA Cores](https://doi.org/10.1109/Austrochip67945.2025.11183711), Austrochip 2025, IEEE. The CPU in our SoC.
- [openSERDES_BFM](https://github.com/chili-chips/openSERDES_BFM), our SerDes BFM, shared with openCologne-PCIE; openCologne-PCIE [SerDes loopback tests](https://github.com/chili-chips/openCologne-PCIE/tree/main/2.rtl/1.phy/1.serdes-test.STANDALONE)
- [Transputer](http://www.bitsavers.org/components/inmos/transputer/C011_Link_Adaptor.pdf)
- [LiteX 1000basex](https://github.com/pu-cc/liteeth/tree/gatemate1000basex)
- [Sending Data Structures from chip to chip](https://www.reddit.com/r/FPGA/comments/1m8gl5o/how_to_send_a_struct_from_one_dev_board_to_another)
  
- Timing-aware/better PNR for this high-speed design:
    - [Project Peppercorn](https://github.com/YosysHQ/prjpeppercorn)
    - [nextpnr for GateMate](https://github.com/YosysHQ/nextpnr/tree/main/himbaechel/uarch/gatemate)

- Primer on [Eye Diagrams](https://incompliancemag.com/eye-diagram-part1) and [Equivalent Time Sampling](https://www.tek.com/en/documents/application-note/real-time-versus-equivalent-time-sampling) (vs. real-time)

<div align="center" width="100%">
    <img width="65%" src="0.doc/Eye-Diagrams.png">
</div>

- Gowin primer on SerDes Signal Integrity ([SI](https://www.gowinsemi.com/en/market/market_detail/48)) measurements 

- Altera [Serial Link Analyzer](https://www.altera.com/products/development-tools/quartus-prime/advanced-link-analyzer)

- Xilinx UG908 - In-System [IBERT](https://docs.amd.com/r/en-US/ug908-vivado-programming-debugging/Using-Vivado-Serial-I/O-Analyzer-to-Debug-the-Design)

### End of Document
