#!/usr/bin/env bash
# Turn the SystemVerilog in src/sv/ into one plain-Verilog file, src/project.v, for the chip tools.
# Needs sv2v (https://github.com/zachjs/sv2v). The gds workflow downloads it and runs this first.
set -euo pipefail
cd "$(dirname "$0")"
SV2V=${SV2V:-sv2v}
"$SV2V" sv/gpu_pkg.sv $(ls sv/*.sv | grep -v gpu_pkg.sv) > project.v
echo "wrote src/project.v ($(grep -c '^module' project.v) modules)"
