----------------------------------------------------------------------------------
-- Testbench for FATGARY: a 68030 bus model, the Agnus clocks and checks of
-- the cycles described in the Commodore specification (390540-02).
--
-- The time base counter of the DUT is 2**TBASE_BITS C1 clocks long. The RTL
-- simulation uses a short one; the fitted netlist has the real 16 bits.
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity tb_fatgary is
    generic (
        TCLK_NS    : integer := 40;     -- CPU clock period
        TBASE_BITS : integer := 5;
        SETUP_NS   : integer := 5;      -- setup time of the CPU inputs
        TD_NS      : integer := 8;      -- delay of the CPU outputs after the clock
        FAST_STERM : boolean := false;  -- generics of the DUT
        ROMY       : integer := 0
    );
end tb_fatgary;

architecture sim of tb_fatgary is
    constant TCLK  : time := TCLK_NS * 1 ns;
    constant T28   : time := 35 ns;                 -- 28 MHz period
    constant TC1   : time := 8 * T28;               -- C1 period
    constant TTB   : time := (2 ** TBASE_BITS) * TC1;
    constant TD    : time := TD_NS * 1 ns;          -- CPU output delay

    signal CPUCLK, CLK90, C28M, XCLK : std_logic := '0';
    signal C7M, nCDAC, C1, C3 : std_logic := '0';
    signal nXCLKE : std_logic := '1';
    signal AGCLK : std_logic;
    signal A : std_logic_vector(31 downto 0) := (others => '1');
    signal AU : std_logic_vector(31 downto 24);
    signal au_drive : boolean := true;
    signal FC : std_logic_vector(2 downto 0) := "110";
    signal SIZ : std_logic_vector(1 downto 0) := "00";
    signal nAS, nDS, RW : std_logic := '1';
    signal D31, d31_drv : std_logic := 'Z';
    signal nBIGZ : std_logic := '1';
    signal nSTERM, nBERR, nCIIN, nAVEC, nRESET : std_logic;
    signal nDSACK : std_logic_vector(1 downto 0);
    signal OVL : std_logic := '0';
    signal ROMJP : std_logic_vector(1 downto 0) := "00";
    signal nROMOE, nFPU, nSLOT, nDMAC, nRTCRD, nRTCWR, LADR, ECLK : std_logic;
    signal nCIA : std_logic_vector(1 downto 0);
    signal nDBR : std_logic := '1';
    signal dbr_req : boolean := false;              -- Agnus needs the chip bus
    signal nBLS, nRAMEN, nREGEN, LCD, nOECD : std_logic;
    signal nUUDS, nUMDS, nLMDS, nLLDS, nUDS, nLDS : std_logic;
    signal nPWRUP : std_logic := '0';
    signal nKBCLK : std_logic := '1';
    signal nIENA : std_logic;
    signal nTEST : std_logic := '1';

    -- CPU inputs as the CPU sees them SETUP_NS before a clock edge
    signal sterm_s, berr_s, avec_s : std_logic;
    signal dsack_s : std_logic_vector(1 downto 0);

    -- strobes seen low during the current bus cycle
    type seen_t is record
        romoe, fpu, ramen, regen, cia0, cia1, rtcrd, rtcwr, ciin, bls, oecd, lcd : boolean;
    end record;
    signal seen : seen_t;
    signal seen_clr : boolean := false;

    signal eclk_high, eclk_period, eclk_minhigh : time := 0 ns;
    signal done : boolean := false;
    signal chip_cycles : integer := 0;
    signal t_en_max : time := 0 ns;                 -- *CDAC low to RAMEN/REGEN low
