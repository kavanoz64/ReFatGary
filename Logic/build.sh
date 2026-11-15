#!/bin/bash
# Build the JED file for the ReFatGary board with Xilinx ISE 14.7.
#
#   ./build.sh                          FATGARY.jed, as shipped
#   ./build.sh FAST_STERM=true ROMY=1   FATGARY_custom.jed with these generics
#
# The script runs the ISE project ReFatGary.xise. The project names the
# sources (FATGARY.vhd and the pin file FATGARY.ucf) and holds all synthesis
# and fitter settings, so this script and the ISE GUI build the same JED file.
# To change a setting, change it in the project, not here. The generics are
# described in FATGARY.vhd. The fitter report is Logic/build/FATGARY.rpt.
#
# These change a setting for one build only:
# PART selects another speed grade, e.g. PART=xc95144xl-7-TQ100 (the JED file
# is the same; the timing report in build/FATGARY.tim is not).
# FIT_OPTS changes fitter settings (-optimize speed|density, -inputs N,
# -pterms N), e.g.
#   FIT_OPTS="-optimize density -inputs 36 -pterms 20" ./build.sh
# BUILD_DIR selects another output directory; such a build writes no JED file
# to Logic/. sim/run_postfit.sh uses it to fit a variant with a short time base.
#
# ISE works on a copy of the project in the output directory, so
# ReFatGary.xise stays as it is.
#
# ISE runs natively when xtclsh is on the PATH. Otherwise the script re-runs
# itself in the ISE container: with the xilinx launcher if that is on the PATH,
# else with docker and the image $ISE_IMAGE (default ise-14-7:latest).

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)

if ! command -v xtclsh >/dev/null 2>&1; then
    cd "$here"
    if command -v xilinx >/dev/null 2>&1; then
        exec xilinx env FIT_OPTS="${FIT_OPTS:-}" PART="${PART:-}" BUILD_DIR="${BUILD_DIR:-}" ./build.sh "$@"
    fi
    image=${ISE_IMAGE:-ise-14-7:latest}
    exec docker run --rm --platform linux/amd64 -e ISE_ENABLE_GUI=0 \
        -e FIT_OPTS -e PART -e BUILD_DIR -v "$here:/build" -w /build "$image" ./build.sh "$@"
fi

proj=ReFatGary.xise
top=FATGARY
generics="$*"

[[ -f $here/$proj ]] || { echo "no ISE project $here/$proj" >&2; exit 1; }
out="$here/${BUILD_DIR:-build}"
rm -rf "$out"
mkdir -p "$out"
cd "$out"

# a copy of the project (ISE rewrites it) next to links to its sources
cp "$here/$proj" .
for src in $(sed -n 's/.*<file xil_pn:name="\([^"]*\)".*/\1/p' "$proj"); do
    [[ -f $here/$src ]] || { echo "$proj: no source file $src" >&2; exit 1; }
    ln -s "../$src" "$src"
done

echo "=== implement $proj ${generics:+($generics)} ${PART:+$PART} ${FIT_OPTS:+($FIT_OPTS)}"
if ! xtclsh "$here/run_ise_project.tcl" "$proj" -generics "$generics" \
        -part "${PART:-}" -fit "${FIT_OPTS:-}" > ise.log 2>&1; then
    grep -E '^ERROR' ise.log || tail -40 ise.log
    exit 1
fi
grep -E '^(WARNING|ERROR)' $top.syr | grep -v -E 'HDLCompilers:|Xst:2183|Xst:647|Xst:2170' || true

echo "=== timing"
taengine -intstyle silent -f $top -l $top.tim > taengine.log 2>&1 || true

jed=$top.jed
[[ -n $generics ]] && jed=${top}_custom.jed
if [[ -z ${BUILD_DIR:-} ]]; then cp $top.jed "$here/$jed"; fi

echo "=== resources"
sed -n '/Mapped Resource Summary/,/FB1/p' $top.rpt | sed -n '3,5p'
if [[ -z ${BUILD_DIR:-} ]]; then echo "=== done -> $jed ${generics:+($generics)}"; else echo "=== done in $BUILD_DIR ${generics:+($generics)}"; fi
