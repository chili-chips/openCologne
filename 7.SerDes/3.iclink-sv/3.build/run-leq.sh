#!/bin/bash
# SPDX-FileCopyrightText: 2026 Chili.CHIPS
#
# SPDX-License-Identifier: BSD-3-Clause
#
# Formal equivalence check of the whole design (top) between two versions of
# the RTL, with Yosys (read_slang), chip view (SYNTHESIS defined). Use it to
# prove that a cleanup does not change behaviour.
#
# usage:  bash run-leq.sh <gold 1.hw> <gate 1.hw> [sed script]
#         LEQ_EXTRA=<file> bash run-leq.sh ... Yosys commands run after equiv_make,
#                                              e.g. equiv_add for registers that
#                                              were regrouped into a struct
#                                              (gold: name_gold, gate: name_gate):
#           cd eq
#           equiv_add -try \u_x.ng_cur_state_gold \u_x.ng_q_gate[12]
#           cd ..
#   <gold 1.hw>, <gate 1.hw>  copies of 1.hw, e.g. before the change
#                             (from the repo root):
#                             mkdir -p /tmp/gold && git archive HEAD 7.SerDes/3.iclink-sv/1.hw | tar -x -C /tmp/gold
#                             bash 7.SerDes/3.iclink-sv/3.build/run-leq.sh /tmp/gold/7.SerDes/3.iclink-sv/1.hw 7.SerDes/3.iclink-sv/1.hw
#   [sed script]              renames gold objects to their gate names, for a
#                             change that moves logic between modules, e.g.
#                             's|^u_phy\.u_x\.|u_phy.|'
#
# GOLD_SOURCES=<sources.sh> lists the gold tree with an older sources.sh, for a
# change that moves or renames files (default: this one, for both), e.g.
#   git show HEAD:7.SerDes/3.iclink-sv/3.build/sources.sh > /tmp/gold-sources.sh
#
# The GateMate primitives (CC_SERDES, CC_PLL, CC_USR_RSTN, CC_BUFG) are black
# boxes.
# Their modules are copied into the equiv design: without them equiv_make
# does not know their port directions, takes their outputs for inputs, and
# the outputs, undriven, become x, which SAT takes as 0 on both sides: any
# change in front of a black box was proven. With them, equiv_make pairs each
# black box with its namesake in the other version if type and parameters
# match: its inputs are compared ($equiv), its outputs are shared free
# inputs, which equiv_induct -ignore-unknown-cells leaves out of its model
# (yosys#6620). A black box left unpaired (another type, other parameters, or
# only on one side) is an error ($UNPAIRED). hierarchy -check makes any other
# module with no definition an error: a file missing from a list would
# otherwise pass as an unknown cell, ignored on both sides. The initial
# values (init attributes) are compared by name, as text, as equiv_induct
# does not model them. equiv_induct starts from any state, so logic that is only
# constant after reset shows up as unproven and needs a look by
# hand. Only "Equivalence successfully proven" is a pass.
#
# Needs Yosys with read_slang: built into the openXC7 Yosys, a plugin in the
# OSS CAD Suite. When YOSYS_ARGS is not set, it is "" if the Yosys has
# read_slang, else "-m slang". YOSYS and YOSYS_CONFIG override the commands.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/sources.sh"
GOLD=$(cd "$1" && pwd); GATE=$(cd "$2" && pwd); MAP=${3:-}
TOP=top
YOSYS=${YOSYS:-yosys}
YOSYS_CONFIG=${YOSYS_CONFIG:-yosys-config}
if [ -z "${YOSYS_ARGS+set}" ]; then
  if "$YOSYS" -p 'help read_slang' 2>/dev/null | grep -q 'read_slang \['; then
    YOSYS_ARGS=""
  else
    YOSYS_ARGS="-m slang"
  fi
fi
W=$(mktemp -d); cd "$W"
# base_check's map: a $equiv cell as an assertion (A == B), Y = A
cat > equiv_assert.il <<'EOF'
module \$equiv
  wire input 1 \A
  wire input 2 \B
  wire output 3 \Y
  wire \eq
  cell $eq \cmp
    parameter \A_SIGNED 0
    parameter \B_SIGNED 0
    parameter \A_WIDTH 1
    parameter \B_WIDTH 1
    parameter \Y_WIDTH 1
    connect \A \A
    connect \B \B
    connect \Y \eq
  end
  cell $assert \chk
    connect \A \eq
    connect \EN 1'1
  end
  connect \Y \A
