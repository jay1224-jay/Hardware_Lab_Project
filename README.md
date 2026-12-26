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
- Moving the scene-one ball toward the strike-zone center after a three-second delay.
- Displaying the 150x150 batter image from block memory just left of the zone border.
- Moving the bat continuously from the stick's center-relative deflection while keeping its center inside the strike zone.
- Starting with a hollow bat for positioning; `btnR` swings it solid and checks for a hit. A hit enters Scene 2, while a miss restores the hollow bat and restarts the pitch timer.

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

The communication interface uses:
- **DATA[7:0]:** 8-bit data bus for transferring game information.
- **REQ (Request):** Indicates that the sender has valid data.
- **ACK (Acknowledge):** Indicates that the receiver has received the data.

A handshake protocol coordinates data transmission and reception to reduce data loss and ensure reliable communication.

The initial implementation focuses on transmitting ball position information from the Pitcher FPGA to the Batter FPGA.

## Project Structure

```text
.
├── batter.sv              # Batter-side game logic
├── pitcher.sv             # Pitcher-side game logic
├── handshake.sv           # PMOD communication and handshake protocol
├── trajectory.sv          # Ball movement and trajectory calculation
├── vga_main.sv             # VGA display integration
├── group16_proposal.pdf    # Project proposal
└── README.md
```

Additional modules, such as collision detection and game state control, may be introduced as the implementation develops.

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