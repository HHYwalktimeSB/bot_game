# Godot 3D Robot Prototype — Design & Acceptance Plan

**Status:** Implementation design / prototype only  
**Date:** 2026-11-19  
**Primary language:** C++20 for simulator; GDScript for fast Godot presentation/scene scripting; Godot 4.x GDExtension via matching `godot-cpp` for native bridge where appropriate  
**Targets:** Windows development and CLI; no full game content or production assets

## 0. Source documents and precedence

Read these before implementation:
- `robot_simulator_spec_v0.3.md` — VM baseline: WASM32 interpreter, custom physical RAM/MMIO, CU, RTC, Sleep, IRQ, fixed Tick, DMA, CLI.
- `robot_simulator_M6B_M6D_design.md` — Host-defined peripherals, pin topology, transaction/completion/event bridge, deterministic coordinator-thread exchange, DMA integration and CLI mocks.

**Existing code is the source of truth about what is implemented.** User reports M6A completed and later requested M6B–M6D. **Do not assume M6B–M6D exist until audited.** Older documents mention Axmol/2D: **superseded for the game frontend by Godot 4.x / 3D**. Pure C++ simulator must remain engine independent.

**Current decisions inherited from subsequent planning:**
- A robot = programmable controller + locomotion chassis + fixed mount points + optional modules (power, sensor, radio, camera, cargo, manipulator). Begin with **one tracked chassis**; three size tiers are future variants, not prerequisites for this prototype.
- External-device gameplay behavior belongs to Godot Host; protocol controllers, pins, validated transactions, IRQ and DMA belong to simulator.
- Sensors return **structured observations**, limited by 3D range, FOV, occlusion, sampling period and power. Environment interference is future work; avoid designing API that forbids it.
- Remote control is **a guest program**, not an engine-provided robot-control button. Player terminal can supply input packets and display subscribed camera frames, but the robot must explicitly receive/process packets and initiate outgoing video/data.
- World is fully 3D, Y-up in Godot. No need for procedural large world, enemy AI, survival progression or calendar/Focus Mode to pass this prototype.

## 1. Why this prototype

Prove end-to-end core loop in a **single small, graybox 3D test yard**:

**Scene A — Assembly:** attach/detach a robot arm, resource scanner, cargo box, camera, radio at predefined mounts on a tracked chassis. Visible geometry, validation, mass/power/inventory configuration state.

**Scene B — Autonomous salvage:** arm + resource scanner + cargo box; detect finite nearby salvage, plan a traversable path around obstacles, approach within reach, collect with arm, put into cargo; collected salvage remains absent during the current scene/test and after a scene save/load if persistence is implemented.

**Scene C — Programmed teleoperation:** camera + radio; player terminal sends steering commands by virtual radio; guest application reads incoming packets and issues drive commands; camera frame stream is explicitly enabled and transmitted by guest application; operator sees video and drives around walls. Loss of link must not result in game-side magic movement.

A small successful vertical slice is more valuable than a large system with stubbed interfaces.

## 2. Architecture

```text
Godot 4.x Scene / Input / Camera UI
    │ rendering, UI, geometry, physics queries
    ▼
GodotGameHost (GDScript/C++ adapter)
    │ hardware assembly + world-space peripheral behavior
    │ batch DeviceRequests / DeviceResults / DeviceEvents at safe barriers
    ▼
Simulator Integration Bridge (C++ GDExtension or thin native wrapper)
    │ owns native simulator lifetime; no raw guest pointers to Godot
    ▼
Existing Robot Simulator Core (C++20)
    │ WASM VM, CU, RAM/MMIO, controller, pins, IRQ/RTC, DMA
    ▼
Guest WASM programs + SDK drivers
```

- Godot scenes and nodes are presentation and world queries, not VM execution state.
- Guest programs never call Godot node methods or privileged `find nearest resource` APIs. All sensory results must derive from installed devices with correct driver/configuration and ordinary transfer rules.
- Godot never manipulates guest RAM or IRQ registers directly. Simulator bridge exchanges owned bounded messages.
- **Do not block inside VM workers waiting for Godot.** Godot physics queries and scene mutations occur on the main/coordinator thread at deterministic synchronization points.
- No fake GDScript replacement for the robot's user program; temporary debug overrides are allowed only when clearly labeled and excluded from acceptance tests.