end
EOF

# GateMate primitives: the Yosys blackboxes, plus CC_BUFG, which Yosys has
# only as a simulation model
{ cat "$("$YOSYS_CONFIG" --datdir)/gatemate/cells_bb.v"
  printf '(* blackbox *)\nmodule CC_BUFG (input I, output O);\nendmodule\n'
} > bb.v

files() {  # $1 = 1.hw dir, $2 = the sources.sh that lists it
  echo bb.v $(. "$2"; design_rtl "$1" | tr '\n' ' ') $(serdes_synth)
}
GOLD_SRC=${GOLD_SOURCES:-$HERE/sources.sh}
PREP="hierarchy -check -top $TOP; proc; flatten; memory; async2sync"

REN=""
if [ -n "$MAP" ]; then   # rename gold objects to their gate names (skip names the gold already has)
  cat > names.ys <<EOF
read_slang -D SYNTHESIS --top $TOP $(files $GOLD $GOLD_SRC)
$PREP
tee -q -o names.txt select -list $TOP/w:* $TOP/c:*
EOF
  "$YOSYS" $YOSYS_ARGS -q names.ys >/dev/null
  sed "s|^$TOP/||" names.txt | sed -n "h; $MAP; G; s/\n/ /; p" |
    awk 'NR==FNR {have[$1]=1; next} $1!=$2 && substr($2,1,1)!="$" && !($1 in have) {print "rename \\" $2 " \\" $1}' \
        <(sed "s|^$TOP/||" names.txt) - > ren.ys
  echo "renamed: $(wc -l < ren.ys)"
  REN="cd $TOP; script ren.ys; cd .."
fi

# A black box (a cell of a type not Yosys's own) or a memory that equiv_make
# (same name, type and parameters) did not pair with its counterpart is a
# difference
UNPAIRED="select -assert-none c:*_gold c:*_gate %u c:* t:\$* %d t:\$mem_v2 %u %i"

# Without undef modelling, SAT takes an x as 0 on both sides. So the open
# nets (setundef -expose makes each an input, one for both versions when
# both leave it open) and the wires driven by an all-x constant (read_slang's
# undriven variable) are listed per version: one only in the gate fails
# (open_same), else it would read the gold's value or 0. An x literal inside
# an expression still reads 0 on both sides; LEQ_UNDEF=1 models x (-undef:
# a gold x allows any gate value, a gate x must match), fine for a block
# top, far too slow for the whole design. A net of Yosys's own (no name)
# stays x.
#
# equiv_induct proves only the induction step; the base case, equal from
# power-up, is a bounded check from the initial state (base_check).

# equiv_induct starts from any state, so the initial (power-up) values are
# compared on their own: every wire with an init attribute, by name
init_dump() { echo "select w:* a:init %i; write_rtlil -readable -selected init_$1.il; select -clear"; }
init_list() {
  awk '/^module / {m=$2} /^ *attribute / {if ($2 == "\\init") v=$3; next}
       /^ *wire / && v != "" {print m, $NF, v} {v=""}' "$1" | sort
}

# A net open in the gate but driven in the gold would read the gold's value
# through the input both share: so the open nets (setundef's list) and the
# wires driven by an all-x constant (read_slang's undriven variable) of each
# side are listed, and one only in the gate is a difference
open_dump() {  # $1 = gold|gate
  echo "select w:* w:\$* %d; write_rtlil -readable -selected xconst_$1.il; select -clear"
  echo "tee -q -o open_$1.txt setundef -undriven -expose -undef w:* w:\$* %d"
}
open_list() {
  { sed -n 's/^Exposing undriven wire \(.*\) as input\.$/open \1/p' "open_$1.txt"
    sed -nE "s/^ *connect ([^ ]+) [0-9]+'x+\$/x \1/p" "xconst_$1.il"; } | sort -u
}
open_same() {
  local d
  [ -f open_gold.txt ] && [ -f open_gate.txt ] || { echo "open nets: no list"; return 1; }
  d=$(comm -13 <(open_list gold) <(open_list gate))
  [ -z "$d" ] && return 0
  echo "open or x nets only in the gate (an assignment dropped?):"; echo "$d" | head -20
  return 1
}

