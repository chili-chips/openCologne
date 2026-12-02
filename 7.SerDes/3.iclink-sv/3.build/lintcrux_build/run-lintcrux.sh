#!/bin/bash
# SPDX-FileCopyrightText: 2026 Chili.CHIPS
#
# SPDX-License-Identifier: BSD-3-Clause
#
# LintCrux (https://lintcrux.app) over the 7.SerDes RTL: four engines in one
# run, their findings in one table, gated by a committed baseline.
#
#   verilator  Verilator --lint-only -Wall, with the waivers of run-lint.sh
#              (lintcrux.vlt)
#   verible    Verible with our rules (run-lint.verible, copied to
#              3.iclink-sv/.rules.verible_lint, which Verible finds)
#   slang      slang elaboration: strict IEEE 1800
#   svlint     the functional rules in 7.SerDes/.svlint.toml, no style rules
#
# What is linted: the project 7.SerDes/iclink-sv.lintcrux, what run-lint.sh
# lints: top (1.hw/top.filelist, which holds the SerWB link layer too) with
# the SerDes synthesis wrapper ccfpga_serdes.SYNTH.sv (submodule
# 1.openSERDES_BFM), and the simulation-only 8b/10b reference (2.sim), with
# SYNTHESIS defined and the GateMate primitives as black boxes. The project
# sits in 7.SerDes, the folder that holds both 3.iclink-sv and the
# submodule. The baseline, 7.SerDes/.lintcrux-baseline.json, is empty: the
# design has no findings, so with --fail-on-new-violations any finding fails
# the run (exit 2). Fix it, or waive it with its reason in lintcrux.vlt or
# .svlint.toml; do not baseline it. (Writing a baseline takes LintCrux Pro,
# which CI cannot run; the free lintcrux only reads one.)
#
# usage:  bash run-lintcrux.sh [lintcrux options]
#           (no options)                      the table, exit 0
#           --fail-on-new-violations          the CI gate
#           --sarif lint.sarif                SARIF 2.1.0 for code scanning
#           --engine slang                    one engine only (repeatable)
#
# Exit status is lintcrux's: 0 clean or no gate failed, 1 findings with
# --exit-code, 2 new findings with --fail-on-new-violations, 3 the run failed
# (an engine missing or broken, or the sourceFiles of iclink-sv.lintcrux not
# those of run-lint.sh: never a clean result), 64 a usage error.
#
# Tools: LINTCRUX (default lintcrux, the free open-core CLI), VERILATOR,
# VERIBLE (verible-verilog-lint), SLANG, SVLINT, YOSYS_CONFIG (for the
# GateMate primitive stubs), PYTHON. CI pins the versions
# (.github/workflows/lintcrux.yml): the baseline matches messages, so a
# different engine release can word a finding differently and make it new.
# Run with the same versions.
#
# Generated inputs go to 3.iclink-sv/3.build/lintcrux_build/generated (not
# tracked).

set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
SERDES=$(cd "$HERE/../../.." && pwd)
GEN=$HERE/generated
PROJECT=$SERDES/iclink-sv.lintcrux

LINTCRUX=${LINTCRUX:-lintcrux}
VERILATOR=${VERILATOR:-verilator}
VERIBLE=${VERIBLE:-verible-verilog-lint}
SLANG=${SLANG:-slang}
SVLINT=${SVLINT:-svlint}
YOSYS_CONFIG=${YOSYS_CONFIG:-yosys-config}
PYTHON=${PYTHON:-python3}

# LintCrux starts an engine by path: resolve each tool to an absolute one
abs() {
  local p
  p=$(command -v "$1" 2>/dev/null) || { echo "run-lintcrux.sh: $1 not found (set $2)" >&2; exit 3; }
  (cd "$(dirname "$p")" && echo "$(pwd -P)/$(basename "$p")")
}
LINTCRUX=$(abs "$LINTCRUX" LINTCRUX)
VERILATOR=$(abs "$VERILATOR" VERILATOR)
VERIBLE=$(abs "$VERIBLE" VERIBLE)
SLANG=$(abs "$SLANG" SLANG)
SVLINT=$(abs "$SVLINT" SVLINT)

# ---- the project's sources are run-lint.sh's ----------------------------------
# iclink-sv.lintcrux lists the RTL files by hand: they must be those of
# top.filelist, serwb.filelist, the SerDes wrapper and the 8b/10b reference
# (sources.sh), or a new file would go unlinted
. "$HERE/../sources.sh"
want=$(cd "$SERDES" && { design_rtl 3.iclink-sv/1.hw; serwb_rtl 3.iclink-sv/1.hw; ref_rtl 3.iclink-sv/2.sim
  echo 1.openSERDES_BFM/1.gatemate/1.model/ccfpga_serdes.SYNTH.sv; } | grep . | sort -u)
