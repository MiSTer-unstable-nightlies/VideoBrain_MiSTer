LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;

LIBRARY work;
USE work.base_pack.ALL;
USE work.uv202_pack.ALL;

ENTITY tb_patent_zoom IS
  GENERIC (cart_file : string; check_patent : boolean := true);
END ENTITY;

ARCHITECTURE test OF tb_patent_zoom IS
  SIGNAL clk : std_logic := '0';
  SIGNAL reset_na, dl_wr : std_logic := '0';
  SIGNAL patent_zoom : std_logic := to_std_logic(check_patent);
  SIGNAL dl_addr : uv16 := x"0000";
  SIGNAL dl_data, dl_index : uv8 := x"00";
  SIGNAL ce_pix, vid_de, field, video_en : std_logic;
  SIGNAL vid_idx : std_logic_vector(4 DOWNTO 0);
  SIGNAL hpos : uv8;
  SIGNAL vpos : unsigned(8 DOWNTO 0);

  TYPE scales_t IS ARRAY (0 TO 7) OF positive;
  CONSTANT patent_x : scales_t := (1, 2, 1, 4, 8, 16, 1, 1);
  CONSTANT patent_y : scales_t := (1, 1, 4, 2, 8, 16, 1, 1);
  CONSTANT legacy_x : scales_t := (2, 1, 1, 1, 1, 1, 1, 2);
  CONSTANT legacy_y : scales_t := (2, 1, 2, 2, 2, 2, 1, 2);

  TYPE bitmap_t IS ARRAY (0 TO 3) OF std_logic_vector(15 DOWNTO 0);
  CONSTANT stripes : bitmap_t := (x"A00F", x"0F80", x"8142", x"FFFF");
  CONSTANT copies  : bitmap_t := (x"FFFF", x"AAAA", x"5555", x"FFFF");
