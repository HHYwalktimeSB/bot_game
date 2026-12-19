"""Generate deterministic device tapes from the existing VM and flat mock."""
import json
import math
import subprocess
from collection_mock import BIN, ROOT, World, run


def sample(tick, inputs, response, world):
    # Mock forward/left axes map to Godot -Z/-X.
    return [tick, inputs, response, -world.y, -world.x, world.yaw, world.grip]


def drive():
    host = BIN / "bot_motor_host.exe"
    world = World()
    rows = []
    with subprocess.Popen([str(host if host.exists() else host.with_suffix("")),
                           str(BIN / "drive.wasm"), "--debug"],
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as proc:
        def send(line):
            print(line, file=proc.stdin, flush=True)
            return proc.stdout.readline().strip()

        def debug(command):
            result = json.loads(send("debug " + command))
            assert result["ok"], result
            return result.get("stop")

        def resume(reason, mode):
            stop = debug("inspect")
            assert stop["reason"] == reason, stop
            debug(f"resume {stop['id']} {mode}")

        def step(left, right, event=None):
            reply = send(f"tick {left} {right}")
            if event:
                assert reply == "debug_event", reply
                reply = event
            else:
                world.move(*map(int, reply.split()))
            rows.append(sample(len(rows), [left, right], reply, world))

        try:
            resume("entry", "run")
            for pair in [(1000, 1000), (-1000, -1000), (-1000, 1000),
                         (500, 1000), (0, 0), (1000, 1000)]:
                for _ in range(90):
                    step(*pair)
            debug("pause")
            step(0, 0, "pause")
            resume("pause", "into")
            step(0, 0, "step")
            stop = debug("inspect")
            assert stop["reason"] == "step"
            frame = stop["frames"][0]
            debug(f"breakpoints 1 {frame['function']} {frame['instruction'] + 1}")
            resume("step", "run")
            step(0, 0, "breakpoint")
            resume("breakpoint", "run")
            debug("breakpoints 0")
            for _ in range(90):
                step(0, 0)
        finally:
            proc.stdin.close()
    return rows


def accelerated(rows):
    # Separate reference using the mock's forward/left coordinate system.
    world = World()
    speeds = [0., 0.]
    unit = math.tau * 0.16 / 60
    for row in rows:
        fields = row[2].split()
        if len(fields) == 1:
            speeds = [0., 0.]
        else:
            average = []
            for i, speed in enumerate(speeds):
                target = int(fields[i]) * unit
                if target * speed < 0:
                    target = 0.
                limit = (5 if abs(target) < abs(speed) else 3) / 60
                speeds[i] += max(-limit, min(limit, target - speed))
                average.append((speed + speeds[i]) / (2 * unit))
            world.move(*average)
        yield row[:3] + [-world.y, -world.x, world.yaw, row[6]] + speeds


def capture():
    collection = []
    run(record=lambda *args: collection.append(sample(*args)))
    driving = drive()
    return dict(seed=0, drive=driving, collection=collection,
                accelerated=list(accelerated(driving)))


if __name__ == "__main__":
    tape = capture()
    assert tape == capture()
    path = ROOT / "build" / "motion.json"
    path.parent.mkdir(exist_ok=True)
    path.write_text(json.dumps(tape))
    print(path, len(tape["drive"]), len(tape["collection"]))
