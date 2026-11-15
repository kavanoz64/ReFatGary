# ReFatGary

ReFatGary replaces Fat Gary, the system controller gate array of the Amiga
3000 and Amiga 4000 (Commodore part 390540-02). It is a small board built
around a Xilinx XC95144XL CPLD. A PLCC-84 plug on its bottom side goes into
the Gary socket on the mainboard.

The board is the ReRamsey v2 board with the plug pins rewired for Fat Gary. The gateware is a translation of the
Commodore gate array schematic (`Docs/FatGary.pdf`) into VHDL.

**Status:** the gateware fits the CPLD (137 of 144 macrocells). It passes the
simulation of the VHDL and a timing simulation of the fitted CPLD with a
16 MHz and a 25 MHz CPU clock, and with a build option also at 33 MHz. KiCad's electrical rule check is clean, and its
design rule check reports only what it also reports for the ReRamsey v2 board.
Neither the board nor the gateware has been tested in a machine yet.

## Features

ReFatGary follows the Commodore Fat Gary specification (390540-02, in
`Docs/`):

- address decoding for ROM, chip RAM, chip registers, the 8520s, the real
  time clock, the FPU, the SCSI/DMA controller and the local bus slot;
- ROM cycles with STERM, 5 to 8 clocks, set by the ROM speed jumpers;
- chip RAM and chip register cycles on the chip bus (RAMEN, REGEN, LCD, OECD,
  BLS, DSACK);
- 8520 and real time clock cycles, ECLK generation;
- data strobes for 32 bit and 16 bit ports;
- bus timeout with DSACK (32 C1 clocks, 9 µs) or BERR (about 290 ms);
- autovector (AVEC) for interrupt acknowledge cycles;
- reset after power-up and from the keyboard, each about 290 ms long;
- interrupt enable bit (IENA);
- AGCLK from the 28 MHz oscillator or the genlock clock;
- A31..A24 driven low while BIGZ is low.

### Differences to the gate array

Logic:

- The production test logic is left out. The *TEST pin is ignored.
- *RESET is also driven low directly while *PWRUP is low. The gate array
  needs two CDAC clocks first.
- A ROM cycle only starts while *AS is low. The gate array starts it on the
  sampled *AS alone and relies on the hold time of its flip-flops.
- All flip-flops power up in a defined state, with *RESET low.
- The 18 ms time base is a synchronous counter, not a ripple counter.

Electrical:

- Outputs swing to 3.3 V. Inputs are 5 V tolerant.
- All outputs sink 8 mA and source 4 mA.
- *PWRUP has no Schmitt trigger.
- The delays are different: at most 20 ns from pin to pin, where the
  specification allows 30 ns.

Where the schematic and the text of the specification disagree, ReFatGary
follows the schematic:

- the real time clock is selected at `$DC0000`-`$DC7FFF`;
- AVEC comes four C1 clocks after the start of the interrupt acknowledge cycle;
- chip RAM inhibits the cache for data accesses only;
- reset and the BERR timeout last 16 time base pulses, about 290 ms;
- a keyboard reset starts after *KBCLK was low for three time base pulses,
  37 to 55 ms.

The build options `ROMY` and `FAST_STERM` add to this list; see below.

### Registers

All registers use bit 7 of the byte, which is D31 on the bus.

| Address | Read | Write |
|---------|------|-------|
| `$00DE0000` | 1 = a bus timeout happened; the read clears it | timeout mode: 0 = DSACK (after reset), 1 = BERR |
| `$00DE0001` | timeout disable | 1 = no bus timeout; 0 after reset |
| `$00DE0002` | 1 = power was cycled | written by software, usually 0 |
| `$00DF8000`-`$00DFBFFF` | interrupt enable (bit 15 of the word) | 0 = all interrupts off; 1 after reset |

The registers at `$00DE000x` repeat every four bytes up to `$00DE7FFF`.
`$00DE0003` and `$00DE0043` belong to RAMSEY; Gary only ends those cycles.

## Board

The board is in `KiCAD/` (KiCad 10). It uses the parts and the placement of
ReRamsey v2. The differences:

