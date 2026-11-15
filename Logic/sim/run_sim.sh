#!/bin/bash
# Run the FATGARY testbench with ISim from Xilinx ISE 14.7 (docker image if
# ISE is not installed).
#   ./run_sim.sh [generic=value ...]
# Example: ./run_sim.sh TCLK_NS=60
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
if ! command -v fuse >/dev/null 2>&1; then
    image=${ISE_IMAGE:-ise-14-7:latest}
    logic=$(cd "$here/.." && pwd)
    exec docker run --rm --platform linux/amd64 -e ISE_ENABLE_GUI=0 -e VCD_NS \
        -v "$logic:/build" -w /build/sim "$image" ./run_sim.sh "$@"
fi
gen=()
for g in "$@"; do gen+=(-generic_top "$g"); done
work=$(mktemp -d)
cp "$here/../FATGARY.vhd" "$here/tb_fatgary.vhd" "$work/"
cd "$work"
vhpcomp -work work FATGARY.vhd tb_fatgary.vhd > comp.log 2>&1 || { grep -E 'ERROR|Error' comp.log; exit 1; }
fuse -top work.tb_fatgary "${gen[@]}" -o tb.exe > fuse.log 2>&1 || { grep -E 'ERROR|Error' fuse.log; exit 1; }
if [[ -n ${VCD_NS:-} ]]; then   # dump the first VCD_NS ns to sim/rtl.vcd
    printf 'vcd dumpfile rtl.vcd\nvcd dumpvars -m /tb_fatgary -l 2\nrun %s ns\nvcd dumpflush\nquit\n' "$VCD_NS" > run.tcl
else
    printf 'run all\nquit\n' > run.tcl
fi
./tb.exe -tclbatch run.tcl > sim.log 2>&1 || true
grep -E "ERROR|MARGIN|TB RESULT" sim.log | grep -v Security | sed -e 's/^at [0-9.]* [a-z]*(.*): //' -e 's/^at [0-9]* [a-z]*: //' | uniq -c | sed 's/^ *1 //'
if [[ -n ${VCD_NS:-} ]]; then cp rtl.vcd "$here/"; fi
if grep -q 'TB RESULT: PASS' sim.log && ! grep -v Security sim.log | grep -q 'ERROR'; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; exit 1; fi