### 2.1 Implementation strategy

**Audit first:** discover real simulator entry points, M6B–M6D progress, Windows build targets, SDK examples, and actual guest ABI; produce `docs/GODOT_INTEGRATION_BASELINE.md`. If the code already has a usable C API / GDExtension, reuse it. Otherwise prefer a **minimal C++ GDExtension** using matching `godot-cpp`, wrapping a stable small facade. A separate headless/CLI integration test remains mandatory. Do not restructure simulator to fit Godot.

**Godot scripts:** GDScript for rapid assembly UI, simple scene state, world physics, camera UI. Complex host logic can migrate to C++ later. No engine-specific types in shared simulator headers.

**Suggested directories (adapt to actual repository):**

```text
simulator/                 # existing, do not move gratuitously
prototype_godot/project.godot
prototype_godot/scenes/test_yard.tscn
prototype_godot/scenes/robot_tracked.tscn
prototype_godot/scenes/terminal.tscn
prototype_godot/scripts/  # world/assembly/host facade
prototype_godot/native/   # optional C++ GDExtension wrapper
prototype_godot/guest/    # WASM guest tests & example programs
prototype_godot/tests/    # smoke and acceptance scripts
```

## 3. Fixed simulation loop

- Use fixed **Simulation Tick** driven by Host (starting prototype choice: 1/60 second or a measured alternative, configurable; do not assume original VM has this rate). Godot rendering may have varying FPS.
- Preserve existing simulator Tick semantics; adapt to Godot physics stepping without changing guest ABI. VM CU budget is derived from configured throughput and elapsed simulation time.
- Coarse world Host events become visible at documented future Tick boundaries. Do **not** add sub-tick protocol or DMA semantics.
- Frame input samples and radio packets are assigned deterministic Tick IDs and bounded queues.
- For this prototype, environment clock runs at simulation speed. Calendar/Focus Mode are not implemented; later Focus Mode slows **overall simulation progression relative to wall time**, while developer terminal stays responsive.
- If a robot control command is last set at Tick N, chassis motion controller maintains or expires it per documented watchdog logic; no physics/VM worker reentrancy.

## 4. Hardware assembly (Scene A)

### 4.1 Data model

Define plain engine-independent descriptors:

```text
RobotHardwareConfig:
  chassis_id, chassis_size, mount_slots[]
  computer_config (CPU modes, RAM, MMIO-capable controller list)
  power_profile / battery
  modules[] (instance_id, type_id, mount_id, mass, watts, interfaces, device_id)
  pin_connections[] (controller_id + pin -> device_id + pin)
```

In the prototype **one tracked chassis, fixed mount transforms and max module counts**. Use different primitive shapes or colored placeholder meshes for types. Keep a stable module ID independent from Godot node names. Power limits, payload limits and compatible mounts reject invalid assembly. Pin topology and protocol capabilities must also be valid; being mounted is not sufficient for working communication.

Recommended module set: `Arm`, `ResourceScanner`, `CargoBox`, `Camera`, `Radio`. Chassis includes a simplified MotorController. Define explicit power source and a default programmable computer. No free sensor/camera data for missing or disabled modules.

### 4.2 User experience

- Simple inspection/assembly screen; show mounted modules and where they attach in 3D.
- Attach/detach while robot is stopped and at safe point; rebuild or reconfigure VM / device topology only through existing supported APIs. If actual VM does not support hot-plug, explicitly recreate it after safe shutdown and document program-state reset.
- Show violations: incompatible mount, too much weight, insufficient power, missing controller/pins/driver.
- No unrestricted CAD-style positioning or articulation editor in MVP.

### 4.3 Acceptance

Correctly mounted modules appear at the correct transforms; hardware config passed to simulator matches UI; detached modules stop giving data; exceeding limits is denied; saving/loading a simple assembly config works if serialization is implemented.

## 5. Scene B — scanner → navigation → arm → cargo

### 5.1 Test yard

- Floor, at least 3 wall/box obstacles, at least 3 finite salvage objects, some behind obstacles, simple 3D collision.
- `ResourceScanner` produces a **structured list of observable resource candidates** (stable IDs, relative or world position with coordinate convention, type, optional quantity/quality) subject to *range, horizontal/vertical FOV, occlusion, cooldown, power*. No direct global `get_all_resources()` access by guest.
- Resource detection must obey actual world occlusion, unless device capability explicitly bypasses it (not needed in MVP).
- Test map may be prebuilt (no infinite procedural generation yet).

