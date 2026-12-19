# WASM motor demo

From the bot_game directory on Windows, with wasm_vm checked out alongside it:

```powershell
cmake -S . -B build/bot-game -G "Visual Studio 17 2022" "-DWASM_VM_DIR=$((Resolve-Path ../wasm_vm).Path)" "-DROBOT_CLANG=C:/Program Files/LLVM/bin/clang.exe" -DROBOT_ENABLE_JIT=OFF
cmake --build build/bot-game --config Release --target bot_motor_host
```

Build the [Godot 4.7 x64 extension](docs/平地运动验证.md) before opening the project. The native build uses godot-cpp and the sibling wasm_vm checkout. Import project.godot in Godot and press F5. The test yard starts with the bundled radio demo. Use **Import WASM…** to choose a compiled robot program and **Run / Restart** to start it with fresh VM state and the robot at its original position. **Stop** ends the current run, and **Run Demo** reloads the bundled program. The panel displays the selected filename, runtime status, and program errors.

Compile a C program outside Godot using the robot SDK. Use `drive.c` as a starting point and export `robot_main_v1` as shown there:

```powershell
cmake "-DCLANG=C:/Program Files/LLVM/bin/clang.exe" -DSOURCE=./my_robot.c -DOUTPUT=./my_robot.wasm -P ../wasm_vm/sdk/c/build_guest.cmake
```

Select the resulting `my_robot.wasm` in the game. The host accepts WASM files up to 1 MiB. The left and right I2C motor addresses are 0x30 and 0x31. Negative RPM reverses a track.

The [native fleet](docs/世界几何迁移与M3验证.md) runs WASM, sensors, tools and motion together at 60 Hz. The debugger uses RobotVM. The CLI host remains available for reference recordings. The streaming demo still uses its existing chunk movement path.

## Player and terrain

Run `godot terrain_yard.tscn` for the [M2a traversal and geometry demo](docs/M2a玩家与世界几何验证.md).

## Simulation clock

The test yard's `TickScheduler` defaults to 30 simulation ticks per second and
48 game seconds per real second. Choose 30 Hz or 60 Hz in the scene inspector
before running. Each tick advances 1.6 or 0.8 game seconds respectively.
World systems can subscribe to `tick_completed` and read the accumulated game
clock. Godot interpolates physics transforms between render frames.

When measured ticks fall behind, the scheduler requests up to 115% of the
nominal cadence. If it cannot make progress on the backlog, it lowers the
cadence and rebases the backlog. Physics substeps and game seconds per tick
stay fixed during recovery and slowdown.

Run the timing checks and the offscreen capacity benchmark from the project
directory using the Godot console binary.

```powershell
& $godot --headless --path . --script tests/tick_scheduler.gd
& $godot --path . --disable-vsync --resolution 960x540 --script tests/offscreen_capacity.gd -- --adaptive --robots=144 --seconds=30
```

Radio demo: start with F5. Up/down move, left/right turn in place,
and releasing the keys sends zero speed. Godot sends input each physics
tick; the host publishes a DRIVE frame at 20 Hz into the read-only I2C
radio at 0x32. The guest decodes it and writes the two I2C motors.
For this test the link has no range or loss model.

## Autonomous collection demo

Build `bot_motor_host` with the command above, then press F5 in Godot.
Select **Auto Collect · Yard A** or **Auto Collect · Yard B**. The robot scans,
plans a route, grips one resource, and carries it back to the green circle.
The panel and Godot Output show detections, planning, grasp outcomes and delivery.
**Run / Restart** resets the selected yard and its resources.

The C++ fleet samples five devices and publishes
read-only I²C register images at 0x33–0x37 for range, lidar, recognition, grip
feedback and pose. The gripper has a separate command device at 0x38.
[`collection_protocol.h`](guest_sdk/c/collection_protocol.h) defines the
versioned wire layout. Each measurement includes a sample sequence and a
world tick. One I²C read captures a complete scan or candidate batch.
[`collect.c`](collect.c) consumes these frames using the WASM SDK,
builds its own 0.4 m occupancy grid and drives the existing motor addresses.
The fixture uses noiseless sensors and spawn-relative pose supplied by the motion core.

Run the collection acceptance tests from the project directory. Replace the
executable path with your Godot console binary.

```powershell
& $godot --headless --path . --fixed-fps 60 -- --collection-test=1
& $godot --headless --path . --fixed-fps 60 -- --collection-test=2
& $godot --headless --path . --script tests/collection_sensors.gd
python tests/collection_mock.py
```

The yard tests return success after one delivery. The sensor test exercises
the Godot adapter with known geometry and checks encoded samples and grabs.
The Python fixture runs the same WASM program twice through the native host
without starting Godot and checks deterministic delivery.

## In-game C editor

Click **Edit Robot Code** in the test yard. The game copies the starter into
`user://robot-project/main.c` and supplies the C SDK in the same project.
Select your LLVM installation's `clang` under **LLVM…**. The same directory
must contain `wasm-ld` and `llvm-objdump`. On Windows x64,
**Download LLVM** installs the pinned LLVM 23.1.4 archive from the official
GitHub release after verifying its SHA-256. Extraction uses Windows
`tar.exe` with Zstandard support.

- **Build & Run** compiles on a background thread, validates the module
  with RobotVM, and restarts the robot after a successful build.
  Double-click a source diagnostic or select it and press Enter to jump.
- **Debug** preserves DWARF line information. Set breakpoints in the left gutter.
  With a bound breakpoint, Debug runs until the first stop. Without one, it
  pauses at entry. A breakpoint pauses the guest and zeros its motor drive.
  The world keeps advancing. Continue and step controls update the source highlight and call
  stack. Debug builds use `-O1` for VM opcode compatibility, so line stepping
  follows optimized code and the inspector displays raw WASM local slots.
- While the editor is open, world time runs at 25% speed by default.
  **Radio Control** routes arrow keys to the robot while the debugger stays
  attached. Press Esc or click the source to return the keys to the editor.
  Closing the panel restores the previous speed and preserves the debugger
  state.
- `Ctrl+Space` asks Clang for semantic completions with the robot SDK.
  `Ctrl+S` saves, `Ctrl+Enter` builds and runs, and `Ctrl+Shift+Enter` debugs.
- **Project Folder** opens the shared source and `compile_commands.json`
  for external editors. **Reload from Disk** loads external changes when
  the in-game buffer has no unsaved edits.

Before exporting, build `bot_motor_host` to stage `guest_sdk/`,
`bin/drive.wasm` and `bin/collect.wasm`. Include the non-resource files
`drive.c`, `guest_sdk/*`, `bin/drive.wasm` and `bin/collect.wasm` in the
Godot export include filters. Include the GDExtension resource and its matching Windows x64 library `bin/bot_physics.dll`. The game no longer launches the CLI host.

