#!/bin/bash
# SPDX-FileCopyrightText: 2026 Chili.CHIPS
#
# SPDX-License-Identifier: BSD-3-Clause
#
# Lint of the RTL of top (1.hw/top.filelist, via sources.sh), of the
# SerWB link layer, also on its own (1.hw/serwb.filelist; tops
# iclink_serwb_pump and iclink_serwb_line), and of the simulation-only 8b/10b
# reference (2.sim, ref_rtl; tops iclink_8b10b_enc and _dec): syntax and
# limited semantic checks with a set of opensource tools, run in this order:
#
#   tags       every /*LINT:OK*/ sits on an output port, and every unique and
#              priority case of our RTL has a default (no tool needed)
#   verilator  Verilator --lint-only -Wall: unused/undriven signals, widths,
#              implicit nets, multiple drivers, blocking vs non-blocking, case
#   yosys      Yosys check on the read_slang netlist: combinational loops,
#              conflicting drivers, used-but-undriven wires, latches
#   reset      Yosys netlist and run-lint-reset.py: a control flop or flag with
#              no reset (data and address flops need none: waived by name);
#              the designs, then eduBOS5 (1.hw/eduBOS5) alone with RV32M and
#              the counters
#   init       Yosys netlist after proc and run-lint-init.py: an initial value
#              on an output port or a signal (initializer or initial block);
#              start values come from the reset. Memory contents are allowed
#   ram        Yosys memory_libmap (synth_gatemate's) and run-lint-ram.py: a
#              memory mapped to block RAM with read-first or transparency
#              logic built in fabric (GateMate block RAM has neither: write,
#              else read); a deep memory in LUT RAM (GateMate has none)
#   slang      read_slang -Wextra: strict IEEE parse, second opinion
#   verible    Verible style rules (run-lint.verible) on our own RTL: our case
#              rule -- signals and ports lower case, constants UPPER case --
#              and Verible's defaults
#
# The chip view is linted (SYNTHESIS defined). There is no opensource CDC
# checker mature enough to replace openPCIE's Vivado cdc phase.
#
# usage:  bash run-lint.sh [phase ...]    default: all phases
#
# A phase whose tool is not found is skipped. The tool commands can be
# overridden: VERILATOR, YOSYS (+ YOSYS_ARGS), YOSYS_CONFIG, PYTHON, VERIBLE.
# read_slang is built into the openXC7 Yosys and a plugin in the OSS CAD
# Suite: when YOSYS_ARGS is not set, it is "" if the Yosys has read_slang,
# else "-m slang". The GateMate primitives (CC_SERDES, CC_PLL, ...) come from
# the Yosys library (yosys-config --datdir), as blackboxes.
#
# Sources are copied into a work directory (LINT_WORK, default mktemp -d) and
# every tool gets relative paths. Logs stay there: <phase>.log is the tool
# output, <phase>.findings the findings left after the waivers.
#
# Accepted findings are waived in two ways, each one reviewed:
#   - inline, on an unused output of an instance:  .PIN (/*LINT:OK*/)
#     waives the findings about that pin, from any phase; the tags phase flags
#     a /*LINT:OK*/ on an input, so it cannot hide a floating input
#   - run-lint-waivers.txt (or LINT_WAIVERS=<file>), for findings without a
#     source line of ours (generated code, ...)
# Exit status is non-zero when any phase has findings that are not waived, or
# when its tool fails or stops before the step it reports on (FAILED in the
# summary): "0 finding(s)" always means the phase really ran.

set -u
HERE=$(cd "$(dirname "$0")" && pwd)
HW=$HERE/../1.hw
. "$HERE/sources.sh"
TOP=top
VERILATOR=${VERILATOR:-verilator}
YOSYS=${YOSYS:-yosys}
YOSYS_CONFIG=${YOSYS_CONFIG:-yosys-config}
PYTHON=${PYTHON:-python3}
VERIBLE=${VERIBLE:-verible-verilog-lint}
if [ -z "${YOSYS_ARGS+set}" ]; then
  if "$YOSYS" -p 'help read_slang' 2>/dev/null | grep -q 'read_slang \['; then
    YOSYS_ARGS=""
  else
    YOSYS_ARGS="-m slang"
  fi