### 5.2 Robot behavior

Proposed guest flow (actual API names depend on audit):

```text
init scanner, motor controller, arm, cargo
loop:
  wait for scan-ready / poll according to device semantics
  obtain structured candidate list via configured bus
  choose reachable, uncollected target
  request/set waypoint path or implement steering from known observations
  move using chassis controller until in reach; handle blocked path
  operate arm on target within reach and valid angle
  on verified pickup, transfer item into cargo inventory
  repeat until cargo full or no visible reachable resources
```

**Navigation boundary decision:** for a fast vertical slice, allow a **preinstalled navigation software module / guest-accessible navigation service** that computes routes over a map *previously revealed by sensors*. It may run in Host for prototype performance, **but must not expose unknown obstacles/resources**. Label it as an optional hardware/service abstraction with bounded access and clear data provenance. If a fully game-side pathfinder is chosen for first demo, route requests must still be issued by guest code and the world map restriction must be explicit. Do not silently implement auto-navigation in Godot overriding guest commands.

**Mechanical arm:** prototype uses a constrained pickup animation / simple reach check. Full IK, joint motors and gripping physics are deferred. The *guest* must issue an explicit arm command via its device driver. Host validates distance, angle, current arm availability, cargo capacity and object lifetime. Collect only after successful completion; remove resource from world once, deterministically.

**Cargo:** stores finite item quantities and capacity. Full state prevents additional collection; no phantom storage. Define stable resource IDs, single-claim rule if multiple robots pick same item.

### 5.3 Acceptance

Unpowered/unconnected scanner returns no usable results; occluded salvage is absent from ordinary scans; robot routes around obstacle rather than moving through it; arm cannot collect out of reach; cargo count increases on successful collection, world item disappears, inventory stops at capacity; repeatable results from same initial scene/config/commands.

## 6. Scene C — program-defined remote control

### 6.1 Explicit chain

```text
operator keyboard/controller
 → terminal packet constructor
 → terminal virtual radio interface
 → simulated link delivery (latency/range/bandwidth)
 → robot RadioPeripheral receive FIFO + IRQ
 → guest WASM program reads/validates packet
 → guest writes MotorController drive command
 → tracked chassis motion

robot CameraPeripheral captures/produces frame handle
 → guest program configures camera and requests/acquires frame
 → guest explicitly schedules radio stream transfer
 → simulated link checks connection/bandwidth/power
 → terminal receives frame reference / display authorization
 → Godot camera renders approved view into SubViewport
```

**No built-in Godot robot-control button or automatic camera stream.** A terminal UI may provide standard buttons/input fields and a viewport, but packets alone do nothing unless guest code processes them. No radio module / radio link / camera module / guest streaming program means no video stream.

### 6.2 Video performance and security

A streamed frame can use an **opaque `FrameHandle`/descriptor** referencing Host-managed render output. It is not a Guest physical pointer; not an undocumented shortcut to Host memory. Source camera, stream intent, destination terminal, link validity and frame eligibility are validated against simulator-owned radio/control state. Handle life cycle: acquire -> queued/sent -> released/cancelled; bounded queues and defined drops/backpressure.

For MVP, **do not implement actual codec or transfer full RGBA frames into WASM RAM**. Instead account abstract bytes/frame, bandwidth and latency; Godot `SubViewport` renders the camera feed only after a valid guest-issued transmission and only using the actual camera pose/FOV/occlusion. Display latest delivered frame / held snapshot at capped rate (rather than peeking live via an always-on viewport); no extra information or view updates after radio disconnect. A low-res CPU-accessible path is future optional work.

The original M6B–M6D Bridge may not support `FrameHandle`: first identify capability. Add an additive bounded streaming descriptor extension / M6E shim; preserve existing completion/IRQ semantics. **Do not claim full video hardware emulation**.

### 6.3 Teleoperation safety

- Terminal packets can carry signed forward/turn values + sequence number; guest validates and discards stale packets.
- Chassis controller should have configurable dead-man command timeout; on lost commands default safe stop (provided by official example driver/controller, not a magic remote-control feature).
- Disabled radio or missing guest receive handler must prevent movement from terminal inputs.
- Occlusion and collisions should block robot; input alone must not teleport or force through walls.
- Radio may use a simple deterministic range/availability rule initially; terrain RF occlusion and interference are later features.