begin
    ---------------------------------------------------------------- DUT
    dut: entity work.FATGARY
        generic map (TBASE_BITS => TBASE_BITS, FAST_STERM => FAST_STERM, ROMY => ROMY)
        port map (
            CPUCLK => CPUCLK, CLK90 => CLK90, C28M => C28M, C7M => C7M, nCDAC => nCDAC,
            C1 => C1, C3 => C3, XCLK => XCLK, nXCLKE => nXCLKE, AGCLK => AGCLK,
            AU => AU, AM => A(23 downto 12), AL => A(1 downto 0), FC => FC, SIZ => SIZ,
            nAS => nAS, nDS => nDS, RW => RW, D31 => D31, nBIGZ => nBIGZ,
            nSTERM => nSTERM, nDSACK => nDSACK, nBERR => nBERR, nCIIN => nCIIN, nAVEC => nAVEC,
            OVL => OVL, ROMJP => ROMJP, nROMOE => nROMOE, nFPU => nFPU, nSLOT => nSLOT,
            nDMAC => nDMAC, nRTCRD => nRTCRD, nRTCWR => nRTCWR, nCIA => nCIA, LADR => LADR,
            ECLK => ECLK, nDBR => nDBR, nBLS => nBLS, nRAMEN => nRAMEN, nREGEN => nREGEN,
            LCD => LCD, nOECD => nOECD, nUUDS => nUUDS, nUMDS => nUMDS, nLMDS => nLMDS,
            nLLDS => nLLDS, nUDS => nUDS, nLDS => nLDS, nRESET => nRESET, nPWRUP => nPWRUP,
            nKBCLK => nKBCLK, nIENA => nIENA, nTEST => nTEST);

    -- pull-ups on the open drain lines
    nSTERM <= 'H'; nBERR <= 'H'; nCIIN <= 'H'; nAVEC <= 'H'; nRESET <= 'H';
    nDSACK <= "HH";

    AU  <= A(31 downto 24) when au_drive else (others => 'Z');
    D31 <= d31_drv;

    sterm_s <= transport to_x01(nSTERM) after SETUP_NS * 1 ns;
    berr_s  <= transport to_x01(nBERR) after SETUP_NS * 1 ns;
    avec_s  <= transport to_x01(nAVEC) after SETUP_NS * 1 ns;
    dsack_s <= transport to_x01(nDSACK) after SETUP_NS * 1 ns;

    ------------------------------------------------------------- clocks
    C28M   <= not C28M after T28 / 2 when not done else '0';
    XCLK   <= not XCLK after 19 ns when not done else '0';
    CPUCLK <= not CPUCLK after TCLK / 2 when not done else '0';
    CLK90  <= transport CPUCLK after TCLK / 4;

    -- Agnus: C1, C3 (C1 + 90 degrees), 7M = C1 xnor C3, *CDAC leads 7M by 90
    -- degrees (figure 6-26 of the specification)
    agnus: process(AGCLK)
        variable n : integer range 0 to 7 := 0;
    begin
        if rising_edge(AGCLK) then
            n := (n + 1) mod 8;
            if n < 4 then C1 <= transport '1' after 6 ns; else C1 <= transport '0' after 6 ns; end if;
            if n >= 2 and n < 6 then C3 <= transport '1' after 6 ns; else C3 <= transport '0' after 6 ns; end if;
            if n = 2 or n = 3 or n = 6 or n = 7 then C7M <= transport '1' after 6 ns; else C7M <= transport '0' after 6 ns; end if;
            if n = 1 or n = 2 or n = 5 or n = 6 then nCDAC <= transport '1' after 6 ns; else nCDAC <= transport '0' after 6 ns; end if;
        end if;
    end process;

    -- Agnus changes DBR after the falling edge of C1 (figure 6-26)
    dbr_gen: process(C1)
    begin
        if falling_edge(C1) then
            if dbr_req then
                nDBR <= transport '0' after 10 ns;
            else
                nDBR <= transport '1' after 10 ns;
            end if;
        end if;
    end process;

    ----------------------------------------------------------- monitors
    seen_mon: process(seen_clr, nAS, nROMOE, nFPU, nRAMEN, nREGEN, nCIA, nRTCRD, nRTCWR, nCIIN, nBLS, nOECD, LCD)
    begin
        if seen_clr'event then
            seen <= (others => false);
        elsif nAS = '0' then
            if nROMOE = '0' then seen.romoe <= true; end if;
            if nFPU = '0' then seen.fpu <= true; end if;
            if nRAMEN = '0' then seen.ramen <= true; end if;
            if nREGEN = '0' then seen.regen <= true; end if;
            if nCIA(0) = '0' then seen.cia0 <= true; end if;
            if nCIA(1) = '0' then seen.cia1 <= true; end if;
            if nRTCRD = '0' then seen.rtcrd <= true; end if;
            if nRTCWR = '0' then seen.rtcwr <= true; end if;
            if to_x01(nCIIN) = '0' then seen.ciin <= true; end if;
            if nBLS = '0' then seen.bls <= true; end if;
            if nOECD = '0' then seen.oecd <= true; end if;
            if LCD = '1' then seen.lcd <= true; end if;
        end if;
    end process;

    -- ECLK: always ten CC7M clocks from rising edge to rising edge
    eclk_mon: process(ECLK)
        variable t_rise : time := 0 ns;
        variable n : integer := 0;
    begin
        if rising_edge(ECLK) then
            if n > 1 then
                eclk_period <= now - t_rise;
                assert abs((now - t_rise) - 40 * T28) < 3 ns
                    report "ERROR: ECLK period " & time'image(now - t_rise) severity error;
            end if;
            t_rise := now;
            n := n + 1;
        elsif falling_edge(ECLK) and n > 1 then
            eclk_high <= now - t_rise;
            if now - t_rise < eclk_minhigh or eclk_minhigh = 0 ns then
                eclk_minhigh <= now - t_rise;
            end if;
            assert now - t_rise > 8 * T28 - 3 ns and now - t_rise < 16 * T28 + 3 ns
                report "ERROR: ECLK high time " & time'image(now - t_rise) severity error;
        end if;
    end process;

    -- chip bus cycle against the clocks (figure 6-26)
    chip_mon: process(nRAMEN, nREGEN, nDSACK, C1)
        variable t_fall, t_c1 : time := 0 ns;
        variable en : std_logic;
    begin
        if rising_edge(C1) then
            t_c1 := now;
        end if;
        if nRAMEN'event or nREGEN'event then
            en := nRAMEN and nREGEN;
            if en = '0' then
                t_fall := now;
                assert nCDAC = '0' and C3 = '0'
                    report "ERROR: RAMEN/REGEN asserted outside CDAC high, C3 low" severity error;
                assert nCDAC'last_event < 25 ns
                    report "ERROR: *CDAC low to RAMEN/REGEN low " & time'image(nCDAC'last_event) severity error;
                if nCDAC'last_event > t_en_max then
                    t_en_max <= nCDAC'last_event;
                end if;
                assert nDBR = '1' report "ERROR: RAMEN/REGEN asserted while DBR is low" severity error;
            elsif t_fall > 0 ns then
                chip_cycles <= chip_cycles + 1;
                assert C1 = '1' and now - t_c1 < 30 ns
                    report "ERROR: RAMEN/REGEN must end with the rising edge of C1" severity error;
                assert now - t_fall > 8 * T28 and now - t_fall < 10 * T28
                    report "ERROR: RAMEN/REGEN low for " & time'image(now - t_fall) severity error;
                assert LCD = '1' report "ERROR: LCD not high at the end of RAMEN/REGEN" severity error;
                assert to_x01(nDSACK(1)) = '0'
                    report "ERROR: no DSACK1 at the end of RAMEN/REGEN" severity error;
            end if;
        end if;
        if nDSACK(1)'event and to_x01(nDSACK(1)) = '0' and (nRAMEN = '0' or nREGEN = '0') then
            assert C1 = '0' and C3 = '0' and nCDAC = '0'
                report "ERROR: chip bus DSACK outside the last quarter of the C1 cycle" severity error;
        end if;
    end process;

    ----------------------------------------------------------- stimulus
    stim: process
        constant T_NONE  : integer := 0;
        constant T_STERM : integer := 1;
        constant T_DSACK : integer := 2;
        constant T_BERR  : integer := 3;
        constant T_AVEC  : integer := 4;
        variable r_term : integer;
        variable r_dsack : std_logic_vector(1 downto 0);
        variable r_d31 : std_logic;
        variable r_clks : integer;
        variable r_time : time;
        variable errors : integer := 0;
        variable t0 : time;

        constant RD : std_logic := '1';
        constant WR : std_logic := '0';
        constant LONG : std_logic_vector(1 downto 0) := "00";
        constant BYTE : std_logic_vector(1 downto 0) := "01";
        constant SD : std_logic_vector(2 downto 0) := "101";   -- supervisor data
        constant SP : std_logic_vector(2 downto 0) := "110";   -- supervisor program
        constant UD : std_logic_vector(2 downto 0) := "001";
        constant CPU : std_logic_vector(2 downto 0) := "111";

        procedure fail(msg : string) is
        begin
            errors := errors + 1;
            report "ERROR: " & msg severity error;
        end procedure;

        procedure check(ok : boolean; msg : string) is
        begin
            if not ok then fail(msg); end if;
        end procedure;

        -- one 68030 bus cycle; gives up after maxclk clocks
        procedure cycle(addr : std_logic_vector(31 downto 0); fcv : std_logic_vector(2 downto 0);
                        rwv : std_logic; sizv : std_logic_vector(1 downto 0);
                        wd31 : std_logic; maxclk : integer) is
            variable n : integer := 0;
            variable fin : boolean := false;
            variable t_start : time;
        begin
            wait until rising_edge(CPUCLK);                 -- S0
            t_start := now;
            seen_clr <= not seen_clr;
            wait for TD;
            A <= addr; FC <= fcv; SIZ <= sizv; RW <= rwv;
            wait until falling_edge(CPUCLK);                -- S1
            wait for TD;
            nAS <= '0';
            if rwv = '1' then nDS <= '0'; end if;
            r_term := T_NONE; r_dsack := "11"; r_d31 := 'U';
            while not fin loop
                wait until rising_edge(CPUCLK);             -- S2 or a wait state
                n := n + 1;
                if sterm_s = '0' then
                    r_term := T_STERM;
                    wait until falling_edge(CPUCLK);
                    r_d31 := D31;
                    fin := true;
                else
                    if rwv = '0' and n = 1 then
                        d31_drv <= transport wd31 after TD;
                    end if;
                    wait until falling_edge(CPUCLK);
                    if berr_s = '0' then
                        r_term := T_BERR;
                    elsif avec_s = '0' then
                        r_term := T_AVEC;
                    elsif dsack_s /= "11" then
                        r_term := T_DSACK; r_dsack := dsack_s;
                    end if;
                    if rwv = '0' and n = 1 then
                        nDS <= transport '0' after TD;
                    end if;
                    if r_term /= T_NONE then
                        wait until falling_edge(CPUCLK);
                        r_d31 := D31;
                        if dsack_s /= "11" then r_dsack := dsack_s; end if;
                        fin := true;
                    elsif n >= maxclk then
                        fin := true;
                    end if;
                end if;
            end loop;
            wait for TD;
            nAS <= '1'; nDS <= '1';
            wait until rising_edge(CPUCLK);
            r_time := now - t_start;
            r_clks := (now - t_start) / TCLK;
            wait for TD;
            d31_drv <= 'Z'; RW <= '1';
            wait until rising_edge(CPUCLK);                 -- one idle clock
        end procedure;

        procedure expect(term : integer; what : string) is
        begin
            if r_term /= term then
                fail(what & ": termination " & integer'image(r_term) & ", expected " & integer'image(term));
            end if;
        end procedure;

        procedure expect_dsack(code : std_logic_vector(1 downto 0); what : string) is
        begin
            expect(T_DSACK, what);
            if r_term = T_DSACK and r_dsack /= code then
                fail(what & ": wrong DSACK code");
            end if;
        end procedure;

        procedure wr_reg(addr : std_logic_vector(31 downto 0); v : std_logic) is
        begin
            cycle(addr, SD, WR, BYTE, v, 40);
            expect_dsack("10", "register write");
        end procedure;

        procedure rd_reg(addr : std_logic_vector(31 downto 0); v : std_logic; what : string) is
        begin
            cycle(addr, SD, RD, BYTE, '0', 40);
            expect_dsack("10", what);
            if r_d31 /= v then fail(what & ": read " & std_logic'image(r_d31)); end if;
        end procedure;

        variable lanes, exp4 : std_logic_vector(3 downto 0);
        variable sa : std_logic_vector(3 downto 0);
        variable tlow : time;
    begin
        report "MARGIN: CPU clock " & integer'image(TCLK_NS) & " ns, outputs after "
               & integer'image(TD_NS) & " ns, time base 2**" & integer'image(TBASE_BITS) & " C1 clocks"
               & ", FAST_STERM " & boolean'image(FAST_STERM) & ", ROMY " & integer'image(ROMY);
        ------------------------------------------------ power-up reset
        wait for 2 us;
        check(to_x01(nRESET) = '0', "RESET not low while PWRUP is low");
        nPWRUP <= '1';
        t0 := now;
        wait until to_x01(nRESET) = '1' for 20 * TTB;
        check(to_x01(nRESET) = '1', "RESET never released after power-up");
        check(now - t0 > 15 * TTB and now - t0 < 17 * TTB,
              "power-up reset lasted " & time'image(now - t0));
        report "MARGIN: power-up reset " & time'image(now - t0) & " = "
               & integer'image((now - t0) / TC1) & " C1 clocks";
        check(nIENA = '0', "interrupts not enabled after reset");
        wait for 1 us;

        ----------------------------------------------- data strobes
        for w in 0 to 1 loop
            for i in 0 to 15 loop
                sa := std_logic_vector(to_unsigned(i, 4));
                SIZ <= sa(3 downto 2); A(1 downto 0) <= sa(1 downto 0);
                if w = 0 then RW <= '1'; else RW <= '0'; end if;
                wait for 30 ns;
                lanes := nUUDS & nUMDS & nLMDS & nLLDS;
                if w = 0 then
                    exp4 := "0000";
                else
                    case sa is                      -- MC68030 user's manual, table 7-4
                        when "0100" => exp4 := "0111";
                        when "0101" => exp4 := "1011";
                        when "0110" => exp4 := "1101";
                        when "0111" => exp4 := "1110";
                        when "1000" => exp4 := "0011";
                        when "1001" => exp4 := "1001";
                        when "1010" => exp4 := "1100";
                        when "1011" => exp4 := "1110";
                        when "1100" => exp4 := "0001";
                        when "1101" => exp4 := "1000";
                        when "1110" => exp4 := "1100";
                        when "1111" => exp4 := "1110";
                        when "0000" => exp4 := "0000";
                        when "0001" => exp4 := "1000";
                        when "0010" => exp4 := "1100";
                        when others => exp4 := "1110";
                    end case;
                end if;
                check(lanes = exp4, "32 bit strobes, SIZ/A = " & integer'image(i) & " RW = " & integer'image(1 - w));
                -- 16 bit port: UDS for the even byte, LDS for the odd byte or a word
                if w = 0 then
                    check(nUDS = '0' and nLDS = '0', "16 bit strobes on read");
                else
                    check((nUDS = '0') = (sa(0) = '0'), "UDS, SIZ/A = " & integer'image(i));
                    check((nLDS = '0') = (sa(0) = '1' or sa(3 downto 2) /= "01"), "LDS, SIZ/A = " & integer'image(i));
                end if;
            end loop;
        end loop;
        RW <= '1';

        ------------------------------- selects without address strobe
        A <= x"00DD0040"; FC <= SD; wait for 30 ns;
        check(nDMAC = '0', "DMAC not selected at $DD0040");
        A <= x"00DD4000"; wait for 30 ns;
        check(nDMAC = '1', "DMAC selected at $DD4000");
        A <= x"00DD0040"; FC <= SP; wait for 30 ns;
        check(nDMAC = '1', "DMAC selected in program space");
        A <= x"08000000"; FC <= SD; wait for 30 ns;
        check(nSLOT = '0', "SLOT not selected at $08000000");
        A <= x"0FFFFFFC"; FC <= UD; wait for 30 ns;
        check(nSLOT = '0', "SLOT not selected at $0FFFFFFC");
        FC <= CPU; wait for 30 ns;
        check(nSLOT = '1', "SLOT selected in CPU space");
        A <= x"10000000"; FC <= SD; wait for 30 ns;
        check(nSLOT = '1', "SLOT selected at $10000000");
        A <= x"07000000"; wait for 30 ns;
        check(nSLOT = '1', "SLOT selected at $07000000");
        check(nROMOE = '1' and nFPU = '1', "ROM or FPU selected without AS");

        ------------------------------------------------------- ROM
        for jp in 0 to 3 loop
            ROMJP <= std_logic_vector(to_unsigned(jp, 2));
            cycle(x"00F80000", SP, RD, LONG, '0', 20);
            expect(T_STERM, "ROM read");
            check(r_clks = 5 + jp, "ROM read with ROMJP = " & integer'image(jp) & " took "
                  & integer'image(r_clks) & " clocks");
            check(seen.romoe, "no ROMOE on a ROM read");
            check(not seen.ciin, "CIIN on a ROM read");
            report "MARGIN: ROM read, ROMJP = " & integer'image(jp) & ": " & integer'image(r_clks) & " clocks";
        end loop;
        ROMJP <= "00";
        cycle(x"00FFFFFC", UD, RD, LONG, '0', 20);
        expect(T_STERM, "ROM read in user data space");
        cycle(x"00F80000", SP, RD, LONG, '0', 20);
        cycle(x"00F80004", SP, RD, LONG, '0', 20);          -- back to back
        expect(T_STERM, "second ROM read");
        check(r_clks = 5, "back to back ROM read took " & integer'image(r_clks) & " clocks");
        OVL <= '1';
        cycle(x"00000004", SP, RD, LONG, '0', 20);
        expect(T_STERM, "ROM read through the overlay");
        check(seen.romoe and not seen.ramen, "overlay does not select the ROM");
        cycle(x"00080000", SD, RD, LONG, '0', 60);
        expect_dsack("00", "chip RAM above the overlay");
        OVL <= '0';

        -------------------------------------------- second ROM window
        if ROMY = 1 then
            cycle(x"00E00000", SP, RD, LONG, '0', 20);
            expect(T_STERM, "ROM read at $E00000");
            check(r_clks = 5 and seen.romoe and not seen.ciin, "ROM read at $E00000: "
                  & integer'image(r_clks) & " clocks");
            ROMJP <= "11";
            cycle(x"00E7FFFC", UD, RD, LONG, '0', 20);
            expect(T_STERM, "ROM read at $E7FFFC");
            check(r_clks = 8, "ROM read at $E7FFFC took " & integer'image(r_clks) & " clocks");
            ROMJP <= "00";
        elsif ROMY = 4 then
            cycle(x"01000000", SP, RD, LONG, '0', 20);
            expect(T_STERM, "ROM read at $01000000");
            check(r_clks = 5 and seen.romoe and not seen.ciin, "ROM read at $01000000: "
                  & integer'image(r_clks) & " clocks");
            cycle(x"013FFFFC", UD, RD, LONG, '0', 20);
            expect(T_STERM, "ROM read at $013FFFFC");
            cycle(x"01400000", SD, RD, LONG, '0', 1000);
            expect_dsack("00", "read at $01400000");
            check(not seen.romoe, "ROMOE at $01400000");
        end if;
        if ROMY /= 1 then
            cycle(x"00E00000", SP, RD, LONG, '0', 1000);
            expect_dsack("00", "read at $E00000 without the ROM window");
            check(not seen.romoe, "ROMOE at $E00000 without the ROM window");
        end if;
        if ROMY /= 4 then
            cycle(x"01000000", SP, RD, LONG, '0', 1000);
            expect_dsack("00", "read at $01000000 without the ROM window");
            check(not seen.romoe, "ROMOE at $01000000 without the ROM window");
        end if;
        rd_reg(x"00DE0000", '1', "timeout flag after the reads outside the ROM");

        -------------------------------------------------- chip RAM
        cycle(x"00000004", SD, RD, LONG, '0', 60);
        expect_dsack("00", "chip RAM read");
        check(seen.ramen and not seen.regen and not seen.romoe, "chip RAM read strobes");
        check(seen.lcd and seen.oecd and seen.ciin, "chip RAM read: LCD, OECD, CIIN");
        report "MARGIN: chip RAM read: " & integer'image(r_clks) & " clocks";
        wait for 100 ns;
        check(nOECD = '1' and LCD = '0', "OECD/LCD still active after a chip RAM read");
        cycle(x"001FFFFC", SD, WR, LONG, '1', 60);
        expect_dsack("00", "chip RAM write");
        check(seen.ramen and seen.oecd, "chip RAM write strobes");
        wait for 400 ns;
        check(nOECD = '1', "OECD still low after a chip RAM write");
        cycle(x"00100000", SP, RD, LONG, '0', 60);
        expect_dsack("00", "chip RAM program read");
        check(not seen.ciin, "CIIN on a chip RAM program read");
        for i in 1 to 6 loop                                -- different phases
            cycle(x"00000100", SD, RD, LONG, '0', 60);
            expect_dsack("00", "chip RAM read");
            wait for i * 13 ns;
        end loop;

        -- Agnus keeps the bus: BLS, no RAMEN, and no bus timeout either
        dbr_req <= true;
        wait for 1 us;
        t0 := now;
        dbr_req <= transport false after 20 us;
        cycle(x"00000008", SD, RD, LONG, '0', 800);
        expect_dsack("00", "chip RAM read behind DBR");
        check(seen.bls, "no BLS while DBR is low");
        check(now - t0 > 20 us, "chip RAM cycle did not wait for DBR");
        wait for 400 ns;
        check(nBLS = '1', "BLS still low");

        --------------------------------------------- chip registers
        cycle(x"00DFF180", SD, WR, "10", '0', 60);
        expect_dsack("01", "chip register write");
        check(seen.regen and not seen.ramen and seen.oecd and seen.ciin, "chip register write strobes");
        report "MARGIN: chip register write: " & integer'image(r_clks) & " clocks";
        cycle(x"00DFF006", UD, RD, "10", '0', 60);
        expect_dsack("01", "chip register read");
        check(seen.regen and seen.lcd, "chip register read strobes");
        cycle(x"00C00000", SD, RD, "10", '0', 60);
        expect_dsack("01", "chip register read at $C00000");
        check(seen.regen, "no REGEN at $C00000");

        ------------------------------------------------------ 8520s
        wait until rising_edge(ECLK);
        wait until rising_edge(ECLK);
        wait until falling_edge(ECLK);
        wait for 1 ns;
        check(abs(eclk_high - 16 * T28) < 3 ns, "ECLK high time " & time'image(eclk_high));
        check(abs(eclk_period - 40 * T28) < 3 ns, "ECLK period " & time'image(eclk_period));
        cycle(x"00BFE001", SD, RD, BYTE, '0', 80);
        expect_dsack("01", "CIA0 read");
        check(seen.cia0 and not seen.cia1 and seen.ciin, "CIA0 read strobes");
        report "MARGIN: CIA0 read: " & integer'image(r_clks) & " clocks, ECLK high " & time'image(eclk_high);
        wait until rising_edge(ECLK);
        cycle(x"00BFD100", SD, WR, BYTE, '1', 80);
        expect_dsack("01", "CIA1 write");
        check(seen.cia1 and not seen.cia0, "CIA1 write strobes");
        wait until rising_edge(ECLK);
        wait for 1 ns;
        -- the early end of ECLK is not clocked, so it comes a little later
        check(eclk_minhigh > 8 * T28 - 3 ns and eclk_minhigh < 8 * T28 + 35 ns,
              "ECLK high time on a CIA write " & time'image(eclk_minhigh));
        report "MARGIN: CIA1 write: " & integer'image(r_clks) & " clocks, ECLK high " & time'image(eclk_high);
        for i in 1 to 5 loop
            cycle(x"00BFE801", SD, RD, BYTE, '0', 80);
            expect_dsack("01", "CIA0 read");
            wait for i * 170 ns;
        end loop;
        check(nCIA = "11", "CIA still selected");

        --------------------------------------------- real time clock
        cycle(x"00DC0003", SD, RD, BYTE, '0', 80);
        expect_dsack("01", "RTC read");
        check(seen.rtcrd and not seen.rtcwr and seen.ciin, "RTC read strobes");
        report "MARGIN: RTC read: " & integer'image(r_clks) & " clocks";
        cycle(x"00DC003F", SD, WR, BYTE, '0', 80);
        expect_dsack("01", "RTC write");
        check(seen.rtcwr and not seen.rtcrd, "RTC write strobes");
        wait for 300 ns;
        check(nRTCRD = '1' and nRTCWR = '1', "RTC strobe still low");

        --------------------------------------------- Gary registers
        rd_reg(x"00DE0002", '1', "power up detect after power-up");
        report "MARGIN: register read: " & integer'image(r_clks) & " clocks";
        wr_reg(x"00DE0002", '0');
        rd_reg(x"00DE0002", '0', "power up detect after clearing it");
        rd_reg(x"00DE0000", '0', "timeout flag before a timeout");
        rd_reg(x"00DE0001", '0', "timeout disable after reset");
        cycle(x"00DE0003", SD, RD, BYTE, '0', 40);          -- Ramsey's register
        expect_dsack("10", "read of $DE0003");
        check(r_d31 = 'Z', "D31 driven at $DE0003");

        -- interrupt enable
        cycle(x"00DF809A", SD, WR, "10", '0', 40);
        expect_dsack("01", "interrupt enable write");
        check(nIENA = '1', "interrupts not disabled");
        check(not seen.regen, "REGEN at $DF8000");
        cycle(x"00DF809A", SD, RD, "10", '0', 40);
        expect_dsack("01", "interrupt enable read");
        check(r_d31 = '0', "interrupt enable reads " & std_logic'image(r_d31));
        cycle(x"00DFB09A", SD, WR, "10", '1', 40);
        check(nIENA = '0', "interrupts not enabled");

        ------------------------------------------------ bus timeout
        cycle(x"00E80000", SD, RD, LONG, '0', 1000);
        expect_dsack("00", "DSACK timeout");
        check(r_time > 30 * TC1 and r_time < 37 * TC1, "DSACK timeout after " & time'image(r_time));
        report "MARGIN: DSACK timeout after " & time'image(r_time) & " = " & integer'image(r_time / TC1) & " C1 clocks";
        rd_reg(x"00DE0000", '1', "timeout flag after a timeout");
        rd_reg(x"00DE0000", '0', "timeout flag after reading it");
        cycle(x"00F80000", SP, WR, LONG, '0', 1000);        -- nothing answers a ROM write
        expect_dsack("00", "ROM write");
        check(not seen.romoe, "ROMOE on a write");
        cycle(x"00F80000", SP, RD, LONG, '0', 20);          -- a cycle right after a timeout
        expect(T_STERM, "ROM read after a timeout");
        check(r_clks = 5, "ROM read after a timeout took " & integer'image(r_clks) & " clocks");
        rd_reg(x"00DE0000", '1', "timeout flag after the second timeout");

        wr_reg(x"00DE0000", '1');                           -- BERR mode
        cycle(x"00E80000", SD, RD, LONG, '0', integer(18 * TTB / TCLK));
        expect(T_BERR, "BERR timeout");
        check(r_time > 15 * TTB - TC1 and r_time < 17 * TTB, "BERR timeout after " & time'image(r_time));
        report "MARGIN: BERR timeout after " & time'image(r_time) & " = " & integer'image(r_time / TC1) & " C1 clocks";
        rd_reg(x"00DE0000", '1', "timeout flag after BERR");
        wr_reg(x"00DE0000", '0');                           -- DSACK mode again
        wait for 200 ns;
        check(to_x01(nBERR) = '1', "BERR still low");

        wr_reg(x"00DE0001", '1');                           -- timeout off
        rd_reg(x"00DE0001", '1', "timeout disable");
        cycle(x"00E80000", SD, RD, LONG, '0', 600);
        expect(T_NONE, "cycle with the timeout disabled");
        wr_reg(x"00DE0001", '0');
        rd_reg(x"00DE0000", '0', "timeout flag with the timeout disabled");

        ----------------------------------------- CPU space: FPU, AVEC
        cycle(x"00022000", CPU, RD, "10", '0', 6);
        expect(T_NONE, "FPU cycle");
        check(seen.fpu, "no FPU select");
        cycle(x"00022000", SD, RD, "10", '0', 60);
        check(not seen.fpu, "FPU selected in data space");
        cycle(x"FFFFFFF5", CPU, RD, BYTE, '0', 60);
        expect(T_AVEC, "interrupt acknowledge");
        check(r_time > 3 * TC1 and r_time < 4 * TC1 + 6 * TCLK, "AVEC after " & time'image(r_time));
        report "MARGIN: AVEC cycle " & time'image(r_time);
        wait for 100 ns;
        check(to_x01(nAVEC) = '1', "AVEC still low");

        ------------------------------------------------------ BIGZ
        au_drive <= false; nBIGZ <= '0';
        wait for 40 ns;
        check(to_x01(AU) = x"00", "A31..A24 not driven low with BIGZ");
        nBIGZ <= '1';
        wait for 40 ns;
        check(AU = "ZZZZZZZZ", "A31..A24 driven without BIGZ");
        au_drive <= true;

        -------------------------------------------- keyboard reset
        nKBCLK <= '0';
        t0 := now;
        wait until to_x01(nRESET) = '0' for 5 * TTB;
        check(to_x01(nRESET) = '0', "no reset from the keyboard");
        check(now - t0 > 2 * TTB and now - t0 < 3 * TTB + 4 * TC1,
              "keyboard reset after " & time'image(now - t0));
        report "MARGIN: keyboard reset after " & time'image(now - t0);
        wait for 3 * TTB;
        check(to_x01(nRESET) = '0', "reset released while KBCLK is low");
        nKBCLK <= '1';
        t0 := now;
        wait until to_x01(nRESET) = '1' for 20 * TTB;
        check(now - t0 > 15 * TTB and now - t0 < 17 * TTB,
              "keyboard reset lasted " & time'image(now - t0) & " after KBCLK");
        wait for 2 us;
        check(nIENA = '0', "interrupts not enabled after a keyboard reset");
        rd_reg(x"00DE0002", '0', "power up detect after a keyboard reset");
        rd_reg(x"00DE0001", '0', "timeout disable after a keyboard reset");
        cycle(x"00F80000", SP, RD, LONG, '0', 20);
        expect(T_STERM, "ROM read after a keyboard reset");

        -- a short pulse on KBCLK (normal keyboard traffic) is no reset
        nKBCLK <= '0'; wait for TTB + TTB / 2; nKBCLK <= '1';
        wait for 4 * TTB;
        check(to_x01(nRESET) = '1', "reset from a short KBCLK pulse");

        ------------------------------------------- genlock clock
        nXCLKE <= '0';
        wait for 100 ns;
        for i in 1 to 8 loop
            wait until XCLK'event;
            wait for 15 ns;
            check(AGCLK = XCLK, "AGCLK does not follow XCLK");
        end loop;
        nXCLKE <= '1';
        wait for 1 us;
        check(chip_cycles >= 14, "chip bus cycles seen: " & integer'image(chip_cycles));
        report "MARGIN: *CDAC low to RAMEN/REGEN low, longest: " & time'image(t_en_max);

        if errors = 0 then
            report "TB RESULT: PASS";
        else
            report "TB RESULT: FAIL, " & integer'image(errors) & " errors";
        end if;
        done <= true;
        wait;
    end process;

end sim;
