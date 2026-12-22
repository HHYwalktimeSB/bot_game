#pragma once
#include "world.hpp"
#include <array>
#include <optional>

namespace bot {

struct Surface { double y, slope; };
struct Ability {
    double radius = .32, height = 1.75, jump = 6, gravity = 18, max_slope = .7;
    double vault = 1.35, climb = 2.4;
    double step_height = 0; // Optional grounded step over low static edges.
};
enum class Mode { Ground, Air, Vault, Ladder };
struct Walker {
    Point feet;
    double velocity = 0;
    Id support = 0; // -1 terrain, 0 airborne, positive platform ID
    Mode mode = Mode::Air;
    Ability ability;
    std::array<Point,3> route{};
    int leg = 0;
    Id ladder = 0;
    bool joint = false;
};
struct Ladder { Point base, exit; };
struct Water { Box box; double level; };

class Terrain {
    World& world;
    Vec origin;
    bool move(Walker&, Vec velocity, double dt) const;
    std::map<Id,Ladder> ladders;
    std::map<Id,Water> rivers;
    bool clear(const Walker&, Point from, Point to) const;
    void settle(Walker&, double old_y) const;
    bool grounded(const Walker&, Point) const;
public:
    static constexpr int side = 17;
    using Tile = std::array<double,side*side>;
private:
    std::map<std::pair<int,int>,Tile> tiles;
public:
    explicit Terrain(World& geometry, Vec lower_bound = {}) : world(geometry), origin(lower_bound) {}
    bool tile(int x, int z, const Tile&);
    std::optional<Surface> sample(Vec) const;
    void water(Id id, Water river) { rivers[id] = river; }
    double depth(Point) const;
    bool ladder(Id, Ladder);
    bool spawn(Walker&, Point, Ability = {}) const;
    bool jump(Walker&) const;
    bool vault(Walker&, Vec direction) const;
    bool attach(Walker&, Id) const;
    void detach(Walker&) const;
    // False means missing height data. Do not advance the simulation clock.
    bool tick(Walker&, Vec horizontal_velocity = {}, double climb_axis = 0) const;
};
}
