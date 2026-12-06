LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;

LIBRARY work;
USE work.base_pack.ALL;
USE work.uv202_pack.ALL;

ENTITY tb_patent_scroll IS
  GENERIC (cart_file : string);
END ENTITY;

ARCHITECTURE test OF tb_patent_scroll IS
  SIGNAL clk : std_logic := '0';
  SIGNAL reset_na, dl_wr : std_logic := '0';
  SIGNAL patent_scroll : std_logic := '1';
  SIGNAL dl_addr : uv16 := x"0000";
  SIGNAL dl_data, dl_index : uv8 := x"00";
  SIGNAL ce_pix, vid_de, field, video_en : std_logic;
  SIGNAL vid_idx : std_logic_vector(4 DOWNTO 0);
  SIGNAL hpos : uv8;
  SIGNAL vpos : unsigned(8 DOWNTO 0);
BEGIN
  clk <= NOT clk AFTER 5 ns;

  dut : ENTITY work.videobrain_core
    PORT MAP (
      clk => clk, reset_na => reset_na, progressive => '1',
      patent_scroll => patent_scroll,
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
      ASSERT NOT endfile(cart) REPORT "Short scrolling cartridge" SEVERITY failure;
      READ(cart, data);
      dl_addr <= to_unsigned(i, 16);
      dl_data <= to_unsigned(character'pos(data), 8);
      WAIT UNTIL falling_edge(clk);
    END LOOP;
    ASSERT endfile(cart) REPORT "Expected a 2 KB scrolling cartridge" SEVERITY failure;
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
    VARIABLE x, y, scene_x, scene_y : integer;
    VARIABLE x_offset, y_offset, expected : natural;
  BEGIN
    WAIT UNTIL rising_edge(clk);
    ASSERT now < 16 ms REPORT "Scrolling cartridge did not complete five fields" SEVERITY failure;

    IF video_en = '1' AND NOT started THEN
      started := true;
      previous_field := field;
    END IF;
    IF started AND previous_field /= field THEN
      IF phase = 4 THEN
        REPORT "Cartridge pixels matched all five phases and the live toggle";
        std.env.stop;
      END IF;
      phase := phase + 1;
      previous_field := field;
    END IF;

    IF started AND ce_pix = '1' AND hpos > HBLANK_END AND hpos <= HBLANK_START AND vpos >= 21 THEN
      x := to_integer(hpos) - HBLANK_END - 1;
      y := to_integer(vpos);
      x_offset := 0;
      y_offset := 0;
      CASE phase IS
        WHEN 1 => x_offset := 32;
        WHEN 2 => y_offset := 48;
        WHEN 3 => x_offset := 32; y_offset := 48;
        WHEN 4 =>
          x_offset := 255;
          IF y = 60 THEN patent_scroll <= '0'; END IF;
          IF y = 110 THEN patent_scroll <= '1'; END IF;
          IF y > 60 AND y <= 110 THEN x_offset := 0; END IF;
        WHEN OTHERS => NULL;
      END CASE;

      scene_x := x - x_offset;
      scene_y := y - y_offset;
      expected := 4;
      IF scene_y < 0 THEN
        expected := 0;
      ELSIF scene_y >= 40 AND scene_y < 56 AND scene_x >= 24 AND scene_x < 40 THEN
        IF scene_y < 44 OR scene_y >= 52 OR
           (scene_y < 48 AND scene_x < 32) OR (scene_y >= 48 AND scene_x >= 32) THEN
          expected := 7;
        END IF;
      ELSIF scene_y >= 88 AND scene_y < 104 THEN
        IF scene_x >= 84 AND scene_x < 108 THEN expected := 2; END IF;
        IF scene_x >= 148 AND scene_x < 164 THEN expected := 1; END IF;
      END IF;

      ASSERT vid_de = '1' REPORT "Offset changed active video timing" SEVERITY failure;
      ASSERT unsigned(vid_idx) = expected
        REPORT "Wrong pixel in phase" & integer'IMAGE(phase) &
               " at X" & integer'IMAGE(x) & " Y" & integer'IMAGE(y) &
               ", expected" & integer'IMAGE(expected) & ", got" & integer'IMAGE(to_integer(unsigned(vid_idx)))
        SEVERITY failure;
    END IF;
  END PROCESS;
END ARCHITECTURE;
