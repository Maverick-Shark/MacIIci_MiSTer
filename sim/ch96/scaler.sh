#!/usr/bin/env bash
# Synthesize the pinned VHDL scaler with the parameters used by this port.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=${1:-$(mktemp -d)}
mkdir -p "$work"
work=$(cd "$work" && pwd)
if [ "$#" = 0 ]; then trap 'rm -rf -- "$work"' EXIT; fi
# Catch drift between this simulation and the board shell. In particular
# the template's default 8 MiB slots would overlap IIci bank A.
if ! grep -Fq 'VERILOG_MACRO "MISTER_SMALL_VBUF=1"' MacIIci_ch96.qsf ||
   ! grep -Fq ".RAMBASE(32'h1E800000)" template/sys/sys_top.v ||
   ! grep -FA1 '`ifdef MISTER_SMALL_VBUF' template/sys/sys_top.v | grep -Fq ".RAMSIZE(32'h00200000)" ||
   ! grep -Fq ".format({1'b0,~iici_portrait})" rtl/ch96/prepare.tcl; then
    echo "Scaler settings changed. Review the IIci memory map and simulation." >&2
    exit 1
fi
ghdl synth --std=08 -frelaxed --latches --out=verilog \
    '-gRAMBASE=x"1E800000"' '-gRAMSIZE=x"00200000"' -gFRAC=8 -gN_DW=128 -gN_AW=28 \
    template/sys/ascal.vhd -e ascal > "$work/ascal.v"
verilator --cc --exe --build -j 1 --output-split 999999 --output-split-cfuncs 999999 \
    --top-module ascal --Mdir "$work/obj" -Wno-fatal -Wno-WIDTH \
    "$work/ascal.v" "$PWD/sim/ch96/scaler.cpp"
"$work/obj/Vascal"
