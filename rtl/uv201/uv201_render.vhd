
LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;

LIBRARY work;
USE work.base_pack.ALL;
USE work.uv201_pack.ALL;

ENTITY uv201_render IS
  PORT (
    clk      : IN std_logic;
    reset_na : IN std_logic;
    timing_reset_na : IN std_logic := '0';

    brclk_ena : IN std_logic;

    hblank : IN std_logic;
    vblank : IN std_logic;
    hpos   : IN unsigned(7 DOWNTO 0);
    vpos   : IN unsigned(8 DOWNTO 0);

    fifo_valid : IN  std_logic;
    fifo_entry : IN  uv201_fifo_entry_t;
    fifo_pop   : OUT std_logic;

    final_mod  : IN std_logic_vector(7 DOWNTO 0);
    background : IN std_logic_vector(7 DOWNTO 0);
    four_level_intensity : IN std_logic := '0';
    x_shift    : IN uv201_zoom_shift_t;
    video_en   : IN std_logic;
    composer_visible : IN std_logic := '1';

    ce_pix : OUT std_logic;
    idx    : OUT std_logic_vector(4 DOWNTO 0);
    r      : OUT unsigned(7 DOWNTO 0);
    g      : OUT unsigned(7 DOWNTO 0);
    b      : OUT unsigned(7 DOWNTO 0);
    de     : OUT std_logic;
    hs     : OUT std_logic;
    vs     : OUT std_logic;
    hb     : OUT std_logic;
    vb     : OUT std_logic
    );
END ENTITY uv201_render;

ARCHITECTURE rtl OF uv201_render IS

  SIGNAL shift_reg    : uv8 := (OTHERS => '0');
  SIGNAL shift_cnt    : natural RANGE 0 TO 7 := 0;
  SIGNAL shift_color  : std_logic_vector(4 DOWNTO 0) := (OTHERS => '0');
  SIGNAL shift_active : std_logic := '0';
  SIGNAL gap_cnt      : uv8 := (OTHERS => '0');
  SIGNAL dot_repeat   : natural RANGE 0 TO 15 := 0;
  SIGNAL repeat_last  : natural RANGE 0 TO 15;

  SIGNAL active     : std_logic;
  SIGNAL need_entry : std_logic;
  SIGNAL fresh_data : std_logic;
  SIGNAL in_object  : std_logic;
  SIGNAL obj_bit    : std_logic;
  SIGNAL obj_color  : std_logic_vector(4 DOWNTO 0);
  SIGNAL idx_c      : std_logic_vector(4 DOWNTO 0);
  SIGNAL obj_idx    : std_logic_vector(4 DOWNTO 0);

  SIGNAL intensity : std_logic_vector(1 DOWNTO 0);
  SIGNAL off_l, on_l : uv8;
  SIGNAL r_c, g_c, b_c : uv8;
  SIGNAL show        : std_logic;

  SIGNAL ce_pix_l : std_logic := '0';
  SIGNAL idx_l    : std_logic_vector(4 DOWNTO 0) := (OTHERS => '0');
  SIGNAL r_l, g_l, b_l : uv8 := (OTHERS => '0');
  SIGNAL de_l : std_logic := '0';
  SIGNAL hs_l, vs_l, hb_l, vb_l : std_logic := '1';
  SIGNAL timing_live : std_logic;

