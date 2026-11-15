----------------------------------------------------------------------------------
-- ReFatGary: Fat Gary (Amiga 3000 / 4000 system controller, Commodore part
-- 390540-02) in an XC95144XL
--
-- This is a translation of the Commodore gate array schematic (Docs/FatGary.pdf,
-- sheets 1 to 10) into VHDL. Names follow the schematic where that helps to
-- compare the two; active-low nets of the schematic are active-high signals
-- here unless the name starts with "n" or ends in "_n".
--
-- Like the original, the design is not synchronous to a single clock. Every
-- block runs on the clock the gate array uses for it:
--   CPUCLK, CLK90      ROM cycle, register cycle, bus timeout synchronisers
--   C7M, C1, C3, CDAC  chip bus cycle (chip RAM and chip registers)
--   CC7M               28M / 4, free running: ECLK, 8520 and RTC cycles
--   C1                 AVEC delay, 18 ms time base for reset and BERR timeout
--
-- Differences to the gate array:
--   * The production test logic is left out: the *TEST pin is ignored (it
--     selects C1 as time base in the gate array) and so is the counter reset
--     that the gate array derives from the phase of *CDAC against 7M.
--   * *RESET is also driven low directly while *PWRUP is low. The gate array
--     needs two CDAC clocks first.
--   * The 18 ms time base is a synchronous counter, not a ripple counter.
--   * The ROM cycle only starts while AS is low (see the ROM state machine).
-- The generics FAST_STERM and ROMY add more; both are off by default.
--   * All flip-flops power up in a defined state.
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity FATGARY is
    Generic (
        -- length of the time base counter: one pulse every 2**TBASE_BITS C1
        -- clocks (18 ms). Only the simulation uses a shorter one.
        TBASE_BITS : integer := 16;
        -- STERM enable from a flip-flop instead of the latch of the gate array:
        -- two logic levels instead of three from CPUCLK to STERM, for a
        -- 33 MHz CPU clock.
        FAST_STERM : boolean := false;
        -- Second ROM window, like the ROMY add-on board:
        --   0  none
        --   1  $00E00000-$00E7FFFF (1 MB ROMs)
        --   4  $01000000-$013FFFFF (4 MB ROMs, with the ROM extender)
        ROMY : integer := 0
    );
    Port (
        -- clocks
        CPUCLK  : in    std_logic;
        CLK90   : in    std_logic;                      -- CPUCLK shifted by 90 degrees
        C28M    : in    std_logic;                      -- 28 MHz oscillator
        C7M     : in    std_logic;
        nCDAC   : in    std_logic;
        C1      : in    std_logic;
        C3      : in    std_logic;
        XCLK    : in    std_logic;                      -- external (genlock) clock
        nXCLKE  : in    std_logic;                      -- low: AGCLK = XCLK
        AGCLK   : out   std_logic;                      -- 28 MHz to Agnus / Alice
        -- 68030 bus
        AU      : inout std_logic_vector(31 downto 24); -- A31..A24, driven low while nBIGZ is low
        AM      : in    std_logic_vector(23 downto 12); -- A23..A12
        AL      : in    std_logic_vector(1 downto 0);   -- A1, A0
        FC      : in    std_logic_vector(2 downto 0);
        SIZ     : in    std_logic_vector(1 downto 0);
        nAS     : in    std_logic;
        nDS     : in    std_logic;
        RW      : in    std_logic;
        D31     : inout std_logic;
        nBIGZ   : in    std_logic;
        nSTERM  : out   std_logic;                      -- open drain
        nDSACK  : out   std_logic_vector(1 downto 0);   -- open drain
        nBERR   : out   std_logic;                      -- open drain
        nCIIN   : out   std_logic;                      -- open drain
        nAVEC   : out   std_logic;                      -- open drain
        -- chip selects
        OVL     : in    std_logic;
        ROMJP   : in    std_logic_vector(1 downto 0);   -- ROM speed: 5 + ROMJP clocks
        nROMOE  : out   std_logic;
        nFPU    : out   std_logic;
        nSLOT   : out   std_logic;
        nDMAC   : out   std_logic;
        nRTCRD  : out   std_logic;
        nRTCWR  : out   std_logic;
        nCIA    : out   std_logic_vector(1 downto 0);
        LADR    : out   std_logic;
        ECLK    : out   std_logic;
        -- chip bus
        nDBR    : in    std_logic;                      -- low: Agnus needs the chip bus
        nBLS    : out   std_logic;
        nRAMEN  : out   std_logic;
        nREGEN  : out   std_logic;
        LCD     : out   std_logic;
        nOECD   : out   std_logic;
        -- data strobes
        nUUDS   : out   std_logic;
        nUMDS   : out   std_logic;
        nLMDS   : out   std_logic;
        nLLDS   : out   std_logic;
        nUDS    : out   std_logic;
        nLDS    : out   std_logic;
        -- reset and interrupts
        nRESET  : inout std_logic;                      -- open drain
        nPWRUP  : in    std_logic;
        nKBCLK  : in    std_logic;
        nIENA   : out   std_logic;
        nTEST   : in    std_logic                       -- not used
    );
