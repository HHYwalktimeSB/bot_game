#pragma once
#include <cstdint>
#include <chrono>
#include <map>
#include <set>
#include <vector>

namespace bot {
class Motion;
using Id = std::int64_t;
struct Vec {
    double x = 0, z = 0;
    Vec operator+(Vec b) const { return {x+b.x,z+b.z}; }
    Vec operator-(Vec b) const { return {x-b.x,z-b.z}; }
    Vec operator*(double k) const { return {x*k,z*k}; }
    double dot(Vec b) const { return x*b.x+z*b.z; }
};
struct Point { Vec p; double y = 0; };
struct Box { Vec lo, hi; };
struct Circle { Vec offset; double radius; };
struct Span {
    double bottom = -1e9, top = 1e9;
    bool overlaps(Span b) const { return bottom < b.top-1e-8 && top > b.bottom+1e-8; }
};
struct Body {
    Vec pos;
    double yaw = 0, mass = 1, capacity = 0;
    std::vector<Circle> shape = {{{}, .8}};
    Span vertical{0,1};
    bool deck = false;
    double step_height = 0;
    bool creature = false, did_push = false;
};
struct Move { Vec delta; double turn = 0; };
struct Guest { Body body; Move motion; };
using Guests = std::map<Id,Guest>;
struct Passenger {
    Guests* guests = nullptr;
    Body body;
    Move motion;
    Id platform = 0;
    Vec carry;
};
struct Hit {
    Id id = 0;
    double time = 1; // fraction along the query segment
    Vec normal, point;
};

// One fully resident flat space. Global 4 m cells span 64 m chunk boundaries.
struct StepProfile {
    using Clock = std::chrono::steady_clock;
    bool enabled = false;
    Clock::time_point last;
    double controller=0, vm=0, sensors=0, drive=0, grid=0, search=0, response=0, index=0, tools=0;
    double grouping=0;
    double vm_batch=0, vm_owner_wait=0, vm_join=0, vm_start_max=0, vm_tail_mean=0, vm_span_mean=0, search_bulk=0, search_local=0, search_scan=0;
    int64_t neighbor_tests=0, body_tests=0, wall_tests=0;
    int islands=0, singles=0, largest=0, visits=0;
    int passes=0, contacts=0;
    int capped=0, propagated=0, projections=0, stopped=0;
    int small_rescues=0, free_islands=0, coupled=0, wall_projections=0, transfers=0;
    double wall_penetration=0;
    double propagation=0, discarded=0, advanced=0, penetration=0, stopped_distance=0;
    int zero=0, repeated=0, peak=0;
    Id peakA=0,peakB=0;
    double beforeA=0,beforeB=0,afterA=0,afterB=0;
    int incremental_islands=0, local_updates=0, time_advances=0;
    int batch_updates=0, tree_rebuilds=0;
    int reused_leaves=0, uniform_pairs=0;
    double search_batch=0;
    void mark(double& field) {
        if (!enabled) return;
        auto now=Clock::now();
        field += std::chrono::duration<double,std::micro>(now-last).count();
        last=now;
    }
};

class World {
    using Grid = std::map<std::pair<int,int>,std::vector<Id>>;
    Grid fixed, moving;
    std::map<Id,Box> walls;
    std::map<Id,Span> spans;
    friend class Terrain;
    friend class Controller;
    std::map<Id,Body> bodies;
    bool pushing;
    void index_bodies();
    double support_top(Vec p,double radius,double ceiling) const;
    void prepare_step(Id id,Body& body,Vec& delta);
    void settle_step(Id id,Body& body);
    // One-based links survive vector growth. Hash collisions are filtered
    // by exact signed coordinates, including for sparse distant groups.
    template<class T> struct FlatGrid {
        using Key=std::pair<int,int>;
        struct Entry { Key key; T value; size_t previous; };
        std::vector<Entry> entries;
        std::vector<size_t> heads;
        void reset(size_t count) {
            entries.clear();
            heads.assign(4*count+1,0);
        }
        size_t bucket(Key key) const {
            return (uint32_t(key.first)*73856093u ^ uint32_t(key.second)*19349663u)%heads.size();
        }
        template<class F> void visit(Key key,F fn) const {
            for (auto j=heads[bucket(key)];j;) {
                const auto& e=entries[j-1];
                if (e.key==key) fn(e.value);
                j=e.previous;
            }
        }
        void insert(Key key,T value) {
            auto& head=heads[bucket(key)];
            entries.push_back({key,value,head});
            head=entries.size();
        }
    };
    FlatGrid<Id> mobile;
    std::set<Id> mobile_candidates(Box box) const;
    struct Workspace {
        FlatGrid<size_t> grid;
        std::vector<size_t> parent, first, next;
        std::vector<Move> motions;
    } work;
    void solve(std::map<Id,Move>& moves, Id platform, bool denseMotion);
public:
    StepProfile profile;
    bool use_islands=true, use_incremental=true, trace=false;
    bool use_batch=true;
    bool use_frontier=true, use_flat=true;
    bool use_propagation=true, audit_contacts=false, use_constraints=true;
    std::vector<std::pair<Id,Id>> hits;
    explicit World(bool enable_push = false) : pushing(enable_push) {}
    void wall(Id id, Box bounds, Span vertical = {});
    bool remove_wall(Id id);
    bool is_mobile(Id id) const { return bodies.count(id)!=0; }
    bool occupied(Id id) const { return walls.count(id) || bodies.count(id); }
    void add(Id id, Body body);
    const Body& body(Id id) const { return bodies.at(id); }
    void drive(const std::map<Id,Motion*>& motors, const std::set<Id>& halted = {}, Passenger* player = nullptr);
    void step(std::map<Id,Move> moves, Id platform=0);
    std::pair<Id,double> cast_static_3d(Point start, Point delta, double radius) const;
    Hit cast(Vec start, Vec delta, double radius = 0, Id exclude = 0, Span vertical = {}, bool fixed_only = false) const;
    std::vector<Id> nearby(Vec center, double radius, Id exclude = 0, Span vertical = {}) const;
};
}
