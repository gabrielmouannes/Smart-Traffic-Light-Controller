# 🚦 Smart Traffic Light Controller

![Assembly](https://img.shields.io/badge/Language-HCS12%20Assembly-blue)
![Microcontroller](https://img.shields.io/badge/MCU-MC9S12DT256-orange)
![Embedded Systems](https://img.shields.io/badge/Embedded-Systems-green)

## Project Overview

An adaptive two-road traffic light controller implemented entirely in **HCS12 assembly** using the **MC9S12DT256 microcontroller** and PBMCUSLK development board.

The system dynamically manages traffic based on measured density while accommodating emergency vehicles, pedestrian requests, and heavy traffic conditions.

Developed as a team project for **COE 324 — Microprocessors Lab, Lebanese American University (LAU), Fall 2026**.

## Key Features

- **Adaptive Traffic Scheduling:** Green-light durations dynamically adjusted between 5 and 15 seconds based on traffic density.
- **Fair Scheduling:** Prevents either road from receiving more than two consecutive normal green phases.
- **Emergency Priority:** Interrupt-driven emergency requests with priority access to Road A.
- **Pedestrian Crossing:** Dedicated 8-second all-red phase accompanied by a 1 kHz audible signal.
- **Heavy Traffic Detection:** Congestion detection with an intermittent 5 kHz warning signal.
- **Real-Time LCD Monitoring:** Displays traffic states, remaining time, pedestrian crossing, and congestion status.

## System Architecture

| Component | Function |
|---|---|
| MC9S12DT256 | Main microcontroller |
| Potentiometers | Simulated traffic density measurements |
| ATD Module | Analog-to-digital conversion |
| LEDs | Traffic light representation |
| DIP Switches | Pedestrian crossing requests |
| External Interrupt | Emergency vehicle detection |
| MCCNT Timer | Phase timing and countdown |
| PWM | Audible warning signals |
| SPI & LCD | Real-time system status |

## Control Logic

The controller compares the traffic densities of both roads, selects the road to serve, and calculates its green-light duration:

$$
T_{\text{green}} = 5 + \left\lfloor\frac{10D}{255}\right\rfloor
$$

where $D$ is the measured 8-bit traffic density.

The normal traffic sequence consists of:

1. Green light — 5 to 15 seconds
2. Yellow light — 3 seconds
3. All-red phase — 2 seconds
4. Road selection for the next cycle

Emergency and pedestrian requests are incorporated into this sequence through priority-based decision-making while maintaining yellow and all-red transitions.

## Embedded Systems Implementation

The project integrates multiple microcontroller peripherals through register-level programming in assembly.

Interrupt service routines handle timing and emergency events, while the main program manages traffic sequencing, sensor measurements, LCD updates, and priority logic.

The implementation demonstrates practical experience with:

- Assembly programming
- Microcontroller register configuration
- Interrupt-driven programming
- Analog-to-digital conversion
- PWM signal generation
- SPI communication
- State-based control logic
- Hardware integration and debugging

## Project Files

- [Assembly Source Code](main.asm)
- [Technical Report](Traffic_Light_Controller_Report.docx)
- [Project Presentation](Traffic_Controller_Presentation.pptx)

## Hardware Demonstrations

Both hardware demonstration videos are available through GitHub Releases:

- [Hardware Demonstration 1](https://github.com/gabrielmouannes/smart-traffic-light-controller/releases/download/v1.0/demo-1.mp4)
- [Hardware Demonstration 2](https://github.com/gabrielmouannes/smart-traffic-light-controller/releases/download/v1.0/demo-2.mp4)

---

**Team Project — Lebanese American University, Fall 2026**