have=$("$PYTHON" -c 'import json, sys
for f in json.load(open(sys.argv[1]))["sourceFiles"]:
    if not f.startswith("3.iclink-sv/3.build/lintcrux_build/generated/"):
        print(f)' "$PROJECT" | sort -u)
if [ "$want" != "$have" ]; then
  echo "run-lintcrux.sh: the sourceFiles of iclink-sv.lintcrux differ from run-lint.sh's" \
    "(< missing, > extra):" >&2
  diff <(echo "$want") <(echo "$have") | grep '^[<>]' >&2
  exit 3
fi

rm -rf "$GEN"
mkdir -p "$GEN/bin"
# Verible finds the .rules.verible_lint nearest to each file: our rules for
# 3.iclink-sv, copied rather than linked (a Windows checkout turns a link
# into a text file); not tracked
cp "$HERE/../run-lint.verible" "$SERDES/3.iclink-sv/.rules.verible_lint"

# ---- black boxes: the GateMate primitives -------------------------------------
# the Yosys blackboxes, plus CC_BUFG, which Yosys has only as a simulation
# model (as run-lint.sh's bb)
{ cat "$("$YOSYS_CONFIG" --datdir)/gatemate/cells_bb.v"
  printf '(* blackbox *)\nmodule CC_BUFG (input I, output O);\nendmodule\n'
} > "$GEN/bb.v"
# generated stubs: Verible's style rules do not apply (it reads the
# .rules.verible_lint nearest to each file)
printf '%s\n' -explicit-parameter-storage-type -line-length -module-filename \
  -no-trailing-spaces -no-tabs -undersized-binary-literal > "$GEN/.rules.verible_lint"

# ---- what LintCrux 1.2 cannot take from the project file yet ------------------
# (https://github.com/Ferrite-Engineering/lintcrux/issues/55 and
# https://github.com/Ferrite-Engineering/lintcrux/issues/56)
# slang: absolute paths in its findings: slang runs in the folder of the
# first source, and a finding it reports as ../<file> would be dropped
cat > "$GEN/bin/slang" <<EOF
#!/bin/sh
[ "\$1" = --version ] && exec "$SLANG" "\$@"
exec "$SLANG" --diag-abs-paths "\$@"
EOF
# verible: run-lint.sh's verible phase lints our own RTL only; here the SerDes
# synthesis wrapper goes through it too, and its long lines are dropped (it is
# the submodule's, formatted there). (Verible's own --waiver_files rejects a
# rule that another file's rules config turns off.) Exit 1 with nothing left
# is a clean run
cat > "$GEN/bin/verible-verilog-lint" <<EOF
#!/bin/bash
[ "\$1" = --version ] && exec "$VERIBLE" "\$@"
out=\$("$VERIBLE" "\$@" 2>&1); rc=\$?
out=\$(printf '%s\n' "\$out" | grep -v -E \\
  -e '/ccfpga_serdes\.SYNTH\.sv:.*\[line-length\]\$')
[ -n "\$out" ] && printf '%s\n' "\$out"
[ \$rc -eq 1 ] && ! printf '%s\n' "\$out" | grep -q -E '\[[a-z-]+\]\$' && rc=0
exit \$rc
EOF
# svlint: sv-parser, its parser, takes IEEE 1800 Annex A to the letter:
# `inside` is not a constant_expression, so a generate if on `W inside {2, 4}`
# is a parse error (svlint#262, closed as invalid syntax), and exclude_paths
# in .svlint.toml does not hide one. These six files are left out of svlint
# until those checks are written as == comparisons; Verilator, slang and
# Verible still lint them
cat > "$GEN/bin/svlint" <<EOF
#!/bin/bash
[ "\$1" = --version ] && exec "$SVLINT" "\$@"
args=()
for a in "\$@"; do
  case \$a in
    */1.hw/iclink_serdes_gm.sv|*/1.hw/iclink_serwb_fifo.sv|*/1.hw/iclink_serwb_line.sv) ;;
    */1.hw/iclink_serwb_pump.sv|*/1.hw/iclink_serwb_rx.sv|*/1.hw/iclink_serwb_tx.sv) ;;
    *) args+=("\$a") ;;
  esac
done
exec "$SVLINT" "\${args[@]}"
EOF
chmod +x "$GEN/bin/slang" "$GEN/bin/verible-verilog-lint" "$GEN/bin/svlint"
# Verilator's waiver file by its absolute path: a relative one is looked up
# from the folder of the first source, not from the project's
"$PYTHON" - "$PROJECT" "$GEN/paths.lintcrux" <<'EOF'
import json, os, sys
project, dest = sys.argv[1:3]
opts = json.load(open(project))['perEngineOptions']
root = os.path.dirname(os.path.abspath(project))
vl = opts['verilator']
vl['waiverFiles'] = [os.path.join(root, f) for f in vl.get('waiverFiles', [])]
json.dump({'perEngineOptions': opts}, open(dest, 'w'), indent=2)
EOF

ENGINES="--verilator-path=$VERILATOR --verible-path=$GEN/bin/verible-verilog-lint --slang-path=$GEN/bin/slang
  --svlint-path=$GEN/bin/svlint --config=$GEN/paths.lintcrux"

cd "$SERDES"
exec "$LINTCRUX" $ENGINES "$@" "$PROJECT"

# -----------------------------------------------------------------------------
# Project:     openCologne
# Description: NLnet-sponsored open-source design ware for GateMate
# -----------------------------------------------------------------------------
