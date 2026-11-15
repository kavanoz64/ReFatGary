#!/bin/bash
# Post-fit timing simulation: runs tb_fatgary.vhd against the fitted netlist
# with worst-case (max) delays from the SDF.
#
#   ./run_postfit.sh [generic=value ...]
#
# Generics go to the testbench (TCLK_NS, TD_NS, ...). FAST_STERM and ROMY are
# generics of FATGARY as well and are also used for the fit.
#
# The real netlist counts 18 ms between time base pulses, so RESET alone takes
# 0.3 s of simulated time. The script therefore fits the same source and pin
# file again with a time base of 2**SIM_TBASE C1 clocks (default 2, into
# build_sim*/) and simulates that. FATGARY.jed is not touched.
#
# The free ISim slows down a lot for a netlist of this size; a run takes about
# 20 minutes. FIT_OPTS="-optimize density -inputs 36 -pterms 20" gives a
# smaller netlist that simulates in under a minute, but it is not the fit of
# FATGARY.jed (one more logic level in some paths).
#
# SKIP_FIT=1 reuses the fit of the last run with the same FATGARY generics,
# for several runs that only differ in the testbench (they can then run in
# parallel).
#
# REAL=1 simulates the netlist in build/ (run ../build.sh first) with the real
# time base. That takes days; it is only useful with VCD_NS to look at the
# first part of the power-up.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
if ! command -v fuse >/dev/null 2>&1; then
    image=${ISE_IMAGE:-ise-14-7:latest}
    logic=$(cd "$here/.." && pwd)
    exec docker run --rm --platform linux/amd64 -e ISE_ENABLE_GUI=0 -e VCD_NS -e REAL -e SIM_TBASE -e FIT_OPTS -e SKIP_FIT \
        -v "$logic:/build" -w /build/sim "$image" ./run_postfit.sh "$@"
fi
top=FATGARY
gen=()
if [[ -n ${REAL:-} ]]; then
    bld="$here/../build"
    [[ -f $bld/$top.vm6 ]] || { echo "run ../build.sh first" >&2; exit 1; }
    gen+=(-generic_top TBASE_BITS=16)
else
    tbits=${SIM_TBASE:-2}
    fitgen=(TBASE_BITS=$tbits)
    dir=build_sim
    for g in "$@"; do
        case $g in FAST_STERM=*|ROMY=*) fitgen+=("$g"); dir+="_${g//=/_}";; esac
    done
    bld="$here/../$dir"
    if [[ -z ${SKIP_FIT:-} || ! -f $bld/$top.vm6 ]]; then
        ( cd "$here/.." && flock . env BUILD_DIR=$dir ./build.sh "${fitgen[@]}" ) | grep -E '^(WARNING|ERROR)|Macrocells|/144' || true
    fi
    gen+=(-generic_top TBASE_BITS=$tbits)
