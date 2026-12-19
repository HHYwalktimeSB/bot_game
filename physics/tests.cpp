#include "motion.hpp"
#include <algorithm>
#include <cmath>
#include <iostream>
#include <stdexcept>

using bot::Motion;

void check(bool ok, const char* message) {
    if (!ok) throw std::runtime_error(message);
}

template<class Controller>
void park(const char* name, Controller controller) {
    Motion car;
    for (int i = 0; i < 600; ++i) {
        const double remaining = 4 + car.state().z;
        const double rpm = controller(remaining, car.state()) / Motion::rpm_to_mps;
        car.command(rpm, rpm);
        car.advance();
        if (std::abs(4 + car.state().z) < .01 && std::abs(car.state().left) < .001) {
            std::cout << name << " stopped at " << -car.state().z
                      << " m after " << car.state().tick << " ticks\n";
            return;
        }
    }
    throw std::runtime_error(name);
}

int main() {
    Motion car;
    const auto& s = car.state();
    car.command(150, 150);
    car.command(72, 72);
    car.advance();
    check(s.left == Motion::acceleration * Motion::dt, "acceleration");
    for (int i = 0; i < 60; ++i) car.advance();
    check(s.left == 72 * Motion::rpm_to_mps, "last command held");
    const double start = s.z, distance = s.left * s.left / (2 * Motion::brake);
    car.command(0, 0);
    for (int i = 0; i < 60; ++i) car.advance();
    check(s.left == 0 && std::abs(start - s.z - distance) < .0002, "braking");
    car.command(-72, 72);
    car.advance();
    const double heading = s.yaw;
    car.advance(true);
    car.advance();
    check(heading > 0 && s.yaw == heading && s.right == 0, "breakpoint");

    park("proportional", [](double error, const bot::Snapshot&) { return 2 * error; });
    park("braking feedback", [](double error, const bot::Snapshot& state) {
        const double stop = state.left * std::abs(state.left) / (2 * Motion::brake);
        return 3 * (error - stop);
    });
}