### 6.4 Acceptance

Remote-control test visibly navigates around at least 3 obstacles; robot remains stationary if guest receiver isn't installed/running; removing camera stops stream but may leave control channel operational; removing radio disables both; lost link freezes/clears view and safely stops movement on timeout; emulator CU still limits guest work; same scripted packet sequence repeats deterministically.

## 7. Major open decisions — do not overengineer

- Full sensor interference, hardcore hint suppression, sci-fi penetrative scanners: **design retained, not prototype scope**.
- World generation, resource persistence across procedural Chunks, natural/hard borders: not in prototype.
- Multiple chassis types, spider gait, free flight: not in prototype.
- Advanced arm IK and multi-link physics: not in prototype.
- AI threats, safe zones, Focus Mode, IDE integration: not in prototype.
- Camera encoded data model, real packet compression, live radio relays: future feature.
- Exposing navigation via Host service vs guest software module should be recorded as explicit temporary architectural choice, never hidden omniscient pathfinding.
- Legacy `RTC` and tick/world-time nomenclature may need review when future Simulation Time vs Calendar Time are split; do not break ABI in prototype.

## 8. Development stages and deliverables

| Stage | Deliverable | Exit requirement |
|---|---|---|
| P0 — Audit/Bootstrap | baseline audit; Windows Godot project; verified C++ extension/build; test yard | launches and native simulator loads, no guessed APIs |
| P1 — Robot Assembly | module descriptors, mounts, visuals, config validation | attach/detach 5 module types, proper hardware configuration |
| P2 — Core device bridge | scanner / motor / arm / cargo Host devices, VM-visible protocols | simple WASM program can read and command each |
| P3 — Autonomous salvage | finite resources, sensed map, navigation, pickup, cargo | repeatable full autonomous collect loop |
| P4 — Remote control + stream | packet endpoint, guest receiver, camera descriptor, terminal viewport | no guest program → no steering; guest program → usable video+drive |
| P5 — Tests/Docs | mock fixtures, smoke tests, screenshots, build steps, issue list | clean reproducible build and acceptance report |

**Mandatory docs**: `docs/GODOT_INTEGRATION_BASELINE.md`, `docs/GODOT_PROTOTYPE_ARCHITECTURE.md`, `docs/GODOT_PROTOTYPE_TEST_RESULTS.md`, `README.md` (Windows setup/build/launch/run guest). Include minimal standalone CLI tests for any new bridge primitive.

## 9. Non-negotiable constraints

1. Never change guest WASM/MMIO/IRQ/DMA ABI silently; preserve M6A behavior and M6B–M6D where implemented.
2. Build with a *verified compatible* Godot 4.x + godot-cpp pair; pin versions in README and extension config. Never hardcode nonexistent Godot APIs.
3. No requirement for purchased assets or Blender: primitive geometry is sufficient.
4. No new WASM interpreter written in GDScript; reuse compiled native simulator.
5. No hardcoded, unearned omniscient sensor or pathfinding, magic remote control or video bypass.
6. Batch Host device callbacks at tick boundary; no Godot scene access from worker threads.
7. No unnecessary feature creep: prove the 3 scenarios before procedural worlds, AI, weather or sophisticated physics.
8. If a mandatory behavior is blocked by missing existing simulator support, implement the smallest additive compatible adapter/test, or document the gap truthfully; do not fake acceptance.

## 10. Acceptance checklist

- [ ] P0: Godot project opens under Windows; native extension loads; one actual WASM guest advances through existing core.
- [ ] P1: attach/detach modules at fixed mounts; rejected invalid combinations; hardware config reproducible.
- [ ] P2: device requests traverse MMIO/controller, Peripheral Bridge, Host response, and IRQ/DMA where relevant.
- [ ] P3: scanner respects range/FOV/occlusion; autonomous robot pathfinds and collects finite objects with arm into bounded cargo.
- [ ] P4: terminal input crosses radio into WASM guest; guest explicitly drives; camera stream only appears after guest config and transmission request.
- [ ] P4: disconnect, absent camera, absent radio, stale command and missed guest loop are handled with documented safe outcomes.
- [ ] P5: test results distinguish manually verified, automated, pending and failed; no invented passing results.