fi

WAIVERS=${LINT_WAIVERS:-$HERE/run-lint-waivers.txt}
PHASE_NAMES="tags verilator yosys reset init ram slang verible"
PHASES=${*:-$PHASE_NAMES}
W=${LINT_WORK:-$(mktemp -d)}
mkdir -p "$W"

# ---- work copy ----------------------------------------------------------------
rm -rf "$W/1.hw"
cp -r "$HW" "$W/1.hw"
rm -rf "$W/2.sim" && mkdir -p "$W/2.sim"
cp $(ref_rtl "$HERE/../2.sim") "$W/2.sim"
cd "$W"
SV="$(design_rtl 1.hw | tr '\n' ' ') $(serdes_synth)"
SERWB=$(serwb_rtl 1.hw | tr '\n' ' ')
REF="1.hw/iclink_pkg.sv $(ref_rtl 2.sim | tr '\n' ' ')"
OWN="$(own_rtl 1.hw | tr '\n' ' ') $(ref_rtl 2.sim | tr '\n' ' ')"
EDUBOS5_SV=$(for f in pkg rf alu; do echo 1.hw/eduBOS5/edubos5_$f.sv; done; echo 1.hw/eduBOS5/edubos5.sv)
# the designs the verilator, yosys and slang phases lint: top, sources
DESIGNS=("top:$SV" "iclink_serwb_pump:$SERWB" "iclink_serwb_line:$SERWB"
         "iclink_8b10b_enc:$REF" "iclink_8b10b_dec:$REF")
# the chip designs, for init and ram: not the simulation-only reference
CHIP_DESIGNS=("${DESIGNS[@]:0:3}")

have() { command -v "$1" >/dev/null 2>&1; }
declare -A RESULT
skip() { RESULT[$1]="skipped ($2)"; echo "-- $1: skipped, $2"; }

# waiver regexes of one phase: the lines "<phase> <regex>" of the waivers file;
# a regex that never matches keeps grep -v -f from dropping every line when
# the phase has no waiver
waivers() {
  echo '^$'
  [ -f "$WAIVERS" ] || return 0
  awk -v ph="$1" '{ sub(/\r$/, "") } $1 == ph { sub(/^[ \t]*[^ \t]+[ \t]+/, ""); print }' "$WAIVERS"
}

# inline waivers .PIN (/*LINT:OK*/), as file:line:PIN (the first line keeps
# awk's NR==FNR test working when there is none)
{ echo "#"
  grep -n -o -E '\.[A-Za-z_][A-Za-z0-9_]*[[:space:]]*\([[:space:]]*/\*LINT:OK\*/[[:space:]]*\)' $OWN |
    sed -E 's/^([^:]*:[0-9]+):\.([A-Za-z0-9_]*).*/\1:\2/'
} > lint_ok.txt

found() {  # $1 phase; one finding per line on stdin (not a pipe: RESULT must stay in this shell)
  awk '!seen[$0]++' > $1.all  # a finding that several tops or runs share, once
  # drop findings about a pin waived inline: file:line plus the 'PIN' the tools
  # quote (Windows tools print \ in paths)
  awk 'NR == FNR { ok[$0] = 1; next }
       { l = $0; gsub(/\\/, "/", l)
         if (match(l, /[A-Za-z0-9_.\/-]+\.s?v:[0-9]+/)) {
           k = substr(l, RSTART, RLENGTH)
           if (match(l, /\047[A-Za-z_][A-Za-z0-9_]*\047/) && (k ":" substr(l, RSTART + 1, RLENGTH - 2)) in ok) next
         }
         print }' lint_ok.txt $1.all > $1.inline
  grep -E -v -f <(waivers $1) $1.inline > $1.findings
  local n=$(wc -l < $1.findings) t=$(wc -l < $1.all) i=$(wc -l < $1.inline)
  RESULT[$1]="$n finding(s), $((t - n)) waived ($((t - i)) inline), see $W/$1.findings"
  echo "-- $1: $n finding(s), $((t - n)) waived ($((t - i)) inline)"
}

