#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
iverilog -g2012 -DMISTER_CHAMELEON96 -s tb_video -o "$work/video" \
    sim/ch96/tb_video.sv rtl/ch96/iici_ddr.sv rtl/iici_{mdu,rbv}.v
vvp "$work/video"
