/*
 * Copyright (c) 2026 Miguel Angel Méndez Méndez y Enrique Zamora Gallardo
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

// =============================================================================
// tt_um_random_walk -- TinyTapeout TTGF26a tile (1x1): parallel random walkers
// [FEATURES v3: step button + debounced reset, always-on row-scanned display]
//
// Pin map (v3):
//   ui_in[0]    reset_all    : raw reset button -> debounced; force origin
//   ui_in[1]    step         : raw step button -> debounced; one pulse/clean press
//   ui_in[3:2]  count_sel    : walker_count - 1 in {0..3} -> 1..4 walkers
//   ui_in[5:4]  seed_sel     : selects one of 4 preset seed sets
//   ui_in[6]    seed_mode    : 0 = preset set, 1 = entropy capture
//   ui_in[7]    walls        : 0 = wrap around, 1 = bounce at the edges
//
// v3 changes (Option A -- no new parts, on-tile mux kept):
//   * ui_in[1] is now a STEP button (was continuous `run`): each debounced
//     press produces a one-cycle `step_pulse`, so every active walker advances
//     exactly one step per press and freezes on release (full 8x8 visible).
//   * ui_in[0] (reset_all) is now debounced too, giving a clean entropy-capture
//     edge and glitch-free origin reset.
//   * Row-scanned display is unchanged (always on).
//
// Seed generation, entropy capture, walker internals, collision detection and
// the row-scanned LED driver are unchanged from FEATURES v2.
// =============================================================================

module tt_um_random_walk (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
    input  wire       ena,      // always 1 when the design is powered
    input  wire       clk,      // clock
    input  wire       rst_n     // reset_n - low to reset
);

  localparam WIDTH = 3;         // bits per axis -> 8x8 grid
  localparam N     = 4;         // max workers

  // ---- control decode (raw buttons, debounced below) -------------------------
  wire        step_raw  = ui_in[1];   // step button (debounced -> step_pulse)
  wire        reset_raw = ui_in[0];   // reset_all button (debounced)
  wire [1:0]  count_sel = ui_in[3:2]; // walker_count - 1 in {0..3} -> 1..4 walkers
  wire [1:0]  seed_sel  = ui_in[5:4]; // preset seed set select
  wire        seed_mode = ui_in[6];   // 0 = preset set, 1 = entropy capture
  wire        walls     = ui_in[7];   // 0 = wrap, 1 = bounce at edges

  // ---- debounce both buttons (10 ms @ 25 MHz) --------------------------------
  wire step_db, reset_db;
  debounce #(.CLK_HZ(25_000_000), .DEBOUNCE_MS(10), .CNT_W(18))
      db_step  (.clk(clk), .rst_n(rst_n), .btn_raw(step_raw),  .btn_out(step_db));
  debounce #(.CLK_HZ(25_000_000), .DEBOUNCE_MS(10), .CNT_W(18))
      db_reset (.clk(clk), .rst_n(rst_n), .btn_raw(reset_raw), .btn_out(reset_db));

  // One-cycle pulse on each clean step-button press.
  reg step_q;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) step_q <= 1'b0;
    else        step_q <= step_db;
  end
  wire step_pulse = step_db & ~step_q;

  // Internal reset: low while chip reset OR debounced reset_all is active.
  wire rst_int = rst_n & ~reset_db;

  // ---- active mask (LSB-first): count field -> 1..4 active walkers ----------
  wire [N-1:0] active;
  assign active = (count_sel == 2'd0) ? 4'b0001 :
                  (count_sel == 2'd1) ? 4'b0011 :
                  (count_sel == 2'd2) ? 4'b0111 :
                                        4'b1111;

  // ---- seed generation (unchanged from v2) -----------------------------------
  localparam [15:0] BASE0 = 16'h8029;
  localparam [15:0] BASE1 = 16'hA3E5;
  localparam [15:0] BASE2 = 16'h1234;
  localparam [15:0] BASE3 = 16'hDEAD;
  localparam [15:0] SCR0  = 16'h0000;
  localparam [15:0] SCR1  = 16'h2D6B;
  localparam [15:0] SCR2  = 16'h5A5A;
  localparam [15:0] SCR3  = 16'hC3E1;

  wire [15:0] scramble = (seed_sel == 2'd0) ? SCR0 :
                         (seed_sel == 2'd1) ? SCR1 :
                         (seed_sel == 2'd2) ? SCR2 : SCR3;

  // Entropy counter: free-runs from chip power-on reset (rst_n) only. It is
  // NOT affected by reset_all, so its value at a manual reset_all press
  // depends on the elapsed time since power-on (button-timing entropy).
  reg [15:0] ent;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) ent <= 16'h0000;
    else        ent <= ent + 16'd1;
  end

  // Capture ent on the debounced ASSERTION edge of reset_all (button press).
  reg reset_db_q;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) reset_db_q <= 1'b0;
    else        reset_db_q <= reset_db;
  end
  wire press = reset_db & ~reset_db_q;

  reg [15:0] cap;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) cap <= 16'h0000;
    else if (press) cap <= ent;
  end

  wire [15:0] X = seed_mode ? cap : scramble;

  // Per-walker seed; LSB forced to 1 in entropy mode (never zero).
  wire [15:0] s0 = (BASE0 ^ X) | (seed_mode ? 16'h0001 : 16'h0000);
  wire [15:0] s1 = (BASE1 ^ X) | (seed_mode ? 16'h0001 : 16'h0000);
  wire [15:0] s2 = (BASE2 ^ X) | (seed_mode ? 16'h0001 : 16'h0000);
  wire [15:0] s3 = (BASE3 ^ X) | (seed_mode ? 16'h0001 : 16'h0000);

  // ---- N parallel walkers (step_en from step_pulse) ---------------------------
  wire [WIDTH-1:0] x0,y0,x1,y1,x2,y2,x3,y3;
  random_walker w0 (.clk(clk), .rst_n(rst_int), .seed(s0), .walls(walls),
                    .step_en(active[0] & step_pulse), .x(x0), .y(y0));
  random_walker w1 (.clk(clk), .rst_n(rst_int), .seed(s1), .walls(walls),
                    .step_en(active[1] & step_pulse), .x(x1), .y(y1));
  random_walker w2 (.clk(clk), .rst_n(rst_int), .seed(s2), .walls(walls),
                    .step_en(active[2] & step_pulse), .x(x2), .y(y2));
  random_walker w3 (.clk(clk), .rst_n(rst_int), .seed(s3), .walls(walls),
                    .step_en(active[3] & step_pulse), .x(x3), .y(y3));

  // ---- collision detection: any active pair sharing a cell -------------------
  wire coll;
  assign coll =
       (active[0] & active[1] & (x0==x1) & (y0==y1)) |
       (active[0] & active[2] & (x0==x2) & (y0==y2)) |
       (active[0] & active[3] & (x0==x3) & (y0==y3)) |
       (active[1] & active[2] & (x1==x2) & (y1==y2)) |
       (active[1] & active[3] & (x1==x3) & (y1==y3)) |
       (active[2] & active[3] & (x2==x3) & (y2==y3));

  // ---- row-scanned LED-matrix driver (unchanged, always on) ------------------
  reg [15:0] div;                   // free-running clock divider
  wire [2:0] row = div[14:12];      // scanned row (0..7); full frame = 2^15 clk -> ~763 Hz @25 MHz
  always @(posedge clk or negedge rst_int) begin
    if (!rst_int) div <= 16'h0000;
    else          div <= div + 1'b1;
  end

  // ---- scanned-row decode (replaces the 64-bit occ bitmap + row mux) ---------
  wire [7:0] col0 = 8'h01 << x0;
  wire [7:0] col1 = 8'h01 << x1;
  wire [7:0] col2 = 8'h01 << x2;
  wire [7:0] col3 = 8'h01 << x3;
  wire [7:0] rowbits;
  assign rowbits = ({8{active[0] & (y0 == row)}} & col0) |
                   ({8{active[1] & (y1 == row)}} & col1) |
                   ({8{active[2] & (y2 == row)}} & col2) |
                   ({8{active[3] & (y3 == row)}} & col3);

  // ---- tile outputs (all output pins must be assigned per the TT template) --
  assign uo_out  = rowbits;                  // LED matrix columns of the scanned row
  assign uio_out = (8'h01 << row) | {8{coll}};  // 1-hot row select; all-high on collision
  assign uio_oe  = 8'hFF;                    // drive all 8 IO lines as outputs

  // Unused inputs (template rule: list them to prevent warnings)
  wire _unused = &{ena, uio_in, 1'b0};

endmodule
// =============================================================================
// random_walker.v (features v2) -- a single 2D random walker on a
// (2^WIDTH)x(2^WIDTH) grid.
//
// Changes vs. the promoted v1:
//   * SEED is no longer a parameter: the top tile supplies a runtime 16-bit
//     seed on the `seed` port (loaded while rst_n is low).
//   * New `walls` input: 1 = bounce (reflect) at the grid edge,
//     0 = wrap to the opposite side (original behavior).
// Everything else is unchanged: direction from {lfsr[7], lfsr[0]}
// (00 up, 01 down, 10 left, 11 right) of the pre-advance state, then one
// Galois advance (primitive mask 16'h8029, period 2^16-1 = 65535).
//
// Default configuration (seed = 16'h8029/A3E5/1234/DEAD supplied by the top,
// walls = 0) is bit-identical to v1: the existing golden trace still passes.
// =============================================================================
`default_nettype none

module random_walker #(
  parameter WIDTH = 3        // bits per axis -> 8x8 grid for WIDTH=3
)(
  input                  clk,
  input                  rst_n,     // async active-low reset (loads `seed`)
  input  [15:0]          seed,      // LFSR initial state loaded on reset
  input                  walls,     // 0 = wrap around, 1 = bounce at the edges
  input                  step_en,   // 0 => freeze position and LFSR
  output reg [WIDTH-1:0] x,         // column index
  output reg [WIDTH-1:0] y          // row index
);
  localparam [15:0]       MASK = 16'h8029;   // primitive -> maximal period
  localparam [WIDTH-1:0]  MAX  = {WIDTH{1'b1}};                 // 7
  localparam [WIDTH-1:0]  ONE  = {{(WIDTH-1){1'b0}}, 1'b1};     // 1
  localparam [WIDTH-1:0]  LAST = MAX - 1'b1;                    // 6
  localparam [WIDTH-1:0]  ZERO = {WIDTH{1'b0}};

   reg [15:0] lfsr;
  reg        lfsr_ld;            // 0 => load `seed` on the next clock

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      x       <= ZERO;
      y       <= ZERO;
      lfsr    <= 16'h0001;         // constant reset value -> library DFF
      lfsr_ld <= 1'b0;
    end else if (!lfsr_ld) begin
      lfsr    <= seed;             // synchronous seed load, 1 clock after reset
      lfsr_ld <= 1'b1;
    end else if (step_en) begin
    // 2 direction bits: bit7 (axis) + bit0 (sign), far apart in the register.
      //   {lfsr[7], lfsr[0]} = 00 up, 01 down, 10 left, 11 right
      case ({lfsr[7], lfsr[0]})
        2'b00: y <= (y == 0)   ? (walls ? ONE : MAX) : y - 1'b1;   // up
        2'b01: y <= (y == MAX) ? (walls ? LAST : ZERO) : y + 1'b1; // down
        2'b10: x <= (x == 0)   ? (walls ? ONE : MAX) : x - 1'b1;   // left
        default: x <= (x == MAX) ? (walls ? LAST : ZERO) : x + 1'b1; // right
      endcase
      // advance Galois LFSR one step
      lfsr <= (lfsr >> 1) ^ ((lfsr[0] ? MASK : 16'h0000));
    end
  end
endmodule
// =============================================================================
// debounce.v -- button debouncer + synchronizer (FEATURES v3, Option A)
//
// Raw button level -> 2-FF synchronizer -> stability counter. The committed
// output `btn_out` changes only after the synchronized level has stayed
// OPPOSITE to it for LIMIT consecutive clocks. LIMIT = CLK_HZ*DEBOUNCE_MS/1000
// = 250,000 = 10 ms @ 25 MHz. Bounces shorter than DEBOUNCE_MS are ignored.
//
// rst_n is the chip reset (async active-low); reset_all is NOT used here, so a
// button press can never reset the debouncer mid-press.
// =============================================================================
`default_nettype none

module debounce #(
  parameter integer CLK_HZ      = 25_000_000,
  parameter integer DEBOUNCE_MS = 10,
  parameter integer CNT_W       = 18,       // 2^18 = 262144 >= 250000
  parameter integer LIMIT       = 250000    // 10 ms @ 25 MHz; overridable for fast sim
)(
  input  wire clk,
  input  wire rst_n,     // async active-low chip reset
  input  wire btn_raw,   // raw button level (active-high)
  output wire btn_out    // debounced + synchronized (active-high)
);


  reg             sync1, sync2;
  reg [CNT_W-1:0] cnt;
  reg             stable;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      sync1  <= 1'b0;
      sync2  <= 1'b0;
      cnt    <= {CNT_W{1'b0}};
      stable <= 1'b0;
    end else begin
      sync1 <= btn_raw;
      sync2 <= sync1;
      if (sync2 != stable) begin
        if (cnt == LIMIT - 1) begin
          stable <= sync2;   // commit after LIMIT stable-opposite clocks
          cnt    <= 0;
        end else begin
          cnt <= cnt + 1'b1;
        end
      end else begin
        cnt <= 0;
      end
    end
  end

  assign btn_out = stable;
endmodule
