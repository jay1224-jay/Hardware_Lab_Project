# Dual-FPGA Baseball Game

An interactive 2D baseball game developed using two FPGA development boards. The project simulates a baseball pitching and batting experience, with each FPGA responsible for one player's actions. The boards communicate through PMOD to exchange game data and coordinate gameplay.

## Table of Contents

- [Project Overview](#project-overview)
- [Gameplay](#gameplay)
- [System Architecture](#system-architecture)
- [Communication](#communication)
- [Project Structure](#project-structure)
- [Hardware Requirements](#hardware-requirements)
- [Development Environment](#development-environment)
- [Implementation Plan](#implementation-plan)

## Project Overview

This project aims to implement a two-player baseball game using two FPGA boards.

The game adopts a **2D side-view perspective**, allowing players to observe the pitching, batting, and ball flight trajectory.

Each FPGA independently handles its own game logic and VGA display. Communication between the two boards enables the pitcher and batter to interact in real time.

The main objectives are:
- Implement communication between two FPGA boards.
- Simulate ball movement and flight trajectories.
- Implement joystick-based player controls.
- Detect collisions between the baseball and the bat.
- Render game graphics using VGA.

## Gameplay

### Pitcher

The Pitcher FPGA is responsible for:
- Reading joystick input.
- Controlling the pitching direction and action.
- Calculating the baseball's position and movement.
- Sending ball position data to the Batter FPGA.
- Displaying the pitching scene through VGA.

### Batter

The Batter FPGA is responsible for:
- Reading joystick input.
- Controlling the batter's movement and swing.
- Receiving ball position data from the Pitcher FPGA.
- Detecting collisions between the ball and the bat.
- Determining whether the batter successfully hits the ball.
- Displaying the batting scene and ball flight trajectory through VGA.
- Showing the 100x100 pitcher image and a white baseball in the upper half of the VGA scene, with the batting area below.
- Using `btnL` to return from the hit-flight scene to Scene 1.
- Rendering a solid-color field whose downward-pointing triangle converges at the center of the strike zone; its white side lines are hidden inside the zone.
- Rendering the incoming ball at its continuously updated position supplied by the ball-data source.
- Displaying the batter bitmap at 150x19 pixels, scaled from its 150x15 source.
- Moving the bat continuously from the stick's center-relative deflection while keeping its center inside the strike zone.
- Limiting valid contact to the leftmost 60% of the bat, split into three equal sections that launch left, straight, or right trajectories.
- Receiving `{pitch_type[1:0], x[4:0], y[4:0]}` over the PMOD handshake. The 5-bit coordinates span the 32x32 strike zone and are scaled to its 110x110-pixel display area. The batter derives elapsed pitch time locally at 17 ms per VGA frame; swinging only counts as a hit from 900 through 1100 ms.
- Starting with a hollow bat for positioning; `btnR` swings it solid and checks for a hit. A hit enters Scene 2, while a miss restores the hollow bat. Both buttons use a 10 ms debounce and single-cycle pulse generation in the pixel-clock domain.

The `batter` module defaults to `TEST_BALL_ANIMATION=0`, receiving live pitch updates through the PMOD handshake. The packet is `{pitch_type[1:0], x[4:0], y[4:0]}`; x/y values 0 through 31 map to pixel coordinates 265 through 374 and 220 through 329 inside the strike zone. Elapsed time is generated locally at 17 ms per VGA frame and resets after three consecutive frame boundaries without a packet. Set `TEST_BALL_ANIMATION=1` to use the local `trajectory_batter` demo, which automatically cycles through all four pitch types (4-seam, curve, split, and sinker). The incoming ball grows from radius 4 to 12 pixels as it approaches. On a hit, the left, center, or right 20% section of the hittable bat selects a parabolic path toward screen X=120, 320, or 520, respectively. In the behind-the-plate scene, the ball starts near home plate, arcs upward, descends toward the outfield, and shrinks with distance. A pitch that passes 1100 ms without a hit resolves as a strike; on a miss/strike, the test animation waits 180 VGA frames (about three seconds) before restarting.

On the batter board, `sw[0]` enables debug overlays without changing gameplay. Scene 1 marks the current ball position with a crosshair, outlines and tints the hittable 60% of the bat, and colors the ball red from 900 through 1100 ms (white otherwise). Scene 2 shows a cyan dotted trace of the ball's parabolic flight path.

## System Architecture

The system consists of two independent FPGA boards.

| Component | Responsibility |
|---|---|
| Pitcher FPGA | Pitching logic and ball trajectory calculation |
| Batter FPGA | Batting logic and collision detection |
| PMOD Interface | Data communication between FPGA boards |
| Joystick | Player input |
| VGA | Game graphics and animation |

### Data Flow

1. The pitcher initiates a pitch.
2. The Pitcher FPGA calculates the ball's position.
3. Ball position data is transmitted to the Batter FPGA through PMOD.
4. The batter controls the bat using a joystick.
5. The Batter FPGA checks for collisions.
6. The game determines the batting result and displays the corresponding animation.

## Communication

The two FPGA boards communicate through PMOD connectors.

The batter receiver uses a 12-bit packet bus, `pmod_valid_in`, and `pmod_ack_out`. In `batter.xdc`, packet bits `[7:0]` are on JB, bits `[11:8]` are on JC1-JC4, valid is on JC7, and acknowledge is on JC8. Wire these signals to the corresponding transmitter data, valid, and ack signals on the other FPGA.

A handshake protocol coordinates data transmission and reception to reduce data loss and ensure reliable communication. The packet bit layout is `{pitch_type[1:0], x[4:0], y[4:0]}`.

The initial implementation focuses on transmitting ball position information from the Pitcher FPGA to the Batter FPGA.

## Project Structure

```text
.
├── batter.sv              # Batter-side game logic
├── batter_collision.sv    # Timed ball/bat collision and miss detection
├── pitcher.sv             # Pitcher-side game logic
├── handshake.sv           # PMOD communication and handshake protocol
├── trajectory_batter.sv   # Batter-view pitch trajectory and four pitch types
├── trajectory_pitcher.sv  # Pitcher-view pitch trajectory and four pitch types
├── vga_main.sv             # VGA display integration
├── group16_proposal.pdf    # Project proposal
└── README.md
```

Game state control and other supporting modules may be introduced as the implementation develops.

## Hardware Requirements

- 2 FPGA development boards
- PMOD connectors and jumper wires
- Joysticks for player input
- VGA-compatible displays
- VGA cables

The game renders on a 640x480 active VGA raster. Joystick positions use a
320x240 logical range and are scaled to match the display.

## Development Environment

| Tool / Language | Purpose |
|---|---|
| SystemVerilog | Hardware description and game logic |
| Xilinx Vivado | FPGA synthesis, implementation, and programming |
| Icarus Verilog | HDL simulation and testing |

The focused incoming-pitch trajectory test can be run with:

```sh
iverilog -g2012 -DTRAJECTORY_BATTER_TEST -o trajectory_batter_test.vvp trajectory_batter.sv trajectory_batter_test.sv
vvp trajectory_batter_test.vvp
```

The live renderer test, including the debug overlays, can be run with:

```sh
iverilog -g2012 -DVGA_RENDER_TEST -o vga_render_live_test.vvp vga_render.sv batter_collision.sv vga_render_live_test.sv
vvp vga_render_live_test.vvp
```

## Implementation Plan

### Week 1 — Architecture and Communication
- Define the system architecture and module interfaces.
- Configure PMOD pin assignments.
- Implement and test the REQ/ACK handshake protocol.
- Test data transmission between the two FPGA boards.

### Week 2 — Game Logic and Graphics
- Implement pitching and batting controls.
- Develop ball trajectory calculation.
- Implement collision detection.
- Develop VGA graphics for both players.

### Week 3 — Integration and Testing
- Integrate all modules on both FPGA boards.
- Test communication and gameplay.
- Debug timing, graphics, and game logic.
- Complete the final demonstration.

## Project Documentation

Refer to [`group16_proposal.pdf`](group16_proposal.pdf) for the detailed project proposal.