end FATGARY;

architecture Behavioral of FATGARY is

    signal a : std_logic_vector(31 downto 0);
    signal as, ds, rst_n, cdac : std_logic;

    -- address decode (sheet 2)
    signal l00, dspace, xnfc, cpusp : std_logic;
    signal xxbf, xxd, xxc, cram, creg : std_logic;
    signal cia0_sel, cia1_sel, rtc_sel, dmac_sel, reg_sel, intreg, romsel : std_logic;
    signal r0_sel, r1_sel, r2_sel : std_logic;
    signal int_cia : std_logic_vector(1 downto 0) := "00";
    signal rtcsel, chipram, chipreg : std_logic := '0';

    -- ROM (sheet 3)
    signal qasd, stermq : std_logic := '0';
    signal rom_rst_n : std_logic := '0';
    signal romst : std_logic_vector(2 downto 0) := "111";
    signal sterm_act : std_logic := '0';
    signal d_sterm : std_logic;

    -- real time clock (sheet 4)
    signal rtc_rst_n : std_logic := '0';
    signal rtcst : std_logic_vector(2 downto 0) := "111";
    signal rtcdsack : std_logic := '0';
    signal rtc_rd : std_logic;

    -- 8520 interface and ECLK (sheet 5)
    signal cc7m_d0, ncc7m, cc7m : std_logic := '0';
    signal eclks : std_logic_vector(2 downto 0) := "111";
    signal eclk_i, cia_clk, ladr_i : std_logic := '0';
    signal eclk_nxt, s0, s1, s2 : std_logic;
    signal ext_cia : std_logic_vector(1 downto 0) := "00";
    signal ext_any, cia_cut : std_logic;
    signal lrw : std_logic := '1';
    signal ciadsk_ck, ciadsack : std_logic := '0';

    -- chip bus (sheet 6)
    signal go : std_logic := '0';
    signal goclk : std_logic;
    signal ramen_a, regen_a, ramen, regen, chip_en : std_logic;
    signal ramen_d, regen_d, ram_busy, reg_busy : std_logic := '0';
    signal cram_ck, creg_ck : std_logic;
    signal cramdsk, cregdsk : std_logic := '0';
    signal oe_r, oe_w, bls : std_logic;

    -- bus timeout and registers (sheet 8)
    signal to_div, to_s, to_clk : std_logic := '0';
    signal to_src : std_logic;
    signal tost : unsigned(3 downto 0) := "0000";
    signal timeout_n : std_logic := '1';
    signal ppto_n, pto_n : std_logic := '1';
    signal to_rst_n : std_logic := '0';
    signal to_flag, to_act : std_logic := '0';
    signal termode, to_dis, cold, iena : std_logic := '0';
    signal r0_wr, r1_wr, r2_wr, int_wr, r0_rd : std_logic;
    signal regsr : std_logic_vector(4 downto 0) := "00000";
    signal wr_clk, regdsack, berrdsk : std_logic;
    signal dout, dout_en, d31_in : std_logic;

    -- miscellaneous (sheet 9)
    signal avecsr : std_logic_vector(3 downto 0) := "0000";
    signal iack : std_logic;

    -- reset (sheet 10)
    signal tb : unsigned(TBASE_BITS - 1 downto 0) := (others => '0');
    signal tbase : std_logic := '0';
    signal rst_s, rst_clk : std_logic := '0';
    signal rstc : unsigned(3 downto 0) := "0000";
    signal rst_drv : std_logic := '1';
    signal rst_req0, rst_req : std_logic := '1';
    signal kb : std_logic_vector(2 downto 0) := "000";

    -- Latches built from gates in the gate array are single equations with
    -- feedback here; keep them (and the terms used as clocks) in their own
    -- macrocells.
    attribute KEEP : string;
    attribute KEEP of sterm_act, rtc_rd, cia_cut, oe_r, oe_w, bls : signal is "TRUE";

