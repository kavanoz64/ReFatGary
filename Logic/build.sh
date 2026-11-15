#!/bin/bash
# Build the JED file for the ReFatGary board with Xilinx ISE 14.7.
#
#   ./build.sh                          FATGARY.jed, as shipped
#   ./build.sh FAST_STERM=true ROMY=1   FATGARY_custom.jed with these generics
#
# Sources: FATGARY.vhd and the pin file FATGARY.ucf. The fitter report is
# Logic/build/FATGARY.rpt. The generics are described in FATGARY.vhd.
#
# PART selects another speed grade, e.g. PART=xc95144xl-7-TQ100 (the JED file
# is the same; the timing report in build/FATGARY.tim is not).
# FIT_OPTS replaces the default fitter options, e.g.
#   FIT_OPTS="-optimize density -inputs 36 -pterms 20" ./build.sh
# BUILD_DIR selects another output directory; such a build writes no JED file
# to Logic/. sim/run_postfit.sh uses it to fit a variant with a short time base.
#
# ISE runs natively when xst is on the PATH; otherwise the script re-runs itself
# inside the ISE docker image ($ISE_IMAGE, default ise-14-7:latest).

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)

if ! command -v xst >/dev/null 2>&1; then
    image=${ISE_IMAGE:-ise-14-7:latest}
    exec docker run --rm --platform linux/amd64 -e ISE_ENABLE_GUI=0 \
        -e FIT_OPTS -e PART -e BUILD_DIR -v "$here:/build" -w /build "$image" ./build.sh "$@"
fi

part=${PART:-xc95144xl-10-TQ100}
top=FATGARY
generics="$*"
fit_opts=${FIT_OPTS:--optimize speed -inputs 54 -pterms 25}

out="$here/${BUILD_DIR:-build}"
rm -rf "$out"
mkdir -p "$out/xst/tmp"
cd "$out"

echo "vhdl work \"$here/$top.vhd\"" > $top.prj
cat > $top.xst <<EOF
set -tmpdir "xst/tmp"
set -xsthdpdir "xst"
run
-ifn $top.prj
-ifmt mixed
-ofn $top
-ofmt NGC
-p $part
-top $top
-opt_mode Area
-opt_level 1
-iuc NO
-keep_hierarchy Yes
-netlist_hierarchy As_Optimized
-rtlview No
-hierarchy_separator /
-bus_delimiter <>
-case Maintain
-verilog2001 YES
-fsm_extract NO
-safe_implementation No
-mux_extract Yes
-resource_sharing YES
-iobuf YES
-pld_mp YES
-pld_xp YES
-pld_ce YES
-wysiwyg NO
-equivalent_register_removal NO
EOF
if [[ -n $generics ]]; then echo "-generics {$generics}" >> $top.xst; fi
echo "=== synthesis"
xst -ifn $top.xst -ofn $top.syr > xst.log 2>&1 || { tail -40 xst.log; grep -E '^ERROR' $top.syr; exit 1; }
grep -E '^(WARNING|ERROR)' $top.syr | grep -v -E 'HDLCompilers:|Xst:2183|Xst:647|Xst:2170' || true

echo "=== translate"
ngdbuild -p $part -aul -uc "$here/$top.ucf" -intstyle silent $top.ngc $top.ngd > ngdbuild.log 2>&1 || { cat ngdbuild.log; exit 1; }

echo "=== fit ($fit_opts)"
# -nogclkopt/-nogsropt/-nogtsopt: the plug pins that happen to sit on the
# global clock, reset and output enable pins of the CPLD are ordinary signals.
cpldfit -intstyle silent -p $part -ofmt vhdl $fit_opts -htmlrpt -loc on \
    -slew fast -init low -unused float -power std -terminate keeper \
    -nogclkopt -nogsropt -nogtsopt $top.ngd > cpldfit.log 2>&1 || { tail -40 cpldfit.log; exit 1; }

echo "=== timing"
taengine -intstyle silent -f $top -l $top.tim > taengine.log 2>&1 || true

hprep6 -s IEEE1149 -n $top -i $top > hprep6.log 2>&1 || { cat hprep6.log; exit 1; }
jed=$top.jed
[[ -n $generics ]] && jed=${top}_custom.jed
if [[ -z ${BUILD_DIR:-} ]]; then cp $top.jed "$here/$jed"; fi

echo "=== resources"
sed -n '/Mapped Resource Summary/,/FB1/p' $top.rpt | sed -n '3,5p'
if [[ -z ${BUILD_DIR:-} ]]; then echo "=== done -> $jed ${generics:+($generics)}"; else echo "=== done in $BUILD_DIR ${generics:+($generics)}"; fi