BEGIN
  clk <= NOT clk AFTER 5 ns;

  dut : ENTITY work.videobrain_core
    PORT MAP (
      clk => clk, reset_na => reset_na, progressive => '1',
      patent_zoom => patent_zoom,
      kbd_matrix => (OTHERS => '0'), joy_fire => (OTHERS => '0'),
      joy_pots => (OTHERS => '0'), joy_timer_base => to_unsigned(2580, 14),
      joy_timer_step => to_unsigned(7, 7), joy_timer_curve => '0',
      audio_code => OPEN, audio_stb => OPEN, joy_enable => OPEN,
      expander_record_data => OPEN, expander_record_enable => OPEN,
      expander_playback_enable => OPEN, expander_modem_txd => OPEN,
      expander_printer_txd => OPEN,
      f8_po_a_n => OPEN, f8_po_b_n => OPEN, brclk_ena => OPEN,
      ce_pix => ce_pix, vid_idx => vid_idx, vid_r => OPEN, vid_g => OPEN,
      vid_b => OPEN, vid_de => vid_de, vid_hs => OPEN, vid_vs => OPEN,
      vid_hb => OPEN, vid_vb => OPEN, fifo_valid => OPEN, fifo_level => OPEN,
      hblank => OPEN, vblank => OPEN, burst => OPEN, csync => OPEN,
      scanline => OPEN, field => field, hpos => hpos, vpos => vpos,
      final_mod => OPEN, background => OPEN, x_zoom => OPEN,
      y_zoom => OPEN, video_en => video_en,
      dl_addr => dl_addr, dl_data => dl_data, dl_wr => dl_wr,
      dl_index => dl_index, unknown_cart_profile => x"00",
      apl_available => OPEN, apl_load_error => OPEN,
      pc0 => OPEN, pc1 => OPEN, dc0 => OPEN
    );

  PROCESS
    TYPE binary_file IS FILE OF character;
    FILE cart : binary_file OPEN read_mode IS cart_file;
    VARIABLE data : character;
    TYPE rom_t IS ARRAY (natural RANGE <>) OF uv8;
    CONSTANT boot : rom_t := (x"29", x"10", x"12"); -- JMP $1012
  BEGIN
    dl_wr <= '1';
    FOR i IN boot'RANGE LOOP
      dl_addr <= to_unsigned(i, 16);
      dl_data <= boot(i);
      WAIT UNTIL falling_edge(clk);
    END LOOP;
    dl_wr <= '0';
    WAIT UNTIL falling_edge(clk);
    dl_index <= x"02";
    dl_wr <= '1';
    FOR i IN 0 TO 2047 LOOP
      ASSERT NOT endfile(cart) REPORT "Short zoom cartridge" SEVERITY failure;
      READ(cart, data);
      dl_addr <= to_unsigned(i, 16);
      dl_data <= to_unsigned(character'pos(data), 8);
      WAIT UNTIL falling_edge(clk);
    END LOOP;
    ASSERT endfile(cart) REPORT "Expected a 2 KB zoom cartridge" SEVERITY failure;
    dl_wr <= '0';
    dl_index <= x"00";
    WAIT UNTIL falling_edge(clk);
    reset_na <= '1';
    WAIT;
  END PROCESS;

  PROCESS
    VARIABLE phase : natural := 0;
    VARIABLE started : boolean := false;
    VARIABLE previous_field : std_logic;
    VARIABLE x, y, source_x, source_y : integer;
    VARIABLE scale_x, scale_y, expected : natural;
  BEGIN
    WAIT UNTIL rising_edge(clk);
    ASSERT now < 26 ms
      REPORT "Zoom cartridge timed out in phase" & integer'IMAGE(phase) SEVERITY failure;

    IF video_en = '1' AND NOT started THEN
      started := true;
      previous_field := field;
    END IF;
    IF started AND previous_field /= field THEN
      IF phase = 8 THEN
        IF check_patent THEN
          REPORT "Cartridge pixels matched all patent zoom phases and the live toggle";
        ELSE
          REPORT "Cartridge pixels matched legacy zoom with Patent Zoom off";
        END IF;
        std.env.stop;
      END IF;
      phase := phase + 1;
      previous_field := field;
    END IF;

    IF started AND ce_pix = '1' THEN
      x := to_integer(hpos) - HBLANK_END - 1;
      y := to_integer(vpos);
      ASSERT vid_de = to_std_logic(x >= 0 AND x < VISAREA_WIDTH AND y >= 21)
        REPORT "Zoom changed active video timing" SEVERITY failure;

      IF vid_de = '1' THEN
        IF check_patent AND phase = 7 AND x = 8 THEN
          IF y = 41 THEN patent_zoom <= '0'; END IF;
          IF y = 46 THEN patent_zoom <= '1'; END IF;
        END IF;

        IF check_patent AND NOT (phase = 7 AND y >= 42 AND y <= 46) THEN
          scale_x := patent_x(phase MOD 8);
          scale_y := patent_y(phase MOD 8);
        ELSE
          scale_x := legacy_x(phase MOD 8);
          scale_y := legacy_y(phase MOD 8);
        END IF;

        source_x := x / scale_x;
        expected := 4;
        IF y >= 40 AND y < 40 + 4 * scale_y THEN
          source_y := (y - 40) / scale_y;
          IF source_x >= 3 AND source_x < 19 THEN
            IF stripes(source_y)(18 - source_x) = '1' THEN expected := 7; END IF;
          ELSIF source_x >= 22 AND source_x < 38 THEN
            IF copies(source_y)(37 - source_x) = '1' THEN expected := 2; END IF;
          END IF;
        ELSIF y >= 110 AND y < 110 + 4 * scale_y AND source_x >= 32 AND source_x < 40 THEN
          expected := 1;
        ELSIF y >= 230 AND y < 230 + 4 * scale_y AND source_x >= 1 AND source_x < 9 THEN
          expected := 3;
        END IF;

        ASSERT unsigned(vid_idx) = expected
          REPORT "Wrong pixel in phase" & integer'IMAGE(phase) &
                 " at X" & integer'IMAGE(x) & " Y" & integer'IMAGE(y) &
                 ", expected" & integer'IMAGE(expected) & ", got" & integer'IMAGE(to_integer(unsigned(vid_idx)))
          SEVERITY failure;
      END IF;
    END IF;
  END PROCESS;
END ARCHITECTURE;