# equiv_induct proves only the induction step: the designs do not diverge
# once they have agreed for 3 clocks, from any state. The base case, that
# they agree from power-up, is a bounded check from the initial state (init
# attributes, else 0 as after GSR) over 4 clocks, on the netlist equiv_make
# builds: each name-matched signal is a cut point both sides read (the gold's
# value) and an assertion that the gate's is the same, so the first clock
# they differ fails it; the logic both have alike is merged first
# (opt_merge), so little is left to SAT: $1 and $2 the gold's and the gate's
# module
base_check() {
  printf '%s\n' "design -reset" "design -copy-from gold -as gold $1" \
    "design -copy-from gate -as gate $2" "design -copy-from gold =A:blackbox" \
    "equiv_make gold gate base" "hierarchy -top base" "equiv_struct" \
    "techmap -map $W/equiv_assert.il t:\$equiv" \
    "setundef -zero -init" "opt_merge -share_all" "opt_expr" "opt_clean" \
    "sat -seq 4 -set-init-zero -ignore-unknown-cells -prove-asserts -verify base"
}

UNDEF=${LEQ_UNDEF:+-undef}  # LEQ_UNDEF=1: x modelled (slow)

EXTRA=""
[ -n "${LEQ_EXTRA:-}" ] && EXTRA="script $(cd "$(dirname "$LEQ_EXTRA")" && pwd)/$(basename "$LEQ_EXTRA")"

cat > eq.ys <<EOF
read_slang -D SYNTHESIS --top $TOP $(files $GOLD $GOLD_SRC)
$PREP
$REN
opt_clean; $(init_dump gold)
$(open_dump gold)
rename $TOP gold; design -stash gold
read_slang -D SYNTHESIS --top $TOP $(files $GATE $HERE/sources.sh)
$PREP
opt_clean; $(init_dump gate)
$(open_dump gate)
rename $TOP gate; design -stash gate
design -copy-from gold -as gold gold
design -copy-from gate -as gate gate
design -copy-from gold =A:blackbox
equiv_make gold gate eq
hierarchy -top eq
$EXTRA
$UNPAIRED
equiv_simple $UNDEF -seq 3
equiv_induct $UNDEF -ignore-unknown-cells -seq 3
equiv_status
$(base_check gold gate)
EOF
rc=0
"$YOSYS" $YOSYS_ARGS -q -l eq.log eq.ys >/dev/null || rc=$?
grep -E "Found [0-9]+ .equiv|Of those cells|Equivalence successfully proven|^ERROR" eq.log | tail -3
grep "Unproven" eq.log | sed -E 's/.*: .([^ ]*)_gold.*/\1/; s/\[[0-9]+\]//g' | sort | uniq -c
echo "log: $W/eq.log"

# Pass only if Yosys got through equiv_status and proved every $equiv cell
unproven=$(sed -nE 's/.*Of those cells [0-9]+ are proven and ([0-9]+) are unproven.*/\1/p' eq.log | tail -1)
init_rc=0
if [ $rc -eq 0 ] && ! d=$(diff <(init_list init_gold.il) <(init_list init_gate.il)); then
  echo "initial values differ (< gold, > gate):"; echo "$d" | head -20
  init_rc=1
fi
[ $rc -ne 0 ] || open_same || init_rc=1
if [ $rc -ne 0 ] || [ $init_rc -ne 0 ] || [ -z "$unproven" ] || [ "$unproven" -ne 0 ]; then
  echo "LEQ: FAILED (yosys exit $rc, unproven: ${unproven:-no equiv_status result})"
  exit 1
fi
echo "LEQ: PASS"

# -----------------------------------------------------------------------------
# Project:     openCologne
# Description: NLnet-sponsored open-source design ware for GateMate
# -----------------------------------------------------------------------------
