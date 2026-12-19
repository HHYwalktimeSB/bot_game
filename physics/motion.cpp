#include "motion.hpp"
#include <algorithm>
#include <cmath>

namespace bot {
void Motion::command(double left_rpm, double right_rpm) {
    target_left = std::clamp(left_rpm, -150., 150.) * rpm_to_mps;
    target_right = std::clamp(right_rpm, -150., 150.) * rpm_to_mps;
}

double Motion::integrate_track(double& speed, double target) const {
    if (instantaneous) {
        speed = target;
        return dt * speed;
    }
    if (speed * target < 0) target = 0;
    const double limit = dt * (std::abs(target) < std::abs(speed) ? brake : acceleration);
    const double old = speed;
    speed = std::clamp(target, old - limit, old + limit);
    return dt * (old + speed) / 2;
}

void Motion::advance(bool halted) {
    ++pose.tick;
    if (halted) {
        command(0, 0);
        pose.left = pose.right = 0;
        return;
    }
    const double dl = integrate_track(pose.left, target_left);
    const double dr = integrate_track(pose.right, target_right);
    const double angle = (dr - dl) / spacing;
    const double distance = (dl + dr) / 2;
    pose.x -= std::sin(pose.yaw + angle / 2) * distance;
    pose.z -= std::cos(pose.yaw + angle / 2) * distance;
    pose.yaw += angle;
}
}
