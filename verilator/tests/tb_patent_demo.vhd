LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;

LIBRARY work;
USE work.base_pack.ALL;
USE work.uv202_pack.ALL;

ENTITY tb_patent_demo IS
  GENERIC (cart_file : string; scenario : natural RANGE 0 TO 2 := 0);
END ENTITY;

ARCHITECTURE test OF tb_patent_demo IS
  SIGNAL clk : std_logic := '0';
  SIGNAL reset_na, dl_wr : std_logic := '0';
  SIGNAL dl_addr : uv16 := x"0000";
  SIGNAL dl_data, dl_index : uv8 := x"00";
  SIGNAL ce_pix, vid_de, field, video_en : std_logic;
  SIGNAL vid_idx : std_logic_vector(4 DOWNTO 0);
  SIGNAL hpos, vid_r, vid_g, vid_b : uv8;
  SIGNAL vpos : unsigned(8 DOWNTO 0);

  TYPE bitmap_t IS ARRAY (0 TO 6) OF std_logic_vector(23 DOWNTO 0);
  CONSTANT logo : bitmap_t := (
    "111100111110100010011100", "100010100000110110100010",
    "100010100000101010100010", "100010111100101010100010",
    "100010100000100010100010", "100010100000100010100010",
    "111100111110100010011100"
  );

  TYPE pose_t IS RECORD
    x, y : integer;
    style : natural;
  END RECORD;
  TYPE flight_t IS ARRAY (natural RANGE <>) OF pose_t;

  FUNCTION flight_for(test_case : natural) RETURN flight_t IS
  BEGIN
    CASE test_case IS
      WHEN 0 =>
        -- Shipping ROM: right wall, then top wall.
        RETURN ((165, 26, 0), (166, 25, 0), (167, 24, 0), (168, 23, 0),
                (169, 22, 0), (147, 21, 1), (146, 20, 1), (145, 19, 1),
                (144, 18, 1), (143, 17, 2), (142, 18, 2));
      WHEN 1 =>
        -- Alternate start: left wall, then bottom wall.
        RETURN ((1, 244, 0), (0, 245, 0), (-1, 246, 0), (-2, 247, 0),
                (-3, 248, 0), (-4, 249, 1), (-3, 250, 1), (-2, 251, 1),
                (-1, 252, 2), (0, 251, 2), (1, 250, 2));
      WHEN OTHERS =>
        -- A corner reverses both axes and advances the style just once.
        RETURN ((165, 22, 0), (166, 21, 0), (167, 20, 0), (168, 19, 0),
                (169, 18, 0), (147, 17, 1), (146, 18, 1));
    END CASE;
  END FUNCTION;

  CONSTANT flight : flight_t := flight_for(scenario);

  TYPE style_t IS RECORD
    sx, sy : positive;
    idx : natural;
    red, green, blue : uv8;
  END RECORD;
  TYPE palette_t IS ARRAY (0 TO 3) OF style_t;
  CONSTANT styles : palette_t := (
    (1, 1, 31, x"FF", x"FF", x"FF"),
    (2, 2, 22, x"80", x"E0", x"E0"),
    (1, 2, 11, x"C0", x"C0", x"40"),
    (2, 1, 5, x"A0", x"00", x"A0")
  );

BEGIN
  clk <= NOT clk AFTER 5 ns;

  dut : ENTITY work.videobrain_core
    PORT MAP (
      clk => clk, reset_na => reset_na, progressive => '1',
      patent_scroll => '1', patent_zoom => '1', four_level_intensity => '1',
      kbd_matrix => (OTHERS => '0'), joy_fire => (OTHERS => '0'),
      joy_pots => (OTHERS => '0'), joy_timer_base => to_unsigned(2580, 14),
      joy_timer_step => to_unsigned(7, 7), joy_timer_curve => '0',
      audio_code => OPEN, audio_stb => OPEN, joy_enable => OPEN,
      expander_record_data => OPEN, expander_record_enable => OPEN,
      expander_playback_enable => OPEN, expander_modem_txd => OPEN,
      expander_printer_txd => OPEN,
      f8_po_a_n => OPEN, f8_po_b_n => OPEN, brclk_ena => OPEN,
      ce_pix => ce_pix, vid_idx => vid_idx, vid_r => vid_r, vid_g => vid_g,
      vid_b => vid_b, vid_de => vid_de, vid_hs => OPEN, vid_vs => OPEN,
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
      ASSERT NOT endfile(cart) REPORT "Short patent demo cartridge" SEVERITY failure;
      READ(cart, data);
      dl_addr <= to_unsigned(i, 16);
      dl_data <= to_unsigned(character'pos(data), 8);
      WAIT UNTIL falling_edge(clk);
    END LOOP;
    ASSERT endfile(cart) REPORT "Expected a 2 KB patent demo cartridge" SEVERITY failure;
    dl_wr <= '0';
    dl_index <= x"00";
    WAIT UNTIL falling_edge(clk);
    reset_na <= '1';
    WAIT;
  END PROCESS;

  PROCESS
    VARIABLE frame : natural := 0;
    VARIABLE started : boolean := false;
    VARIABLE previous_field : std_logic;
    VARIABLE x, y, column, row : integer;
    VARIABLE style : style_t;
    VARIABLE expected_idx : natural;
    VARIABLE r, g, b : uv8;
  BEGIN
    WAIT UNTIL rising_edge(clk);
    ASSERT now < 34 ms
      REPORT "Patent demo timed out in field" & natural'IMAGE(frame) SEVERITY failure;
    IF video_en = '1' AND NOT started THEN
      started := true;
      previous_field := field;
    END IF;
    IF started AND previous_field /= field THEN
      IF frame = flight'HIGH THEN
        REPORT "Patent demo clipping, reversals, hue and zoom passed for scenario" &
               natural'IMAGE(scenario);
        std.env.stop;
      END IF;
      frame := frame + 1;
      previous_field := field;
    END IF;

    IF started AND ce_pix = '1' AND vid_de = '1' THEN
      style := styles(flight(frame).style);
      x := to_integer(hpos) - HBLANK_END - 1 - flight(frame).x;
      y := to_integer(vpos) - flight(frame).y;
      expected_idx := 0;
      r := x"00"; g := x"00"; b := x"00";

      IF x >= 0 AND y >= 0 THEN
        column := x / style.sx;
        row := y / style.sy;
        IF column < 24 AND row < logo'LENGTH THEN
          IF logo(row)(23 - column) = '1' THEN
            expected_idx := style.idx;
            r := style.red; g := style.green; b := style.blue;
          END IF;
        END IF;
      END IF;

      ASSERT unsigned(vid_idx) = expected_idx AND vid_r = r AND vid_g = g AND vid_b = b
        REPORT "Wrong demo pixel in field" & natural'IMAGE(frame) &
               " at H" & natural'IMAGE(to_integer(hpos)) & " V" & natural'IMAGE(to_integer(vpos)) &
               ", expected index" & natural'IMAGE(expected_idx) &
               ", got" & natural'IMAGE(to_integer(unsigned(vid_idx)))
        SEVERITY failure;
    END IF;
  END PROCESS;
END ARCHITECTURE;