# GateMate primitive stubs, for the tags, Verilator, Yosys and slang phases:
# the Yosys blackboxes, plus CC_BUFG, which Yosys has only as a simulation
# model
bb() {
  [ -s bb.v ] && return 0
  have "$YOSYS_CONFIG" || return 1
  { cat "$("$YOSYS_CONFIG" --datdir)/gatemate/cells_bb.v"
    printf '(* blackbox *)\nmodule CC_BUFG (input I, output O);\nendmodule\n'
  } > bb.v
}

# /*LINT:OK*/ on anything but an output port; the port directions come from the
# module headers of the design and the primitive stubs
# A tool that fails, or stops before the step its findings come from, fails its
# phase: "0 finding(s)" must not stand for "not checked"
failed() {  # $1 phase, $2 reason
  RESULT[$1]="FAILED ($2), see $W/$1.log"
  echo "-- $1: FAILED, $2"
}

# after found: a tool that exits non-zero must have reported something (waived
# or not); a non-zero exit with nothing to show is the tool failing
exit_check() {  # $1 phase, $2 exit status
  if [ "$2" -ne 0 ] && [ ! -s "$1.all" ]; then failed "$1" "exit $2, nothing reported"; fi
}

run_tags() {
  bb || { skip tags "no GateMate stubs (yosys-config)"; return; }
  "$PYTHON" - bb.v -- $OWN > tags.log <<'EOF'
import re, sys
ports_only = sys.argv[1:sys.argv.index('--')]
files = sys.argv[sys.argv.index('--') + 1:]
text = {f: open(f).read() for f in ports_only + files}
types = {'logic', 'wire', 'reg', 'signed', 'unsigned', 'var', 'bit', 'integer', 'tri'}
dirs = {}
for t in text.values():
    t = re.sub(r'//[^\n]*|/\*.*?\*/', '', t, flags=re.S)
    for m in re.finditer(r'\bmodule\s+(\w+)(.*?)\bendmodule', t, flags=re.S):
        d = dirs.setdefault(m.group(1), {})
        for p in re.finditer(r'\b(input|output|inout)\b(.*?)(?=\b(?:input|output|inout)\b|[;()]|$)',
                             re.sub(r'\[[^\]]*\]', ' ', m.group(2)), flags=re.S):
            for part in re.sub(r'\[[^\]]*\]', ' ', p.group(2)).split(','):
                w = [x for x in re.findall(r'[A-Za-z_]\w*', part) if x not in types]
                if w:
                    d.setdefault(w[-1], p.group(1))
tag  = re.compile(r'\.(\w+)\s*\(\s*/\*LINT:OK\*/\s*\)')
inst = re.compile(r'\s*([A-Za-z_]\w*)\s*(#|\s\w+\s*\()')
kw   = {'if', 'else', 'for', 'begin', 'end', 'case', 'assign', 'module', 'always', 'always_ff',
        'always_comb', 'initial', 'function', 'task', 'return', 'generate'}
for f in files:
    lines = text[f].split('\n')
    for n, line in enumerate(lines, 1):
        for m in tag.finditer(line):
            typ = next((t.group(1) for i in range(n - 1, -1, -1)
                        for t in [inst.match(lines[i])] if t and t.group(1) not in kw), None)
            d = dirs.get(typ, {}).get(m.group(1))
            if d != 'output':
                print(f'{f}:{n}: LINT:OK on {d or "unknown"} port {typ}.{m.group(1)}')
# our RTL rule: every unique and priority case has a default, also a full one
# (no tool checks it: Verible's case-missing-default skips unique, Verilator
# and slang only flag values no item covers); unique0 has none
tok = re.compile(r'\b(?:(unique0|unique|priority)\s+)?(case[zx]?|endcase|default)\b|([{}])')
blank = re.compile(r'"(?:\\.|[^"\\\n])*"|//[^\n]*|/\*.*?\*/', re.S)
for f in files:
    if f.endswith('.v'):  # the stubs
        continue
    # strings and comments blanked, newlines kept, so line numbers stay
    t = blank.sub(lambda m: re.sub(r'[^\n]', ' ', m.group(0)), text[f])
    stack, braces = [], 0  # one [qualifier, line, brace depth, has default] per open case
    for m in tok.finditer(t):
        if m.group(3):
            braces += 1 if m.group(3) == '{' else -1
        elif m.group(2).startswith('case'):
            stack.append([m.group(1), t.count('\n', 0, m.start()) + 1, braces, False])
        elif m.group(2) == 'default':
            # a case label, not '{default: ...} in an assignment pattern
            if stack and stack[-1][2] == braces:
                stack[-1][3] = True
        elif stack:
            q, n, _, has = stack.pop()
            if q in ('unique', 'priority') and not has:
                print(f'{f}:{n}: {q} case without default')
    for q, n, _, _ in stack:
        print(f'{f}:{n}: case without endcase (an `ifdef around case or endcase?)')
EOF
  local rc=$?
  [ $rc -eq 0 ] || { failed tags "exit $rc"; return; }
  found tags < tags.log
}