begin
    a(31 downto 24) <= to_x01(AU);
    a(23 downto 12) <= AM;
    a(11 downto 2)  <= (others => '0');
    a(1 downto 0)   <= AL;

    as    <= not nAS;
    ds    <= not nDS;
    rst_n <= to_x01(nRESET);
    cdac  <= not nCDAC;

    ---------------------------------------------------------------- sheet 1
    -- A31..A24 are driven low for Zorro II bus masters
    AU <= x"00" when nBIGZ = '0' else (others => 'Z');

    ------------------------------------------------- sheet 2: address decode
    l00    <= '1' when a(31 downto 24) = x"00" else '0';
    dspace <= FC(0) and not FC(1);              -- user or supervisor data
    xnfc   <= FC(0) xnor FC(1);                 -- neither data nor program space
    cpusp  <= FC(2) and FC(1) and FC(0);

    -- local bus slot: $08000000-$0FFFFFFF, any space but CPU space, no AS
    nSLOT <= '0' when cpusp = '0' and a(31 downto 27) = "00001" else '1';

    xxbf <= '1' when a(23 downto 16) = x"BF" and as = '1' else '0';
    xxd  <= '1' when a(23 downto 20) = x"D" else '0';
    xxc  <= '1' when a(23 downto 20) = x"C" and as = '1' else '0';

    -- 8520s: CIA0 $BFExxx, CIA1 $BFDxxx
    cia0_sel <= '1' when dspace = '1' and l00 = '1' and xxbf = '1'
                     and a(15 downto 12) = x"E" else '0';
    cia1_sel <= '1' when dspace = '1' and l00 = '1' and xxbf = '1'
                     and a(15 downto 12) = x"D" else '0';
    -- real time clock: $DC0000-$DC7FFF
    rtc_sel  <= '1' when dspace = '1' and l00 = '1' and as = '1' and xxd = '1'
                     and a(19 downto 15) = "11000" else '0';
    -- SCSI/DMA controller: $DD0000-$DD3FFF, not qualified with AS
    dmac_sel <= '1' when dspace = '1' and l00 = '1' and xxd = '1'
                     and a(19 downto 14) = "110100" else '0';
    nDMAC <= not dmac_sel;
    -- Gary registers: $DE0000-$DE7FFF, A1:A0 selects the register
    reg_sel  <= '1' when dspace = '1' and l00 = '1' and as = '1' and xxd = '1'
                     and a(19 downto 15) = "11100" else '0';
    r0_sel <= reg_sel and not a(1) and not a(0);    -- $DE0000 timeout mode / flag
    r1_sel <= reg_sel and not a(1) and a(0);        -- $DE0001 timeout disable
    r2_sel <= reg_sel and a(1) and not a(0);        -- $DE0002 power up detect
    -- interrupt enable register: $DF8000-$DFBFFF
    intreg   <= '1' when dspace = '1' and l00 = '1' and as = '1'
                     and a(23 downto 14) = "1101111110" else '0';
    -- FPU: CPU space, coprocessor 1
    nFPU <= '0' when as = '1' and cpusp = '1' and a(19 downto 13) = "0010001" else '1';

    -- chip RAM: $000000-$1FFFFF, the first 512K only without the overlay
    cram <= '1' when as = '1' and (a(23 downto 20) = "0001"
                                   or a(23 downto 19) = "00001"
                                   or (a(23 downto 19) = "00000" and OVL = '0')) else '0';
    -- chip registers: $DFC000-$DFFFFF and $C00000-$CFFFFF
    creg <= '1' when l00 = '1' and as = '1' and dspace = '1'
                 and (a(23 downto 14) = "1101111111" or xxc = '1') else '0';

    -- ROM: $F80000-$FFFFFF, and $000000-$07FFFF with the overlay; reads only.
    -- A ROMY window is selected and terminated like the Kickstart ROM.
    romsel <= '1' when RW = '1' and xnfc = '0'
                   and ((l00 = '1' and a(23 downto 19) = "00000" and OVL = '1')
                        or (l00 = '1' and a(23 downto 19) = "11111")
                        or (ROMY = 1 and l00 = '1' and a(23 downto 19) = "11100")
                        or (ROMY = 4 and a(31 downto 22) = "0000000100")) else '0';
    nROMOE <= not (romsel and as);

    process(cc7m)
    begin
        if rising_edge(cc7m) then
            int_cia(0) <= cia0_sel;
            int_cia(1) <= cia1_sel;
        end if;
    end process;

    process(ncc7m, as)
    begin
        if as = '0' then
            rtcsel <= '0';
        elsif rising_edge(ncc7m) then
            rtcsel <= rtc_sel;
        end if;
    end process;

    -- chip bus requests, cleared as soon as the chip bus cycle is running
    process(C7M, ram_busy, reg_busy)
    begin
        if ram_busy = '1' or reg_busy = '1' then
            chipram <= '0';
            chipreg <= '0';
        elsif rising_edge(C7M) then
            chipram <= cram and l00 and not xnfc;
            chipreg <= creg;
        end if;
    end process;

    ------------------------------------------------------------ sheet 3: ROM
    -- States 7 (idle), 6, [5], [4], [3], 2, 1; STERM is low in state 2.
    process(CLK90)
    begin
        if rising_edge(CLK90) then
            qasd <= as;
        end if;
    end process;

    process(CPUCLK)
    begin
        if falling_edge(CPUCLK) then
            rom_rst_n <= rst_n;
        end if;
    end process;

    process(CPUCLK, rom_rst_n)
        variable s7, s6, s5, s4, s3, s2 : boolean;
    begin
        if rom_rst_n = '0' then
            romst  <= "111";
            stermq <= '0';
        elsif rising_edge(CPUCLK) then
            s7 := romst = "111";
            s6 := romst = "110";
            s5 := romst = "101";
            s4 := romst = "100";
            s3 := romst = "011";
            s2 := romst = "010";
            romst <= "111";
            -- The gate array starts on qasd and romsel alone. qasd is still set
            -- at the first clock edge of the next cycle, where the new address
            -- arrives right after the edge; AS keeps that out of the hold time.
            if (s7 and qasd = '1' and as = '1' and romsel = '1')
               or (s6 and romsel = '1' and ROMJP(0) = '0') or s5 or s3 then
                romst(0) <= '0';
            end if;
            if (s6 and romsel = '1' and ROMJP(1) = '1') or s5 or s2 then
                romst(1) <= '0';
            end if;
            if (s6 and romsel = '1' and ROMJP(1) = '0') or s4
               or (romst(1) = '1' and romst(2) = '0') then
                romst(2) <= '0';
            end if;
            stermq <= d_sterm;
        end if;
    end process;

    d_sterm <= '1' when (romst = "110" and romsel = '1' and ROMJP = "00")
                        or romst = "011" else '0';

    -- STERM is held for a quarter clock after the edge on which the CPU
    -- samples it (NR2 latch I$7262/I$7263).
    sterm_latch: if not FAST_STERM generate
        sterm_act <= stermq or (sterm_act and not CLK90);
    end generate;

    -- The same as a flip-flop: set together with stermq, cleared by CLK90
    -- once stermq is gone. d_sterm keeps the clear off at the edge that sets
    -- it; it changes one logic level after stermq, so the clear term has no
    -- glitch between the two. The clear only acts on a set flip-flop and
    -- ends itself, so there is one clear pulse per cycle and none in between.
    sterm_ff: if FAST_STERM generate
        signal d_sterm_k : std_logic;
        attribute KEEP of d_sterm_k : signal is "TRUE";
    begin
        d_sterm_k <= d_sterm;
        process(CPUCLK, CLK90, stermq, d_sterm_k, sterm_act)
        begin
            if CLK90 = '1' and stermq = '0' and d_sterm_k = '0' and sterm_act = '1' then
                sterm_act <= '0';
            elsif rising_edge(CPUCLK) then
                if d_sterm_k = '1' then
                    sterm_act <= '1';
                end if;
            end if;
        end process;
    end generate;

    nSTERM <= '0' when sterm_act = '1' else 'Z';

    ------------------------------------------------ sheet 4: real time clock
    -- States 7 (idle), 6, 2, 3, 5; the strobe is low in states 2 and 3.
    process(ncc7m)
    begin
        if rising_edge(ncc7m) then
            rtc_rst_n <= rst_n;
        end if;
    end process;

    process(cc7m)
    begin
        if rising_edge(cc7m) then
            rtcst <= "111";
            if rtc_rst_n = '1' then
                if (rtcst = "110" and rtcsel = '1')
                   or (rtcst = "111" and rtcsel = '1' and ladr_i = '1') then
                    rtcst(0) <= '0';
                end if;
                if rtcst = "011" then
                    rtcst(1) <= '0';
                end if;
                if (rtcst = "110" and rtcsel = '1') or rtcst = "010" then
                    rtcst(2) <= '0';
                end if;
            end if;
        end if;
    end process;

    process(rtcst(2), as)
    begin
        if as = '0' then
            rtcdsack <= '0';
        elsif rising_edge(rtcst(2)) then
            rtcdsack <= '1';
        end if;
    end process;

    nRTCWR <= not (not rtcst(2) and not RW);
    -- the read strobe stays low until the CPU ends the cycle
    rtc_rd <= (not rtcst(2) and RW) or (ds and rtc_rd);
    nRTCRD <= not rtc_rd;

    -------------------------------------------- sheet 5: 8520s and ECLK
    -- CC7M: 28M / 4, not locked to the genlock clock
    process(C28M)
    begin
        if rising_edge(C28M) then
            cc7m_d0 <= not cc7m_d0;
            ncc7m   <= ncc7m xor cc7m_d0;
        end if;
    end process;
    cc7m <= not ncc7m;

    -- ECLK: ten CC7M clocks, states 7 2 3 4 5 (high) 2 3 4 5 6 (low)
    s0 <= eclks(0);
    s1 <= eclks(1);
    s2 <= eclks(2);
    eclk_nxt <= not ((s2 and not s1 and s0)
                     or (not eclk_i and s1 and not s2)
                     or (not eclk_i and s2 and not s1 and not s0)
                     or (s2 and s1 and not s0));

    process(ncc7m)
    begin
        if rising_edge(ncc7m) then
            eclks(0) <= not s0 or (not s1 and not s2);
            eclks(1) <= not ((not s2 and s1 and s0) or (s2 and not s1 and not s0));
            eclks(2) <= not ((s2 and s1 and s0) or (eclk_i and s2 and not s1 and s0)
                             or (not s2 and s1 and not s0));
            eclk_i   <= eclk_nxt;

            -- chip select from one clock before ECLK rises until it falls
            for i in 0 to 1 loop
                ext_cia(i) <= (int_cia(i) and s2 and s1 and not s0)
                              or (ext_cia(i) and s1 and s0)
                              or (ext_cia(i) and not s0 and (s2 xor s1));
            end loop;

            ladr_i    <= s2 and s1 and not s0;
            ciadsk_ck <= (ext_cia(0) or ext_cia(1)) and not s2 and s1 and s0;
        end if;
    end process;

    ext_any <= ext_cia(0) or ext_cia(1);
    -- ends ECLK early: after two clocks on a write, when DS goes away on a read
    cia_cut <= (ext_any and not lrw and s2 and not s1)
               or (ext_any and lrw and nDS)
               or (ext_any and cia_cut);

    process(ncc7m, cia_cut)
    begin
        if cia_cut = '1' then
            cia_clk <= '0';
        elsif rising_edge(ncc7m) then
            cia_clk <= eclk_nxt;
        end if;
    end process;

    process(ladr_i, rst_n)
    begin
        if rst_n = '0' then
            lrw <= '1';
        elsif rising_edge(ladr_i) then
            lrw <= RW;
        end if;
    end process;

    process(ciadsk_ck, as)
    begin
        if as = '0' then
            ciadsack <= '0';
        elsif rising_edge(ciadsk_ck) then
            ciadsack <= '1';
        end if;
    end process;

    nCIA <= not ext_cia;
    ECLK <= cia_clk;
    LADR <= ladr_i;

    ------------------------------------------------------ sheet 6: chip bus
    goclk <= not (C3 or nCDAC);
    process(goclk, rst_n)
    begin
        if rst_n = '0' then
            go <= '0';
        elsif rising_edge(goclk) then
            go <= chipram or chipreg;
        end if;
    end process;

    -- RAMEN / REGEN start while CDAC is high and C3 low, if Agnus leaves the
    -- bus to the CPU, and last until the next rising edge of C1.
    ramen_a <= chipram and cdac and not C3 and nDBR and go and not ram_busy;
    regen_a <= chipreg and cdac and not C3 and nDBR and go and not reg_busy;
    ramen   <= ramen_a or ramen_d;
    regen   <= regen_a or regen_d;
    chip_en <= ramen or regen;

    process(C1)
    begin
        if rising_edge(C1) then
            ramen_d <= ramen_a;
            regen_d <= regen_a;
        end if;
    end process;

    process(C1)
    begin
        if falling_edge(C1) then
            ram_busy <= ramen;
            reg_busy <= regen;
        end if;
    end process;

    -- DSACK and the data latch one CDAC phase before the enable ends
    cram_ck <= cdac and not C1 and not C3 and ram_busy;
    creg_ck <= cdac and not C1 and not C3 and reg_busy;

    process(cram_ck, as)
    begin
        if as = '0' then
            cramdsk <= '0';
        elsif rising_edge(cram_ck) then
            cramdsk <= ramen;
        end if;
    end process;

    process(creg_ck, as)
    begin
        if as = '0' then
            cregdsk <= '0';
        elsif rising_edge(creg_ck) then
            cregdsk <= regen;
        end if;
    end process;

    nRAMEN <= not ramen;
    nREGEN <= not regen;
    LCD    <= cramdsk or cregdsk;

    -- chip data buffers: on reads until AS goes away, on writes for one cycle
    oe_r <= (oe_r and as and rst_n)
            or (rst_n and RW and not C1 and C3 and chip_en);
    oe_w <= (rst_n and not RW and C1 and C3 and chip_en)
            or (rst_n and not C1 and oe_w)
            or (rst_n and C3 and oe_w);
    nOECD <= not (oe_r or oe_w);

    -- blitter slow down: the CPU waits for the chip bus
    bls  <= (C1 and not C3 and go and not nDBR) or (C3 and bls) or (C1 and bls);
    nBLS <= not bls;

    -------------------------------------------------- sheet 7: data strobes
    -- from A1:A0, SIZ and RW only; all active on reads
    nUUDS <= not (rst_n and (RW or (not a(0) and not a(1))));
    nUMDS <= not (rst_n and (RW or (not SIZ(0) and not a(1)) or (a(0) and not a(1))
                             or (SIZ(1) and not a(1))));
    nLMDS <= not (rst_n and (RW or (not SIZ(1) and not SIZ(0) and not a(1))
                             or (SIZ(1) and SIZ(0) and not a(1))
                             or (not SIZ(0) and not a(1) and a(0))
                             or (not a(0) and a(1))));
    nLLDS <= not (rst_n and (RW or (a(0) and SIZ(0) and SIZ(1))
                             or (not SIZ(0) and not SIZ(1))
                             or (a(0) and a(1)) or (a(1) and SIZ(1))));
    nUDS  <= not (rst_n and (RW or not a(0)));
    nLDS  <= not (rst_n and (RW or SIZ(1) or not SIZ(0) or a(0)));

    ---------------------------------- sheet 8: bus timeout and registers
    -- Time base: C1 / 2 (DSACK mode) or the 18 ms pulse (BERR mode). It does
    -- not run while the CPU waits for the chip bus or with the timeout off.
    process(C1, rst_n, termode)
    begin
        if rst_n = '0' then
            to_div <= '1';
        elsif termode = '1' then
            to_div <= '0';
        elsif rising_edge(C1) then
            to_div <= not to_div;
        end if;
    end process;

    to_src <= not ((termode and not tbase) or to_div or go or to_dis);

    process(CPUCLK)
    begin
        if rising_edge(CPUCLK) then
            to_s   <= not (to_src and as);
            to_clk <= to_s;
        end if;
    end process;

    -- 16 clocks after the last reset of the counter
    process(to_clk, to_rst_n)
    begin
        if to_rst_n = '0' then
            tost      <= "0000";
            timeout_n <= '1';
        elsif rising_edge(to_clk) then
            if tost /= "1111" then
                tost <= tost + 1;
                timeout_n <= '1';
            else
                timeout_n <= '0';
            end if;
        end if;
    end process;

    -- the counter is reset for two clocks after every bus cycle
    process(nAS, to_rst_n)
    begin
        if to_rst_n = '0' then
            ppto_n <= '1';
        elsif rising_edge(nAS) then
            ppto_n <= '0';
        end if;
    end process;

    process(CPUCLK, rst_n)
    begin
        if rst_n = '0' then
            to_rst_n <= '0';
        elsif falling_edge(CPUCLK) then
            to_rst_n <= pto_n;
        end if;
    end process;

    process(CPUCLK)
    begin
        if falling_edge(CPUCLK) then
            pto_n <= ppto_n;
        end if;
    end process;

    -- the timeout ends the cycle with BERR or with both DSACKs
    process(timeout_n, as)
    begin
        if as = '0' then
            to_act <= '0';
        elsif falling_edge(timeout_n) then
            to_act <= '1';
        end if;
    end process;
    nBERR   <= '0' when to_act = '1' and termode = '1' else 'Z';
    berrdsk <= to_act and not termode;

    -- register cycle: write clock after 2 CPUCLK, DSACK after 5
    process(CPUCLK, as)
    begin
        if as = '0' then
            regsr <= "00000";
        elsif rising_edge(CPUCLK) then
            regsr <= regsr(3 downto 0) & ((reg_sel or intreg) and ds);
        end if;
    end process;
    wr_clk   <= regsr(1);
    regdsack <= regsr(4);

    r0_wr  <= r0_sel and not RW and wr_clk;
    r1_wr  <= r1_sel and not RW and wr_clk;
    r2_wr  <= r2_sel and not RW and wr_clk;
    int_wr <= intreg and not RW and wr_clk;
    r0_rd  <= r0_sel and RW;

    -- $DE0000 bit 7, write: 0 = timeout ends the cycle with DSACK, 1 = BERR
    process(r0_wr, rst_n)
    begin
        if rst_n = '0' then
            termode <= '0';
        elsif rising_edge(r0_wr) then
            termode <= d31_in;
        end if;
    end process;

    -- $DE0000 bit 7, read: a timeout happened; cleared by the read
    process(r0_rd, rst_n, timeout_n)
    begin
        if rst_n = '0' then
            to_flag <= '0';
        elsif timeout_n = '0' then
            to_flag <= '1';
        elsif falling_edge(r0_rd) then
            to_flag <= '0';
        end if;
    end process;

    -- $DE0001 bit 7: 1 = timeout off
    process(r1_wr, rst_n)
    begin
        if rst_n = '0' then
            to_dis <= '0';
        elsif rising_edge(r1_wr) then
            to_dis <= d31_in;
        end if;
    end process;

    -- $DE0002 bit 7: set by a power up
    process(r2_wr, nPWRUP)
    begin
        if nPWRUP = '0' then
            cold <= '1';
        elsif rising_edge(r2_wr) then
            cold <= d31_in;
        end if;
    end process;

    -- $DF8000-$DFBFFF bit 15: 0 = all interrupts off
    process(int_wr, rst_n)
    begin
        if rst_n = '0' then
            iena <= '1';
        elsif rising_edge(int_wr) then
            iena <= d31_in;
        end if;
    end process;
    nIENA <= not iena;

    dout <= (r0_sel and to_flag) or (r1_sel and to_dis) or (r2_sel and cold)
            or (intreg and iena);
    dout_en <= (reg_sel or intreg) and RW and ds and not (a(1) and a(0));
    D31 <= dout when dout_en = '1' else 'Z';
    d31_in <= to_x01(D31);

    --------------------------------------------------- sheet 9: miscellaneous
    -- no caching for $Cxxxxx, $Dxxxxx, the 8520s and chip RAM data
    nCIIN <= '0' when l00 = '1' and as = '1' and xnfc = '0'
                      and (xxd = '1' or xxc = '1' or xxbf = '1'
                           or (cram = '1' and FC(0) = '1')) else 'Z';

    AGCLK <= (C28M and nXCLKE) or (XCLK and not nXCLKE);

    -- Gary registers are an 8 bit port, the chip registers, 8520s, RTC and
    -- the interrupt enable register a 16 bit port, chip RAM a 32 bit port
    nDSACK(0) <= '0' when berrdsk = '1' or cramdsk = '1'
                          or (reg_sel = '1' and regdsack = '1') else 'Z';
    nDSACK(1) <= '0' when berrdsk = '1' or cramdsk = '1' or cregdsk = '1'
                          or rtcdsack = '1' or ciadsack = '1'
                          or (intreg = '1' and regdsack = '1') else 'Z';

    -- autovector, four C1 clocks into the interrupt acknowledge cycle
    iack <= '1' when as = '1' and cpusp = '1' and a(19 downto 16) = "1111" else '0';
    process(C1, as)
    begin
        if as = '0' then
            avecsr <= "0000";
        elsif rising_edge(C1) then
            avecsr <= avecsr(2 downto 0) & iack;
        end if;
    end process;
    nAVEC <= '0' when avecsr(3) = '1' else 'Z';

    ------------------------------------------------------- sheet 10: reset
    -- 18 ms time base: one C1 clock every 65536
    process(C1)
    begin
        if rising_edge(C1) then
            tb <= tb + 1;
            if tb = (tb'range => '1') then
                tbase <= '1';
            else
                tbase <= '0';
            end if;
        end if;
    end process;

    -- keyboard reset: KBCLK low for three time base pulses
    process(tbase, nKBCLK)
    begin
        if nKBCLK = '1' then
            kb <= "000";
        elsif rising_edge(tbase) then
            kb <= kb(1 downto 0) & '1';
        end if;
    end process;

    process(nCDAC)
    begin
        if falling_edge(nCDAC) then
            rst_req0 <= kb(2) or not nPWRUP;
            rst_req  <= rst_req0;
        end if;
    end process;

    process(C7M)
    begin
        if rising_edge(C7M) then
            rst_s   <= tbase;
            rst_clk <= rst_s;
        end if;
    end process;

    -- RESET stays low for 16 time base pulses after the request ends
    process(rst_clk, rst_req)
    begin
        if rst_req = '1' then
            rstc    <= "0000";
            rst_drv <= '1';
        elsif rising_edge(rst_clk) then
            if rstc /= "1111" then
                rstc <= rstc + 1;
                rst_drv <= '1';
            else
                rst_drv <= '0';
            end if;
        end if;
    end process;

    nRESET <= '0' when rst_drv = '1' or nPWRUP = '0' else 'Z';

end Behavioral;
