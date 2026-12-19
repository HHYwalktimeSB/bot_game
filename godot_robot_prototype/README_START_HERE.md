# Godot 3D Robot Prototype — Handoff Pack

## Read in this order

1. `GODOT_3D_ROBOT_PROTOTYPE_DESIGN.md` — current 3D prototype requirements; overrides old Axmol/2D assumptions for game frontend.
2. `robot_simulator_spec_v0.3.md` — existing independent C++ simulator architecture and non-negotiable VM semantics.
3. `robot_simulator_M6B_M6D_design.md` — Peripheral Bridge integration contracts (design, not assumed implemented).
4. `CODING_AGENT_PROMPT.md` — instructions to implement P0–P5 in the actual code repository.

## Important status note

The design documents are not a source-code audit. User reports M6A is implemented. Actual M6B–M6D implementation state must be discovered from repository. A game engine change does not imply rewriting the existing simulator.

## Three acceptance scenes

- Assembly: tracked chassis + interchangeable arm, scanner, cargo, camera and radio modules, fixed mounting points.
- Autonomous collection: installed scanner and guest program detect nearby finite salvage, navigate around obstacles, collect with arm and place in cargo.
- Teleoperation: only an explicitly written guest program can receive radio commands and send camera frames to player terminal; obstacle-aware manual remote operation.

All visuals may be primitive Godot meshes. No world generation, production art, enemy threats, bullet-time, or advanced 3D animation is required.