BEGIN

  timing_live <= reset_na OR timing_reset_na;

  -- MiSTer must keep receiving pixels and sync while the machine resets.
  PROCESS (clk, timing_live) IS
  BEGIN
    IF timing_live = '0' THEN
      ce_pix_l <= '0';
      de_l <= '0';
      hb_l <= '1';
      vb_l <= '1';
      hs_l <= '1';
      vs_l <= '1';
    ELSIF rising_edge(clk) THEN
      ce_pix_l <= brclk_ena;
      IF brclk_ena = '1' THEN
        de_l <= active AND reset_na;
        hb_l <= hblank;
        vb_l <= vblank;
        hs_l <= to_std_logic(hpos < 18);
        vs_l <= to_std_logic(vpos < 3);
      END IF;
    END IF;
  END PROCESS;

  repeat_last <= to_integer(shift_left(to_unsigned(1, 5), x_shift)) - 1;

  active     <= NOT hblank AND NOT vblank;
  need_entry <= active AND NOT shift_active AND
                to_std_logic(gap_cnt = 0) AND fifo_valid;

  fifo_pop <= need_entry AND brclk_ena;

  PROCESS (clk, reset_na) IS
  BEGIN
    IF reset_na = '0' THEN
      shift_active <= '0';
      shift_cnt    <= 0;
      gap_cnt      <= (OTHERS => '0');
      dot_repeat   <= 0;
      idx_l <= (OTHERS => '0');
      r_l <= (OTHERS => '0');
      g_l <= (OTHERS => '0');
      b_l <= (OTHERS => '0');

    ELSIF rising_edge(clk) THEN
      IF brclk_ena = '1' THEN
        IF active = '0' THEN
          shift_active <= '0';
          shift_cnt    <= 0;
          gap_cnt      <= (OTHERS => '0');
          dot_repeat   <= 0;

        ELSIF shift_active = '1' THEN
          IF dot_repeat < repeat_last THEN
            dot_repeat <= dot_repeat + 1;
          ELSE
            dot_repeat <= 0;
            shift_reg <= shift_reg(6 DOWNTO 0) & '0';
            IF shift_cnt = 0 THEN
              shift_active <= '0';
            ELSE
              shift_cnt <= shift_cnt - 1;
            END IF;
          END IF;

        ELSIF gap_cnt /= 0 THEN
          gap_cnt <= gap_cnt - 1;

        ELSIF fifo_valid = '1' THEN
          IF fifo_entry.is_gap = '1' THEN
            IF fifo_entry.payload = 0 THEN
              gap_cnt <= (OTHERS => '0');
            ELSE
              gap_cnt <= fifo_entry.payload - 1;
            END IF;
          ELSE
            shift_color  <= fifo_entry.color;
            shift_active <= '1';
            -- Bit 7 is displayed on the same clock as the FIFO pop.
            IF x_shift = 0 THEN
              shift_reg  <= fifo_entry.payload(6 DOWNTO 0) & '0';
              shift_cnt  <= 6;
              dot_repeat <= 0;
            ELSE
              shift_reg  <= fifo_entry.payload;
              shift_cnt  <= 7;
              dot_repeat <= 1;
            END IF;
          END IF;
        END IF;

        idx_l <= idx_c;
        IF show = '1' THEN
          r_l <= r_c;
          g_l <= g_c;
          b_l <= b_c;
        ELSE
          r_l <= (OTHERS => '0');
          g_l <= (OTHERS => '0');
          b_l <= (OTHERS => '0');
        END IF;
      END IF;
    END IF;
  END PROCESS;

  fresh_data <= (NOT shift_active) AND to_std_logic(gap_cnt = 0) AND
                fifo_valid AND (NOT fifo_entry.is_gap);
  in_object  <= shift_active OR fresh_data;
  obj_bit    <= shift_reg(7) WHEN shift_active = '1' ELSE fifo_entry.payload(7);
  obj_color  <= shift_color  WHEN shift_active = '1' ELSE fifo_entry.color;

  obj_idx <= obj_color WHEN in_object = '1' AND obj_bit = '1'
             ELSE background(4 DOWNTO 0);
  idx_c   <= obj_idx XOR final_mod(4 DOWNTO 0) WHEN composer_visible = '1' ELSE
             (OTHERS => '0');

  intensity <= idx_c(4 DOWNTO 3) WHEN four_level_intensity = '1' ELSE
               idx_c(4) & idx_c(4);

  -- Experimental four-level DAC mapping; analog levels need hardware comparison.
  WITH intensity SELECT off_l <=
    x"00" WHEN "00", x"40" WHEN "01", x"80" WHEN "10", x"C0" WHEN OTHERS;
  WITH intensity SELECT on_l <=
    x"A0" WHEN "00", x"C0" WHEN "01", x"E0" WHEN "10", x"FF" WHEN OTHERS;

  r_c <= on_l WHEN idx_c(0) = '1' ELSE off_l;
  g_c <= on_l WHEN idx_c(1) = '1' ELSE off_l;
  b_c <= on_l WHEN idx_c(2) = '1' ELSE off_l;

  show <= active AND video_en AND composer_visible;

  ce_pix <= ce_pix_l;
  idx    <= idx_l;
  r      <= r_l;
  g      <= g_l;
  b      <= b_l;
  de     <= de_l;
  hs     <= hs_l;
  vs     <= vs_l;
  hb     <= hb_l;
  vb     <= vb_l;

END ARCHITECTURE rtl;
