<!--
SPDX-FileCopyrightText: 2026 Chili.CHIPS

SPDX-License-Identifier: BSD-3-Clause
-->

# eduBOS5

The CPU of our SoC: Chili.CHIPS' compact RV32I core (RV32M and Zicntr optional, off by default). Its master is the [eduBOS5 repo](https://github.com/chili-chips/eduBOS5), with the docs, tests and formal proofs; only the RTL and the constraints are here. These files were copied unchanged from openPCIE, eduBOS5's earlier home, commit `ab4acbf` (2026-11-23); `edubos5.sv` and `edubos5_rf.sv` from openPCIE of 2026-11-24 (RV32M product reuse, `RF_SYNC_READ`).

| File | What |
|---|---|
| `edubos5.sv` | the core: control FSM, decode, load and store |
| `edubos5_alu.sv` | ALU, registered output |
| `edubos5_rf.sv` | register file: 2 read ports, asynchronous (LUT RAM) or registered (block RAM, `RF_SYNC_READ`), 1 synchronous write port |
| `edubos5_pkg.sv` | common types and opcodes |
| `edubos5.3STG-ONLY.mcp.xdc` | multicycle paths of the 3-stage pipeline (`EN_WAIT4REGS=1`), for Vivado and openPCIE's SoC hierarchy. A reference for a GateMate version; nextpnr does not read XDC. Asynchronous register file only: with `RF_SYNC_READ=1` use eduBOS5's Tcl version ([`edubos5.3STG-ONLY.mcp.tcl`](https://github.com/chili-chips/eduBOS5/blob/main/2.rtl/2.eduBOS5/edubos5.3STG-ONLY.mcp.tcl)) |

Not yet in the 7.SerDes top or its QA flow: that comes with the SoC. GateMate has no LUT RAM: the SoC should build the 3-stage core with its register file in block RAM (`EN_WAIT4REGS=1`, `RF_SYNC_READ=1`), as openCologne-PCIE does. Otherwise the register file takes 1,024 flip-flops and two 32-bit 32:1 read muxes.

For the parameters, the pipelines and their cycles per instruction, the validation (riscv-formal, the multicycle proof) and the WaveCrux views, see the [eduBOS5 README](https://github.com/chili-chips/eduBOS5/blob/main/2.rtl/2.eduBOS5/README.md).

To update: copy the four `.sv` files again from the eduBOS5 repo ([`2.rtl/2.eduBOS5`](https://github.com/chili-chips/eduBOS5/tree/main/2.rtl/2.eduBOS5)) and note its commit above. eduBOS5 keeps the multicycle paths as Tcl only.

#### End-of-Document
