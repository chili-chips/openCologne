#!/bin/bash
# SPDX-FileCopyrightText: 2026 Chili.CHIPS
#
# SPDX-License-Identifier: BSD-3-Clause

#==========================================================================
# openCologne * NLnet-sponsored open-source design ware for GateMate
#--------------------------------------------------------------------------
# Description: Synthesize and place/route tct_top over a sweep, and tabulate
# the core clock's Fmax (openCologne#19). Each case: Yosys (synth_gatemate),
# nextpnr-himbaechel (static placer, router2) with the core clock set by
# name (create_clock in top.sdc), SEEDS seeds.
#
#   usage:  bash run-sweep.sh                 the sweep below
#           CASES="32:5000" LEVELS="0 4" SEEDS="1" bash run-sweep.sh
#
#   CASES   WIDTH:LINE_RATE pairs (default: 64:5000 32:2500 32:5000 16:2500,
#           62.5, 62.5, 125 and 125 MHz)
#   LEVELS  logic levels between rx_ser and rx_lvl (default 0 1 2 4 6 8 12)
#   SEEDS   nextpnr seeds (default 1 2 3)
#   JOBS    parallel runs (default 4)
#   BUILD   build directory, outside the repo (default ~/.cache/oc-tct/build)
#   YOSYS, NEXTPNR  the tools (default: on PATH)
#==========================================================================

set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
BFM=$(cd "$HERE/../1.openSERDES_BFM/1.gatemate/1.model" && pwd)
CASES=${CASES:-64:5000 32:2500 32:5000 16:2500}
LEVELS=${LEVELS:-0 1 2 4 6 8 12}
SEEDS=${SEEDS:-1 2 3}
JOBS=${JOBS:-4}
BUILD=${BUILD:-$HOME/.cache/oc-tct/build}
YOSYS=${YOSYS:-yosys}
NEXTPNR=${NEXTPNR:-nextpnr-himbaechel}
CELLS="$("$YOSYS"-config --datdir)/gatemate/cells_bb.v"
mkdir -p "$BUILD"

# the core clock in MHz: LINE_RATE / (WIDTH x 10/8)
mhz() { echo "scale=3; $2 * 8 / ($1 * 10)" | bc; }

synth() {  # WIDTH LINE_RATE LEVELS
  local d="$BUILD/w$1-r$2-l$3"
  mkdir -p "$d"
  echo "create_clock -period $(echo "scale=3; 1000 / $(mhz "$1" "$2")" | bc) [get_nets clk_core]" > "$d/top.sdc"
  [ -s "$d/top.json" ] && return 0
  "$YOSYS" -q -l "$d/yosys.log" -p "read_slang -D SYNTHESIS -G WIDTH=$1 -G LINE_RATE=$2 -G LEVELS=$3 \
    --top tct_top $CELLS $BFM/ccfpga_serdes.SYNTH.sv $HERE/tct_top.sv; \
    synth_gatemate -top tct_top -luttree -nomx8 -json $d/top.json" > /dev/null
}

pnr() {  # WIDTH LINE_RATE LEVELS SEED
  local d="$BUILD/w$1-r$2-l$3"
  local s="$d/s$4"
  mkdir -p "$s"
  [ -f "$s/done" ] && return 0
  "$NEXTPNR" --device CCGM1A1 --json "$d/top.json" --vopt ccf="$HERE/tct.ccf" --vopt out="$s/top.txt" \
    --sdc "$d/top.sdc" --placer static --router router2 --seed "$4" -l "$s/nextpnr.log" \
    > /dev/null 2>&1 || true
  touch "$s/done"
}
export -f synth pnr mhz
export BUILD HERE BFM YOSYS NEXTPNR CELLS

for c in $CASES; do for l in $LEVELS; do echo "${c%:*} ${c#*:} $l"; done; done \
  | xargs -P "$JOBS" -L 1 bash -c 'synth $0 $1 $2'
for c in $CASES; do for l in $LEVELS; do for s in $SEEDS; do echo "${c%:*} ${c#*:} $l $s"; done; done; done \
  | xargs -P "$JOBS" -L 1 bash -c 'pnr $0 $1 $2 $3'

# the table: Fmax of clk_core, mean and min over the seeds
printf '%-6s %-10s %-9s %-7s %-10s %-10s %s\n' WIDTH LINE_RATE CLOCK LEVELS "MEAN MHz" "MIN MHz" "PASS"
for c in $CASES; do
  w=${c%:*}; r=${c#*:}; f=$(mhz "$w" "$r")
  for l in $LEVELS; do
    v=""
    for s in $SEEDS; do
      x=$(grep -ohE "Max frequency for clock +'clk_core': [0-9.]+" "$BUILD/w$w-r$r-l$l/s$s/nextpnr.log" 2>/dev/null \
        | tail -1 | grep -oE '[0-9.]+$' || true)
      v="$v ${x:-0}"
    done
    echo "$w $r $f $l $v" | awk '{n=0; s=0; m=1e9; p=0; for (i=5; i<=NF; i++) {n++; s+=$i; if ($i<m) m=$i; if ($i>=$3) p++}
      printf "%-6s %-10s %-9s %-7s %-10.2f %-10.2f %d of %d\n", $1, $2, $3, $4, s/n, m, p, n}'
  done
done | tee "$BUILD/results.txt"

# -----------------------------------------------------------------------------
# Project:     openCologne
# Description: NLnet-sponsored open-source design ware for GateMate
# -----------------------------------------------------------------------------
