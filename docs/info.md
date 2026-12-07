## How it works

The tile implements up to four independent two-dimensional random walkers on an
8 x 8 grid and displays them on a multiplexed LED matrix.

**Walkers.** Each walker is a 16-bit Galois LFSR with the primitive mask 0x8029
(maximal period 65535 steps). The LFSR only advances when the walker is stepped.
On each step the direction is taken from bits {lfsr[7], lfsr[0]} of the state
before the advance: 00 = up, 01 = down, 10 = left, 11 = right. The LFSR is then
advanced once. `ui_in[7]` selects what happens at the edge: 0 = wrap to the
opposite side, 1 = bounce (reflect, so the next step leaves from inside).

**Controls.**

| Pin | Function |
|-----|----------|
| `ui[0]` | reset all (debounced); returns every walker to (0,0) and reloads the seeds |
| `ui[1]` | step (debounced); one clean press = one step for every active walker |
| `ui[3:2]` | number of walkers minus one: 00 = 1, 01 = 2, 10 = 3, 11 = 4 |
| `ui[5:4]` | preset seed set select |
| `ui[6]` | 0 = preset seed set, 1 = entropy capture |
| `ui[7]` | 0 = wrap at the edges, 1 = bounce at the edges |

Inactive walkers are frozen, not displayed and do not participate in collision
detection. All eight bidirectional pins are always driven (`uio_oe = 0xFF`);
`uio_in` and `ena` are unused.

**Seeds.** With `ui_in[6] = 0` the preset set chosen by `ui_in[5:4]` is XORed
into four base seeds; set 0 uses the base seeds 0x8029, 0xA3E5, 0x1234 and
0xDEAD. With `ui_in[6] = 1` an entropy counter (free-running 16-bit counter,
cleared only by the chip reset) is captured on the debounced press edge of the
reset button and XORed into the base seeds, so pressing reset at a different
time after power-up gives a different walk. In entropy mode the LFSR LSB is
forced to 1, so a seed of zero is impossible.

**Buttons.** `ui_in[0]` and `ui_in[1]` both pass through a two-flip-flop
synchronizer and a 10 ms debouncer (250,000 clocks at 25 MHz). A new level is
accepted only after it has been stable for 10 ms, and one clean press of STEP
produces exactly one one-cycle pulse; the walkers then hold their position
until the next press, so a complete picture can be observed. Contact bounces
shorter than 10 ms are ignored.

**Display.** A free-running counter generates the scanned row: `uio_out[7:0]`
carries a one-hot row select and `uo_out[7:0]` carries the column pattern (bit
x set) of every walker whose y equals the current row. The row advances every
4096 clocks, so one eight-row frame takes 32,768 clocks, about 763 frames per
second at 25 MHz. The scan runs continuously, independently of the step
button, and restarts from row 0 on reset.

**Collision.** If two or more active walkers occupy the same cell, `uio_out` is
forced to 0xFF (all row lines high), so the collision is visible at any time.

## How to test

Connect `uio[7:0]` to the rows of an 8 x 8 LED matrix (active high, one-hot)
and `uo[7:0]` to its columns, with series resistors sized for your matrix.
Apply a 25 MHz clock and release the chip reset.

1. Reset. With all inputs low (1 walker, preset set 0, wrap) the walker sits at
   (0,0): the top-left LED lights only while row 0 is scanned.
2. Step. Press `ui_in[1]` once and release. For seed set 0 the first direction
   is down, so the walker goes from (0,0) to (0,1). Each further press moves it
   exactly one more cell.
3. Count. Set `ui_in[3:2]` to 01, 10 or 11 for 2, 3 or 4 walkers. Every press
   moves all active walkers one cell.
4. Collision. With two or more walkers, keep stepping until two land on the
   same cell: all eight row lines go high while the columns still show the
   occupied cell in the scanned row.
5. Walls. With `ui_in[7] = 0` a walker that steps off an edge reappears on the
   opposite side; with `ui_in[7] = 1` it bounces back inside.
6. Seeds. Change `ui_in[5:4]` for a different preset sequence, or set
   `ui_in[6] = 1` and press reset a few seconds after power-up: the walk then
   depends on when the button was pressed.

Because the display is scanned at about 763 frames per second, a bare matrix
(or a camera with a short exposure) is needed to see a stable picture; single
LEDs show the row scan.

The cocotb test in `test/test.py` checks the reset state, the collision flag,
the autonomous row scan and one debounced step, and runs both on the RTL and
on the gate-level netlist.

## External hardware

- An 8 x 8 LED matrix, rows on `uio[7:0]` and columns on `uo[7:0]`, with series
  resistors and row/column drivers if required by the matrix.
- Pushbuttons or switches for reset (`ui[0]`) and step (`ui[1]`).
- Switches or jumpers for the control inputs `ui[7:2]`.
- A 25 MHz clock source (the TinyTapeout demo board provides it).

No other external parts are required.