- Fat Gary has its ground pins on PLCC pins 1, 17, 34 and 51, RAMSEY on 14, 28,
  56 and 70. The +5 V pins (42 and 84) are the same.
- Five signals have new tracks: A20, SIZ1, A13, PWRUP and CLK90. All others
  use the tracks of ReRamsey v2 with a different CPLD pin function.
- CLK90 goes through the test pad TP1.
- R1 is not fitted. Its pads are connected to the two spare CPLD pins P20 and
  P22.

**A ReRamsey board cannot be used as a ReFatGary, and the other way round.**
The ground pins of one are signals of the other.

It measures 39.2 × 41.45 mm and is a standard 2-layer PCB:
- 1.6 mm thick;
- 0.15 mm minimum track width and spacing;
- 0.3 mm minimum drill, with 0.6 mm vias.

There are no production files in the repository. Plot the Gerber and drill
files from `KiCAD/ReFatGary.kicad_pcb`.

### Parts

| Ref | Part | Package |
|-----|------|---------|
| IC2 | Xilinx XC95144XL-10TQ100 | TQFP-100 |
| IC3 | LD1117AS33 (3.3 V regulator) | SOT-223 |
| C1, C3 | 10 µF | 0805 |
| C2 | 100 nF | 0805 |
| C4–C7 | 100 nF | 0603 |
| RN1 | 4.7 kΩ resistor array (JTAG) | 4×0603 |
| IC1 | PLCC-84 plug, see below | |
| R1 | not fitted | 0603 |
| J1 | not fitted, for pogo pins; a 1×6 2.54 mm header also fits | |
| TP1 | test pad on CLK90, nothing to fit | |

### The plug

