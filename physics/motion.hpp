#pragma once
#include <cstdint>

namespace bot {
struct Snapshot {
    std::uint64_t tick = 0;
    double x = 0, y = 0, z = 0, yaw = 0;
    double left = 0, right = 0; // m/s
};

class Motion {
public:
    static constexpr double dt = 1.0 / 60, radius = 0.8, spacing = 1.3;
    static constexpr double acceleration = 3, brake = 5;
    static constexpr double rpm_to_mps = 6.283185307179586 * 0.16 / 60;

    const Snapshot& state() const { return pose; }
    void command(double left_rpm, double right_rpm);
    void advance(bool halted = false);
    bool instantaneous = false; // M0 comparison only

private:
    friend class World;
    Snapshot pose;
    double target_left = 0, target_right = 0;
    double integrate_track(double& speed, double target) const;
};
}
