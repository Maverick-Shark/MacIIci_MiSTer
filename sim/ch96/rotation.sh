#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
# Reuse the behavioral FIFO and external memory models from the boot test.
iverilog -g2012 -s tb_rotation -o "$work/rotation" sim/ch96/{boot,tb_rotation}.sv \
    rtl/iici_rotate.v rtl/ch96/iici_{ddr,psram}.sv
vvp "$work/rotation"