The board is soldered onto a PLCC-84 plug. You can print one using
[PLCCplug](https://github.com/reinauer/PLCCplug), which also lists the four
21-pin 1.27 mm right-angle headers it needs. The plug pads are on the bottom
side of the board.

The J1 edge of the board is the pin 1 side of the plug. When you insert the
board, its chamfered corner goes over the chamfered corner of the Gary
socket.

## Programming

J1 is a row of six pads at 2.54 mm pitch on the edge of the board, made for
pogo pins:

| Pin | 1 | 2 | 3 | 4 | 5 | 6 |
|-----|---|---|---|---|---|---|
| Signal | TMS | TDI | TDO | TCK | GND | 3V3 |

Pin 1 is the square pad, marked with a triangle on the silkscreen.

1. Plug the board into the Amiga.
2. Switch the Amiga on. This powers the CPLD.
3. Program `Logic/FATGARY.jed` with a JTAG cable that works at 3.3 V, for
   example a Xilinx Platform Cable with iMPACT, or xc3sprog.

Pin 6 is the 3.3 V reference for the programmer. Do not feed power into it.

The Amiga does not start until the CPLD is programmed.

## Building the firmware

`Logic/FATGARY.jed` is built from `Logic/FATGARY.vhd` and the pin file
`Logic/FATGARY.ucf` with Xilinx ISE 14.7:

```sh
cd Logic
./build.sh
```

`build.sh` runs the ISE project `ReFatGary.xise`. All synthesis and fitter
settings are in this project file, so opening it in the ISE GUI and running
"Implement Design" gives the same JED file. Change settings there, not in the
script.

If ISE is not installed, `build.sh` runs it in a docker image instead. Set
`ISE_IMAGE` to choose the image (default: `ise-14-7:latest`).

### Options

`FATGARY.jed` is built without options. `build.sh` takes VHDL generics and
then writes `FATGARY_custom.jed` instead:

```sh
./build.sh ROMY=1                     # second ROM window for 1 MB ROMs
./build.sh FAST_STERM=true ROMY=1
PART=xc95144xl-7-TQ100 ./build.sh FAST_STERM=true
```

| Generic | Values | Effect |
|---------|--------|--------|
| `ROMY` | `0` (default) | Kickstart ROM only |
| | `1` | also selects the ROM at `$00E00000`-`$00E7FFFF`, for 1 MB ROMs |
| | `4` | also selects the ROM at `$01000000`-`$013FFFFF`, for 4 MB ROMs |
| `FAST_STERM` | `false` (default) | *STERM is held by a latch, as in the gate array |
| | `true` | *STERM is held by a flip-flop: 18.9 ns from CPUCLK instead of 26.6 ns |

`ROMY` does what the [ROMY](https://github.com/reinauer/amiga-romy) add-on
board does, without the board. The second window is a part of Gary's own ROM
select: it uses the ROM speed jumpers and *STERM like the Kickstart ROM. A
4 MB ROM still needs the ROM extender for its address lines. `ROMY` costs no
macrocells, `FAST_STERM` one.

`PART` selects the speed grade for the timing report (`build/FATGARY.tim`).
The CPLD itself can be a -10, -7 or -5: they have the same package, and the
fuse map of the JED file is the same for all three.

The pin file follows the board: every CPLD pin is given by the track that
leads to it. No signal is on a global clock pin of the CPLD, so all clocks
are product term clocks.

### Gateware

Like the gate array, the design has several clock domains, and every part
runs on the clock the gate array uses for it:

| Clock | Used for |
|-------|----------|
| CPUCLK, CLK90 | ROM cycle, register cycle, timeout synchronisers |
| 7M, C1, C3, *CDAC | chip bus cycle |
| 28M / 4 | ECLK, 8520 and real time clock cycles |
| C1 | autovector delay, 18 ms time base for reset and the BERR timeout |

The comments in `FATGARY.vhd` name the sheet of the schematic each part comes
from.

### Simulation

`Logic/sim` has a testbench with models of the 68030 bus and the Agnus clocks.
It checks the cycles against the timing diagrams of the specification.

```sh
cd Logic/sim
./run_sim.sh             # simulate the VHDL
./run_postfit.sh         # simulate the fitted CPLD with worst-case timing
```

Both take testbench generics, for example `./run_sim.sh TCLK_NS=60` for a
16 MHz CPU clock.

Reset alone takes 0.3 s with the real 18 ms time base, too long to simulate.
`run_sim.sh` uses a time base of 32 C1 clocks. `run_postfit.sh` fits the same
source and pin file again with a time base of 4 C1 clocks and simulates that;
it takes about 20 minutes, because the free ISim slows down for a netlist of
this size.

The timing simulation reports setup and hold violations on the flip-flops
that take a signal from another clock domain. The script lists them and fails
on a violation anywhere else.

### CPU clock

The timing simulation passes at 16 and 25 MHz, with *AS and the address 3 to
18 ns (25 MHz) and 5 to 25 ns (16 MHz) after the clock edge. *STERM is low at
most 26.6 ns after the rising edge of CPUCLK.

At 33 MHz that is too late for the CPU, and a ROM cycle takes one clock more
than the jumpers say. With `FAST_STERM=true` the delay is 18.9 ns, and the
timing simulation also passes at 33 MHz, with *AS and the address 4 to 12 ns
after the clock edge. A XC95144XL-7 brings the delay down to 15.9 ns.

ROM cycles are counted in clocks. At 33 MHz the 5 clock setting of the ROM
speed jumpers leaves the ROM 120 ns.

## Repository layout

| Directory | Contents |
|-----------|----------|
| `KiCAD/` | schematic, PCB and libraries |
| `Logic/` | gateware source, pin file, ISE project, JED file, build script |
| `Logic/sim/` | testbench and simulation scripts |
| `Docs/` | Fat Gary specification and gate array schematic |

## License

- Gateware (`Logic/`): [BSD-2-Clause](https://opensource.org/license/bsd-2-clause).
- Hardware (`KiCAD/`):
  [CERN-OHL-P-2.0](https://ohwr.org/cern_ohl_p_v2.txt).

Exceptions:
- `KiCAD/PLCCplug.3dshapes/PLCCplug-84pin.wrl` comes from
  [PLCCplug](https://github.com/reinauer/PLCCplug) and is licensed under
  [CC BY-SA 4.0](http://creativecommons.org/licenses/by-sa/4.0/).
- The documents in `Docs/` are reference material from Commodore and are not
  covered by these licenses.