run_verilator() {
  have "$VERILATOR" || { skip verilator "$VERILATOR not found"; return; }
  bb || { skip verilator "no GateMate stubs (yosys-config)"; return; }
  cat > waive.vlt <<'VLT'
`verilator_config
lint_off -file "*bb.v"
lint_off -file "*ccfpga_serdes.SYNTH.sv"
VLT
  : > verilator.log
  local rc=0
  for d in "${DESIGNS[@]}"; do
    "$VERILATOR" --lint-only -Wall -Wno-fatal --timing --top-module ${d%%:*} -DSYNTHESIS \
      waive.vlt bb.v ${d#*:} >> verilator.log 2>&1 || rc=$?
  done
  found verilator < <(grep -E '^%(Warning|Error)' verilator.log)
  exit_check verilator $rc
}

run_yosys() {
  have "$YOSYS" || { skip yosys "$YOSYS not found"; return; }
  bb || { skip yosys "no GateMate stubs"; return; }
  : > yosys.log
  local rc=0
  for d in "${DESIGNS[@]}"; do
    "$YOSYS" $YOSYS_ARGS -q -l yosys.one.log -p "read_slang -D SYNTHESIS --top ${d%%:*} bb.v ${d#*:}; \
        hierarchy -check -top ${d%%:*}; proc; check -nolatches -initdrv" >/dev/null 2>&1 || rc=$?
    cat yosys.one.log >> yosys.log
  done
  if [ $rc -ne 0 ] || [ "$(grep -c 'Executing CHECK pass' yosys.log)" -lt ${#DESIGNS[@]} ]; then
    failed yosys "exit $rc, CHECK pass not reached for every design"; return
  fi
  # read_slang's own warnings are the slang phase's business; take check's
  found yosys < <(awk '/Executing CHECK pass/ { c = 1 } c && /^Warning:/' yosys.log)
}

# Our rule: every control flop and flag has a reset; data and address flops
# need none. A flop with no reset that reaches an enable, a select or a reset
# starts at X in a 4-state simulator and can lock the design up (eduBOS5
# dmem_vld). One finding per flop, at its source line; the rules are in
# run-lint-reset.py.
run_reset() {
  have "$YOSYS" || { skip reset "$YOSYS not found"; return; }
  bb || { skip reset "no GateMate stubs"; return; }
  : > reset.log; : > reset.out
  local rc=0 n=0
  for d in "${DESIGNS[@]}"; do
    n=$((n + 1))
    "$YOSYS" $YOSYS_ARGS -q -l reset.one.log -p "read_slang -D SYNTHESIS --top ${d%%:*} bb.v ${d#*:};         hierarchy -check -top ${d%%:*}; proc; write_json init.$n.json; flatten; opt_expr; opt_clean; opt_dff; opt_clean;         write_json reset.$n.json" >/dev/null 2>&1 || rc=$?
    cat reset.one.log >> reset.log
    [ $rc -eq 0 ] && [ -s reset.$n.json ] || { failed reset "top ${d%%:*}: exit $rc, no netlist"; return; }
    "$PYTHON" "$HERE/run-lint-reset.py" reset.$n.json >> reset.out 2>> reset.log ||
      { failed reset "top ${d%%:*}: netlist check failed"; return; }
  done
  # eduBOS5 alone with the options no SoC build sets: RV32M (in RTL) and the
  # counters
  "$YOSYS" $YOSYS_ARGS -q -l reset.cpu.log -p "read_slang --top edubos5 -G USE_HW_MUL=1 -G EN_COUNTERS=1 \
      $(echo $EDUBOS5_SV); hierarchy -check -top edubos5; proc; flatten; opt_expr; opt_clean; opt_dff; opt_clean; \
      write_json reset.cpu.json" >/dev/null 2>&1 || rc=$?
  cat reset.cpu.log >> reset.log
  [ $rc -eq 0 ] && [ -s reset.cpu.json ] || { failed reset "eduBOS5 RV32M: exit $rc, no netlist"; return; }
  "$PYTHON" "$HERE/run-lint-reset.py" reset.cpu.json >> reset.out 2>> reset.log ||
    { failed reset "eduBOS5 RV32M: netlist check failed"; return; }
  found reset < <(sort -u reset.out)
}

# Our rule: no initial value on an output port or a signal; a flop starts from
# its reset (RTL-CODING-RULES.md). Uses the netlist after proc that the reset
# phase writes when this run made one; the rules are in run-lint-init.py
run_init() {
  have "$YOSYS" || { skip init "$YOSYS not found"; return; }
  bb || { skip init "no GateMate stubs"; return; }
  : > init.log; : > init.out
  local rc n=0
  for d in "${CHIP_DESIGNS[@]}"; do
    n=$((n + 1))
    if [[ " $PHASES " != *" reset "* ]] || [ ! -s init.$n.json ]; then
      "$YOSYS" $YOSYS_ARGS -q -l init.one.log -p "read_slang -D SYNTHESIS --top ${d%%:*} bb.v ${d#*:}; \
          hierarchy -check -top ${d%%:*}; proc; write_json init.$n.json" >/dev/null 2>&1
      rc=$?
      cat init.one.log >> init.log
      [ $rc -eq 0 ] && [ -s init.$n.json ] || { failed init "top ${d%%:*}: exit $rc, no netlist"; return; }
    fi
    "$PYTHON" "$HERE/run-lint-init.py" init.$n.json >> init.out 2>> init.log ||
      { failed init "top ${d%%:*}: netlist check failed"; return; }
  done
  found init < <(sed -E 's#^(\.\./)+[^ ]*/(1\.hw|2\.sim)/#\2/#' init.out | sort -u)
}

# A memory mapped to block RAM must need no read-first or transparency logic:
# GateMate block RAM has neither, and Yosys builds them in fabric, saying so
# only in its debug log. synth_gatemate up to its memory mapping, a dump of
# the memories (their size), then the mapping under debug. One finding per
# memory, at its source line; the rules are in run-lint-ram.py
run_ram() {
  have "$YOSYS" || { skip ram "$YOSYS not found"; return; }
  bb || { skip ram "no GateMate stubs"; return; }
  : > ram.log; : > ram.out
  local rc t
  for d in "${CHIP_DESIGNS[@]}"; do
    t=${d%%:*}
    "$YOSYS" $YOSYS_ARGS -q -l ram.$t.log -p "read_slang -D SYNTHESIS --top $t bb.v ${d#*:}; \
        hierarchy -check -top $t; proc; flatten; write_json ram.$t.json; \
        synth_gatemate -top $t -noiopad -run begin:map_bram; tee -q -o ram.$t.mem dump t:\$mem_v2; \
        debug synth_gatemate -top $t -noiopad -run map_bram:map_ffram" >/dev/null 2>&1
    rc=$?
    cat ram.$t.log >> ram.log
    [ $rc -eq 0 ] && [ -s ram.$t.json ] && [ -e ram.$t.mem ] && grep -q 'Executing MEMORY_LIBMAP' ram.$t.log ||
      { failed ram "top $t: exit $rc, memory_libmap not reached"; return; }
    "$PYTHON" "$HERE/run-lint-ram.py" ram.$t.log ram.$t.json ram.$t.mem >> ram.out 2>> ram.log ||
      { failed ram "top $t: log check failed"; return; }
  done
  found ram < <(sed -E 's#^(\.\./)+[^ ]*/(1\.hw|2\.sim)/#\2/#' ram.out | sort -u)
}

run_slang() {
  have "$YOSYS" || { skip slang "$YOSYS not found"; return; }
  bb || { skip slang "no GateMate stubs"; return; }
  : > slang.log
  local rc=0
  for d in "${DESIGNS[@]}"; do
    "$YOSYS" $YOSYS_ARGS -q -l slang.one.log \
        -p "read_slang -D SYNTHESIS --top ${d%%:*} -Wextra bb.v ${d#*:}" >/dev/null 2>&1 || rc=$?
    cat slang.one.log >> slang.log
  done
  if grep -q '^ERROR' slang.log; then
    RESULT[slang]="error, see $W/slang.log"; echo "-- slang: error"; return
  fi
  # the yosys-slang plugin prints "file:line: Warning:", the built-in read_slang
  # "file:line:col: warning:"; bring both to the second form so the waivers
  # match either. Paths come relative to the work directory, after any ../
  found slang < <(sed -E 's#^(\.\./)+[^ ]*/(1\.hw|2\.sim)/#\2/#;
                          s/^([^ :]+:[0-9]+): Warning:/\1:0: warning:/;
                          s/^([^ :]+:[0-9]+): Error:/\1:0: error:/' slang.log |
                  grep -E 'warning:|error:' | grep -v -E '^bb\.v')
  exit_check slang $rc
}

run_verible() {
  have "$VERIBLE" || { skip verible "$VERIBLE not found"; return; }
  cp "$HERE/run-lint.verible" .
  "$VERIBLE" --rules_config=run-lint.verible $OWN > verible.log 2>&1
  local rc=$?
  [ $rc -le 1 ] || { failed verible "exit $rc"; return; }
  found verible < <(grep -E ':[0-9]+:[0-9]+' verible.log)
  exit_check verible $rc
}

for ph in $PHASES; do
  case $ph in
    tags|verilator|yosys|reset|init|ram|slang|verible) echo "== $ph"; run_$ph ;;
    *) echo "unknown phase: $ph ($PHASE_NAMES)"; exit 2 ;;
  esac
done

echo; echo "== summary  ($W)"
FAIL=0
for ph in $PHASES; do
  printf '  %-10s %s\n' "$ph" "${RESULT[$ph]}"
  case ${RESULT[$ph]} in skipped*|"0 finding"*) ;; *) FAIL=1 ;; esac
done
exit $FAIL

# -----------------------------------------------------------------------------
# Project:     openCologne
# Description: NLnet-sponsored open-source design ware for GateMate
# -----------------------------------------------------------------------------