fi
for g in "$@"; do gen+=(-generic_top "$g"); done
work=$(mktemp -d)
# (one at a time: parallel runs share the build directory)
( cd "$bld" && flock . sh -c "tsim -intstyle silent $top $top.nga > /dev/null &&
  netgen -intstyle silent -ofmt vhdl -sim -w $top.nga '$work/${top}_timesim.vhd' > /dev/null" )
cp "$here/tb_fatgary.vhd" "$work/"
cd "$work"
# the fitted netlist drops the unused ports; wrap it in the full entity
sed -i -e "s/^entity $top is/entity ${top}_fit is/" -e "s/^end $top;/end ${top}_fit;/" \
       -e "s/^architecture STRUCTURE of $top is/architecture STRUCTURE of ${top}_fit is/" ${top}_timesim.vhd
# instance names ending in "_" are extended identifiers in VHDL but plain in
# the SDF, so ISim cannot match them; give them a legal name in both files
perl -pi -e 's/^(\s+)\\(\w+_)\\ : X_/$1$2x : X_/' ${top}_timesim.vhd
perl -pi -e 's/\(INSTANCE (\w+_)\)/(INSTANCE $1x)/' ${top}_timesim.sdf
# The CPLD preloads every register at power-up. netgen only models that (the
# PRLD pulse) for registers that also have a set or reset term; give the
# others their preload too, or counters without a reset stay unknown forever.
perl -0pi -e 's{(: X_FF\s+generic map\(\s+INIT => \x27([01])\x27\s+\)\s+port map \((?:(?!\);).)*?)SET => Gnd_(\d+),(\s+)RST => Gnd_\d+,}{$1 . ($2 eq "1" ? "SET => PRLD,${4}RST => Gnd_$3," : "SET => Gnd_$3,${4}RST => PRLD,")}gse' ${top}_timesim.vhd
# Several clock domains meet in Gary (CPU clock, chip bus clocks, 28M / 4), so
# flip-flops that take a signal from another domain see setup and hold
# violations. Report them, but let the flip-flop take the new value instead of
# turning unknown (a real one settles on 0 or 1). The list of violating
# flip-flops is checked against ALLOWED below.
perl -0pi -e 's{(: X_FF\s+generic map\(\s+INIT => \x27[01]\x27)}{$1,\n      XON => false}g' ${top}_timesim.vhd
cat > wrap.vhd <<'WRAP'
library IEEE; use IEEE.STD_LOGIC_1164.ALL;
entity FATGARY is
    Generic ( TBASE_BITS : integer := 16; FAST_STERM : boolean := false; ROMY : integer := 0 );
                                                -- fixed at build time, ignored here
    Port ( CPUCLK, CLK90, C28M, C7M, nCDAC, C1, C3, XCLK, nXCLKE : in std_logic;
           AGCLK : out std_logic;
           AU : inout std_logic_vector(31 downto 24); AM : in std_logic_vector(23 downto 12);
           AL : in std_logic_vector(1 downto 0); FC : in std_logic_vector(2 downto 0);
           SIZ : in std_logic_vector(1 downto 0); nAS, nDS, RW : in std_logic;
           D31 : inout std_logic; nBIGZ : in std_logic; nSTERM : out std_logic;
           nDSACK : out std_logic_vector(1 downto 0); nBERR, nCIIN, nAVEC : out std_logic;
           OVL : in std_logic; ROMJP : in std_logic_vector(1 downto 0);
           nROMOE, nFPU, nSLOT, nDMAC, nRTCRD, nRTCWR : out std_logic;
           nCIA : out std_logic_vector(1 downto 0); LADR, ECLK : out std_logic;
           nDBR : in std_logic; nBLS, nRAMEN, nREGEN, LCD, nOECD : out std_logic;
           nUUDS, nUMDS, nLMDS, nLLDS, nUDS, nLDS : out std_logic;
           nRESET : inout std_logic; nPWRUP, nKBCLK : in std_logic; nIENA : out std_logic;
           nTEST : in std_logic );
end FATGARY;
architecture wrap of FATGARY is
begin
    fit: entity work.FATGARY_fit port map (
        CPUCLK => CPUCLK, CLK90 => CLK90, C28M => C28M, C7M => C7M, nCDAC => nCDAC,
        C1 => C1, C3 => C3, XCLK => XCLK, nXCLKE => nXCLKE, AGCLK => AGCLK,
        AU => AU, AM => AM, AL => AL, FC => FC, SIZ => SIZ, nAS => nAS, nDS => nDS, RW => RW,
        D31 => D31, nBIGZ => nBIGZ, nSTERM => nSTERM, nDSACK => nDSACK, nBERR => nBERR,
        nCIIN => nCIIN, nAVEC => nAVEC, OVL => OVL, ROMJP => ROMJP, nROMOE => nROMOE,
        nFPU => nFPU, nSLOT => nSLOT, nDMAC => nDMAC, nRTCRD => nRTCRD, nRTCWR => nRTCWR,
        nCIA => nCIA, LADR => LADR, ECLK => ECLK, nDBR => nDBR, nBLS => nBLS,
        nRAMEN => nRAMEN, nREGEN => nREGEN, LCD => LCD, nOECD => nOECD, nUUDS => nUUDS,
        nUMDS => nUMDS, nLMDS => nLMDS, nLLDS => nLLDS, nUDS => nUDS, nLDS => nLDS,
        nRESET => nRESET, nPWRUP => nPWRUP, nKBCLK => nKBCLK, nIENA => nIENA);
end wrap;
WRAP
vhpcomp -work work ${top}_timesim.vhd wrap.vhd tb_fatgary.vhd > comp.log 2>&1 || { grep -E 'ERROR' comp.log; exit 1; }
fuse -top work.tb_fatgary -L simprim "${gen[@]}" -o tb.exe > fuse.log 2>&1 || { grep -E 'ERROR' fuse.log; exit 1; }
if [[ -n ${VCD_NS:-} ]]; then   # dump the top level signals to sim/postfit.vcd
    printf 'vcd dumpfile postfit.vcd\nvcd dumpvars -m /tb_fatgary -l 1\nvcd dumpvars -m /tb_fatgary/dut/fit -l 1\nrun %s ns\nvcd dumpflush\nquit\n' "$VCD_NS" > run.tcl
else
    printf 'run all\nquit\n' > run.tcl
fi
./tb.exe -sdfmax /tb_fatgary/dut/fit="$work/${top}_timesim.sdf" -tclbatch run.tcl > sim.log 2>&1 || true
# Setup and hold violations: expected on the flip-flops that take a signal
# from another clock domain (see above), and on anything in the first 100 ns
# while the inputs settle. regsr_0 is one of them: the 68030 may assert AS and
# DS as late as 2 ns before the clock edge that samples them. Any other
# violation is an error.
ALLOWED='chipram|chipreg|int_cia_[01]|rtcsel|to_s|rst_s|rst_req0|rom_rst_n|rtc_rst_n|lrw|avecsr_0|regsr_0'
grep -i 'VIOLATION' sim.log | sed -e 's/^at \([0-9]*\) ps.*Instance \/tb_fatgary\/dut\/fit\/\([A-Za-z0-9_]*\)_REG\/.*X_FF \(.*\) VIOLATION.*/\1 \2 \3/' > viol.txt || true
awk -v ok="^($ALLOWED)$" '$1 >= 100000 && $2 !~ ok' viol.txt > viol_bad.txt
grep -E 'ERROR|MARGIN|TB RESULT' sim.log | grep -v Security \
    | sed -e 's/^at [0-9.]* [a-z]*(.*): //' -e 's/^at [0-9]* [a-z]*: //' -e 's/ (\/tb_fatgary\/)//' | uniq -c | sed 's/^ *1 //'
echo "setup/hold violations on clock domain crossings (expected):"
awk -v ok="^($ALLOWED)$" '$1 >= 100000 && $2 ~ ok {print "  " $2}' viol.txt | sort | uniq -c
if [[ -s viol_bad.txt ]]; then
    echo "ERROR: unexpected setup/hold violations:"
    awk '{print "  " $2 " " $3 " " $4 " at " $1 " ps"}' viol_bad.txt | sort | uniq -c | head -40
fi
if [[ -n ${VCD_NS:-} ]]; then cp postfit.vcd "$here/"; fi
if grep -q 'TB RESULT: PASS' sim.log && ! grep -v Security sim.log | grep -q 'ERROR' && [[ ! -s viol_bad.txt ]]; then
    echo "RESULT: PASS"
else
    echo "RESULT: FAIL"; exit 1
fi
