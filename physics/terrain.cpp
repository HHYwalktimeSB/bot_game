#include "terrain.hpp"
#include "motion.hpp"
#include <algorithm>
#include <cmath>

namespace bot {
namespace {
constexpr double tolerance = 1e-7;
double norm(Vec v) { return std::hypot(v.x,v.z); }
bool contains(Box box, Vec p) {
    return p.x >= box.lo.x && p.z >= box.lo.z && p.x <= box.hi.x && p.z <= box.hi.z;
}
Span volume(const Walker& a, double y) { return {y,y+a.ability.height}; }
}

// A tile spans 64 m. Keep duplicate edge samples, rejecting inconsistent seams.
bool Terrain::tile(int x, int z, const Tile& heights) {
    for (double h : heights) if (!std::isfinite(h)) return false;
    for (auto [dx,dz] : {std::pair{-1,0},{1,0},{0,-1},{0,1}}) {
        auto it = tiles.find({x+dx,z+dz});
        if (it == tiles.end()) continue;
        for (int i=0; i<side; ++i) {
            int a = dx ? i*side+(dx>0 ? side-1 : 0) : i+(dz>0 ? (side-1)*side : 0);
            int b = a-(dx+dz*side)*(side-1);
            if (std::abs(heights[a]-it->second[b]) > tolerance) return false;
        }
    }
    tiles[{x,z}] = heights;
    return true;
}

std::optional<Surface> Terrain::sample(Vec p) const {
    if (tiles.empty()) return Surface{0,0};
    p = p-origin;
    const int x = int(std::floor(p.x/64)), z = int(std::floor(p.z/64));
    auto it = tiles.find({x,z});
    if (it == tiles.end()) return {};
    double u = (p.x-64.*x)/4, v = (p.z-64.*z)/4;
    int i = std::min(int(u),15), j = std::min(int(v),15);
    u -= i;
    v -= j;
    const double* h = it->second.data()+i+j*side;
    // Same diagonal as the generated render mesh.
    double a = h[0], b = h[1], c = h[side], d = h[side+1];
    if (u+v <= 1) return Surface{a+(b-a)*u+(c-a)*v,std::hypot(b-a,c-a)/4};
    return Surface{d+(c-d)*(1-u)+(b-d)*(1-v),std::hypot(d-c,d-b)/4};
}

double Terrain::depth(Point feet) const {
    double result = 0;
    for (const auto& [id,r] : rivers)
        if (contains(r.box,feet.p)) result = std::max(result,r.level-feet.y);
    return result;
}

bool Terrain::ladder(Id id, Ladder l) {
    if (id <= 0 || !(l.exit.y > l.base.y) || norm(l.exit.p-l.base.p)>1.5) return false;
    return ladders.emplace(id,l).second;
}

// Movement legs are axis separated. Horizontal sweeps use the M2 disk, vertical
// sweeps test the complete interval from the lower foot to the higher head.
bool Terrain::clear(const Walker& a, Point from, Point to) const {
    auto ground = sample(to.p);
    if (!ground || ground->y > to.y+tolerance) return false;
    Span band{std::min(from.y,to.y)+tolerance,std::max(from.y,to.y)+a.ability.height};
    return !world.cast(from.p,to.p-from.p,a.ability.radius-tolerance,0,band).id;
}

bool Terrain::grounded(const Walker& a, Point p) const {
    auto ground = sample(p.p);
    if (!ground) return false;
    if (std::abs(ground->y-p.y)<tolerance && ground->slope <= a.ability.max_slope) return true;
    for (Id id : world.nearby(p.p,a.ability.radius-tolerance))
        if ((world.spans.count(id) && std::abs(world.spans.at(id).top-p.y)<tolerance) ||
            (world.bodies.count(id) && world.bodies.at(id).deck &&
             std::abs(world.bodies.at(id).vertical.top-p.y)<tolerance)) return true;
    return false;
}

void Terrain::settle(Walker& a, double old_y) const {
    auto& f = a.feet;
    const auto terrain = sample(f.p).value();
    a.mode = Mode::Air;
    a.support = 0;
    if (f.y > old_y) {
        for (Id id : world.nearby(f.p,a.ability.radius-tolerance)) {
            if (!world.spans.count(id)) continue;
            const double cap = world.spans.at(id).bottom-a.ability.height;
            if (old_y <= cap+tolerance && f.y >= cap) {
                f.y = cap;
                a.velocity = 0;
            }
        }
        return;
    }
    double floor = terrain.y;
    Id support = -1;
    for (Id id : world.nearby(f.p,a.ability.radius-tolerance)) {
        const auto it = world.bodies.find(id);
        if (it != world.bodies.end() && !it->second.deck && !a.joint) continue;
        double top = it == world.bodies.end() ? world.spans.at(id).top : it->second.vertical.top;
        if (top <= old_y+tolerance && top > floor) {
            floor = top;
            support = id;
        }
    }
    if (f.y <= floor+tolerance) {
        f.y = floor;
        a.velocity = 0;
        a.support = support;
        a.mode = Mode::Ground;
    }
}

bool Terrain::spawn(Walker& out, Point p, Ability cfg) const {
    for (double v : {p.p.x,p.p.z,p.y,cfg.radius,cfg.height,cfg.gravity,cfg.jump,cfg.climb,cfg.vault,cfg.max_slope})
        if (!std::isfinite(v)) return false;
    if (!(cfg.radius > tolerance && cfg.height > 0 && cfg.gravity > 0 && cfg.jump >= 0 &&
          cfg.climb >= 0 && cfg.vault >= 0 && cfg.max_slope >= 0 &&
          std::isfinite(cfg.step_height) && cfg.step_height >= 0)) return false;
    Walker a;
    a.ability = cfg;
    if (!clear(a,p,p)) return false;
    a.feet = p;
    settle(a,p.y);
    out = a;
    return true;
}
bool Terrain::jump(Walker& a) const {
    if (a.mode != Mode::Ground || !grounded(a,a.feet) || !a.ability.jump) return false;
    a.support = 0;
    a.mode = Mode::Air;
    a.velocity = a.ability.jump;
    return true;
}

bool Terrain::vault(Walker& a, Vec direction) const {
    if (a.mode != Mode::Ground || !grounded(a,a.feet) || norm(direction)<tolerance) return false;
    Vec axis = direction*(1/norm(direction));
    auto hit = world.cast(a.feet.p,axis*.6,a.ability.radius,0,volume(a,a.feet.y));
    if (!world.spans.count(hit.id)) return false;
    const double top = world.spans.at(hit.id).top;
    if (top <= a.feet.y || top-a.feet.y > a.ability.vault) return false;
    // Find the first exit of the expanded obstacle along the approach axis.
    const auto box = world.walls.at(hit.id);
    const double far = a.ability.radius+.08;
    double distance = 1e9;
    auto exit = [&](double p,double d,double lo,double hi) {
        if (std::abs(d)>tolerance)
            distance = std::min(distance,((d>0 ? hi+far : lo-far)-p)/d);
    };
    exit(a.feet.p.x,axis.x,box.lo.x,box.hi.x);
    exit(a.feet.p.z,axis.z,box.lo.z,box.hi.z);
    if (distance > 2.5) return false;
    Vec end = a.feet.p+axis*distance;
    auto ground = sample(end);
    if (!ground || ground->slope > a.ability.max_slope ||
        std::abs(ground->y-a.feet.y) > a.ability.vault) return false;
    Point up{a.feet.p,top+.05}, across{end,top+.05}, down{end,ground->y};
    if (!clear(a,a.feet,up) || !clear(a,up,across) || !clear(a,across,down)) return false;
    a.route = {up,across,down};
    a.leg = 0;
    a.mode = Mode::Vault;
    a.support = 0;
    return true;
}

bool Terrain::attach(Walker& a, Id id) const {
    if (!a.ability.climb || a.mode != Mode::Ground || !ladders.count(id)) return false;
    auto& l = ladders.at(id);
    if (!grounded(a,a.feet)) return false;
    const bool at_top = std::abs(a.feet.y-l.exit.y) < tolerance && norm(a.feet.p-l.exit.p)<=.45;
    Point entry = at_top ? Point{l.base.p,l.exit.y} : l.base;
    if (!at_top && (norm(a.feet.p-l.base.p)>.45 || std::abs(a.feet.y-l.base.y)>.15)) return false;
    if (!clear(a,a.feet,entry)) return false;
    a.feet = entry;
    a.mode = Mode::Ladder;
    a.support = 0;
    a.ladder = id;
    return true;
}
void Terrain::detach(Walker& a) const {
    a.ladder = a.support = 0;
    a.mode = Mode::Air;
    a.velocity = 0;
    settle(a,a.feet.y);
}

bool Terrain::tick(Walker& a, Vec velocity, double axis) const {
    constexpr double dt = Motion::dt;
    auto& f = a.feet;
    if (a.mode == Mode::Ladder) {
        const auto& l = ladders.at(a.ladder);
        Point next{f.p,std::clamp(f.y+std::clamp(axis,-1.,1.)*a.ability.climb*dt,l.base.y,l.exit.y)};
        if (clear(a,f,next)) f = next;
        if (axis>0 && f.y>=l.exit.y && clear(a,f,l.exit) && grounded(a,l.exit)) {
            f = l.exit;
            detach(a);
        } else if (axis<0 && f.y<=l.base.y) {
            detach(a);
        }
        return true;
    }
    if (a.mode == Mode::Vault) {
        Point target = a.route[a.leg];
        Vec d = target.p-f.p;
        double t = std::min(1.,4*dt/std::max(tolerance,std::hypot(norm(d),target.y-f.y)));
        Point next{f.p+d*t,f.y+(target.y-f.y)*t};
        if (!sample(next.p)) return false;
        if (!clear(a,f,next)) {
            detach(a);
        } else {
            f = next;
            if (t == 1 && ++a.leg == 3) settle(a,f.y);
        }
        return true;
    }

    // Bound horizontal and vertical travel together, especially when landing
    // near a platform edge. Commit only after all required tiles are available.
    const double travel = std::max(norm(velocity),std::abs(a.velocity)+dt*a.ability.gravity)*dt;
    const double count = std::ceil(travel/std::min(.1,a.ability.radius*.5));
    if (!std::isfinite(count) || count>4096) return false;
    int steps = std::max(1,int(count));
    Walker staged = a;
    for (int i=0;i<steps;++i)
        if (!move(staged,velocity,dt/steps)) return false;
    a = staged;
    return true;
}

bool Terrain::move(Walker& a, Vec velocity, double dt) const {
    auto& f = a.feet;
    Vec d = velocity*dt;
    auto ground = sample(f.p+d);
    if (!ground) return false;
    const bool terrain_walk = a.support == -1;
    if (ground->slope > a.ability.max_slope && ground->y > f.y+tolerance) d = {};
    // Sweep to contact, then project remaining motion onto the tangent.
    Vec p = f.p;
    for (int i=0; i<3 && norm(d)>tolerance; ++i) {
        auto hit = world.cast(p,d,a.ability.radius,0,volume(a,f.y),a.joint);
        if (!hit.id) { p = p+d; break; }
        // Joint walkers also need the raised span before fleet collision
        // resolution. Only static treads can initiate the lift.
        if (a.ability.step_height > 0 && a.mode == Mode::Ground &&
            world.spans.count(hit.id)) {
            const double top = world.spans.at(hit.id).top;
            const Point up{p,top}, across{p+d,top};
            // Sweep both legs, including head clearance. Require a real landing.
            if (top > f.y && top-f.y <= a.ability.step_height+tolerance &&
                clear(a,{p,f.y},up) && clear(a,up,across) && grounded(a,across)) {
                f = across;
                settle(a,top);
                return true;
            }
        }
        p = p+d*std::max(0.,hit.time-tolerance/norm(d));
        if (norm(hit.normal)<tolerance) break;
        d = (d-hit.normal*d.dot(hit.normal))*(1-hit.time);
    }
    ground = sample(p);
    if (!ground) return false;
    const bool follow = terrain_walk && ground->slope <= a.ability.max_slope;
    double y = follow ? ground->y : std::max(ground->y,f.y);
    if ((a.joint && y==f.y) || clear(a,{p,f.y},{p,y})) f = {p,y};
    double old = f.y;
    a.velocity -= a.ability.gravity*dt;
    f.y += a.velocity*dt;
    settle(a,old);
    return true;
}
}
