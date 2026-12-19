"""Run the actual WASM guest against a small world without Godot."""
import math
from pathlib import Path
import struct
import subprocess

ROOT = Path(__file__).resolve().parents[1]
BIN = ROOT / "bin"
PERIODS = (3, 12, 30, 6, 1)
SIZES = (16, 145, 183, 22, 22)
TARGET = (4.0, 0.55)
TARGET_RADIUS = 0.21


class World:
    def __init__(self, has_target=True):
        self.x = self.y = self.yaw = 0.0
        self.grip = 0
        self.track = 0
        self.has_target = has_target

    def local_target(self):
        x, y = TARGET[0] - self.x, TARGET[1] - self.y
        c, s = math.cos(self.yaw), math.sin(self.yaw)
        return c * x + s * y, c * y - s * x

    def distance(self, angle, maximum):
        if self.grip or not self.has_target:
            return 0
        x, y = self.local_target()
        ahead = math.cos(angle) * x + math.sin(angle) * y
        lateral = math.cos(angle) * y - math.sin(angle) * x
        if ahead <= 0 or abs(lateral) > TARGET_RADIUS:
            return 0
        distance = ahead - math.sqrt(TARGET_RADIUS**2 - lateral**2)
        return max(1, round(distance * 1000)) if distance <= maximum else 0

    def contact(self):
        x, y = self.local_target()
        return x >= 0.9 and abs(y) <= 0.23 and math.hypot(x - 0.9, y) <= 0.6

    def payload(self, series, tick):
        period, size = PERIODS[series], SIZES[series]
        if tick % period:
            return "-"
        frame = bytearray(size)
        struct.pack_into("<BBBBHII", frame, 0, 1, series + 1, 0, 0, size, tick // period + 1, tick)
        if series == 0:
            distance = self.distance(0, 8)
            frame[2] = int(not distance)
            struct.pack_into("<H", frame, 14, distance or 8000)
        if series in (1, 2, 4):
            struct.pack_into("<hhhh", frame, 14, round(self.x * 1000), round(self.y * 1000),
                             round(math.cos(self.yaw) * 10000), round(math.sin(self.yaw) * 10000))
        if series == 1:
            frame[22] = 61
            beams = [self.distance(math.radians(-90 + i * 3), 12) for i in range(61)]
            struct.pack_into("<61H", frame, 23, *beams)
        if series == 2 and self.grip == 0 and self.has_target:
            x, y = self.local_target()
            if x > 0 and abs(y) <= x and math.hypot(x, y) <= 10:
                self.track = 1
                frame[22] = 1
                struct.pack_into("<HBBhhh", frame, 23, self.track, 1, 100,
                                 round(x * 1000), round(y * 1000), 250)
        if series == 3:
            frame[14] = self.grip
            if self.grip == 0 and self.track and self.contact():
                x, y = self.local_target()
                frame[3] = 1
                struct.pack_into("<Hhh", frame, 16, self.track, round((x - 0.9) * 1000), round(y * 1000))
        return frame.hex()

    def actuate(self, action, track):
        if action == 1 and self.grip == 0:
            if track != self.track or not self.contact():
                raise RuntimeError("Guest grabbed without contact")
            self.grip = 2
        if action == 2 and self.grip == 2:
            if math.hypot(self.x, self.y) > 0.65:
                raise RuntimeError("Guest delivered outside the zone")
            self.grip = 3

    def move(self, left, right):
        step = math.tau * 0.16 / 3600
        delta = (right - left) * step / 1.3
        travel = (left + right) * step / 2
        self.x += math.cos(self.yaw + delta / 2) * travel
        self.y += math.sin(self.yaw + delta / 2) * travel
        self.yaw += delta


def run(has_target=True, record=None):
    host = BIN / "bot_motor_host.exe"
    if not host.exists():
        host = BIN / "bot_motor_host"
    world = World(has_target)
    status = 0
    with subprocess.Popen(
        [str(host), str(BIN / "collect.wasm"), "--collection"],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
    ) as process:
        try:
            for tick in range(6900):
                frames = " ".join(world.payload(i, tick) for i in range(5))
                process.stdin.write(f"collect 0 0 {frames}\n")
                process.stdin.flush()
                response = process.stdout.readline().strip()
                if response == "finished" and (world.grip == 3 if has_target else status == 10):
                    return tick
                if not response or response.startswith("error ") or response == "finished":
                    raise RuntimeError(f"Collection failed at tick {tick}: {response!r}")
                left, right, action, track, status = map(int, response.split())
                world.actuate(action, track)
                world.move(left, right)
                if record:
                    record(tick, frames, response, world)
            raise RuntimeError("Guest did not finish before the tick limit")
        finally:
            if process.poll() is None:
                process.stdin.close()
                process.wait(timeout=5)


if __name__ == "__main__":
    first = run()
    second = run()
    if first != second:
        raise RuntimeError(f"Mock runs diverged: {first}, {second}")
    print(f"Mock world delivered at tick {first} in both runs.")
    print(f"Empty world stopped with the search-exhausted status at tick {run(False)}.")
