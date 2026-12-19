# Coding Agent Prompt — Godot 3D Robot Prototype

You are implementing an exploratory **Godot 4.x 3D prototype** on top of an existing standalone C++20 WASM-based robot simulator. The prototype must validate 3 user-facing scenarios: (1) tracked chassis module assembly, (2) resource scanning → obstacle-aware navigation → robot-arm pickup → cargo storage, and (3) radio- and camera-based **guest-programmed** teleoperation around obstacles.

## REQUIRED FIRST ACTIONS

1. Read `GODOT_3D_ROBOT_PROTOTYPE_DESIGN.md`, `robot_simulator_spec_v0.3.md`, and `robot_simulator_M6B_M6D_design.md` (locate them in repository; if missing, report rather than invent contents).
2. Inspect the actual repository. The user reports M6A implemented; M6B–M6D were designed later and **must not be assumed implemented**. Discover actual build system, public C++ APIs, Windows support, guest ABI, DMA/controller/IRQ implementation, current tests, and any existing Godot project.
3. Create `docs/GODOT_INTEGRATION_BASELINE.md`: verified implementation coverage, concrete paths, actual entry points, compatibility risks, and minimal adapter plan. List any blocked functionality explicitly.
4. Verify available Godot 4.x version, matching `godot-cpp` version, compiler/toolchain and build command. Reuse dependencies already installed; do not invent a working environment.

## IMPLEMENT IN STAGES (complete each, test, then proceed)

**P0 Bootstrap:** create minimal Godot 4.x 3D project with graybox yard, fixed-simulation Host loop, and native bridge to existing simulator (prefer minimal GDExtension with compatible `godot-cpp` where needed). Load and execute a real Guest WASM program; keep simulator engine-independent. Document Windows build and run.

**P1 Assembly:** one tracked robot chassis, predefined mount anchors, placeholder module meshes, add/remove `Arm`, `ResourceScanner`, `CargoBox`, `Camera`, `Radio`, constraints for payload/power/slots, and deterministic creation of hardware/device/pin configurations. No free placement CAD editor. Mounting must not automatically bypass configuration/driver requirements.

**P2 Host peripherals:** implement minimal Host-defined scanner/motor/arm/cargo devices and their Simulator Core bridge adapters; keep Godot world queries and physics on main thread at barriers. All robot-facing commands and data must flow through guest drivers, controller protocol, and accepted transactions. Confirm DMA and interrupt ordering with existing tests.

**P3 Autonomous collection:** create 3 finite salvage targets and 3 obstacles; provide WASM sample program driving scanner → route request (only via sensed/known geometry) → chassis controller → arm command → cargo. For first demo simplified arm reach/pick animation and known-map navigation are acceptable only if explicit, bounded, and not omniscient. Test occlusion, unreachable resources, robot collisions, full cargo, and repeated result consistency.

**P4 Teleoperation:** implement terminal UI input packetization and camera-frame display, wireless link model, robot radio receive, guest WASM receive/drive logic, camera frame capture and explicit guest-controlled send. Use opaque frame handles and Godot SubViewport display with virtual bandwidth accounting if existing bridge lacks raw image support. Do NOT have terminal directly control robot motors; do NOT always display robot camera automatically; no guest receiver or streaming command means no corresponding control/video. Bounded queues, loss handling, power checks, timeout-safe stop. No real codec or full-image guest memory copy necessary.

**P5 Verification:** add integration tests + README/build scripts and produce `docs/GODOT_PROTOTYPE_TEST_RESULTS.md` with actual commands, recorded outputs, pass/fail/pending, screenshots or log examples when available. Keep old simulator tests passing and demonstrate at least one CLI/host-boundary test of added functionality.

## STRICT CONSTRAINTS

- Never rewrite existing WASM VM, CU scheduler, MMIO, RTC, Sleep, DMA or IRQ without a documented compatibility reason. Preserve M6A.
- M6B–M6D interface designs are design documents, not a guarantee of code. If missing, implement smallest compatible prerequisite and note scope.
- Simulator core stays pure C++20; Godot binding must be a thin adapter. Guest programs cannot directly call Godot scenes.
- Enforce installed hardware capability: range/FOV/occlusion/refresh/power for scanner; mounted modules and valid pin/protocol configuration; physical arm reach and cargo limits.
- Only pre-existing program actions cause remote steering, camera streaming and pickup. Do not cheat with hardwired Godot actions that skip the Guest VM.
- Keep current simulation Tick semantics; no sub-tick DMA/protocol. No worker thread touches Godot nodes.
- Godot 3D coordinate convention is Y-up; make transformations explicit and do not leak engine vectors into simulator headers.
- No complex art, procedural terrain, weather/interference, survival system, enemy AI, drone or spider locomotion, full IK, JIT or Python runtime in this scope.
- Prefer maintainable working vertical slices to placeholder APIs; clearly mark any mock/fallback. Never claim tests passed unless run.

## SUCCESS CONDITION

A developer can clone the repository, build on Windows using documented steps, launch Godot, assemble a tracked robot, run a WASM program that scans/collects finite salvage via real device interfaces, then swap to a camera+radio configuration and use a distinct WASM program to drive by radio while receiving explicitly transmitted camera view. Missing device/driver/link must cause documented observable failure. Report exact verified behavior and remaining limitations.

Proceed without requesting clarification for noncritical details: use conservative graybox defaults and document any provisional decisions. If core integration is blocked, implement and demonstrate the furthest testable stage, explain blockers, and leave the repository in a buildable state.
