#include "world.hpp"
#include "motion.hpp"
#include <algorithm>
#include <cmath>
#include <stdexcept>

namespace bot {
namespace {
constexpr Id actor = -2; // Solver-only player, never an external geometry ID.
constexpr double eps = 1e-10;
double length(Vec v) { return std::hypot(v.x,v.z); }
Vec rotate(Vec v, double a) {
    const double c = std::cos(a), s = std::sin(a);
    return {c*v.x+s*v.z, c*v.z-s*v.x};
}
Box bounds(Vec p, Vec d, double r) {
    return {{p.x+std::min(0.,d.x)-r,p.z+std::min(0.,d.z)-r},
            {p.x+std::max(0.,d.x)+r,p.z+std::max(0.,d.z)+r}};
}
bool overlaps(Box a, Box b) {
    return a.lo.x <= b.hi.x && b.lo.x <= a.hi.x &&
           a.lo.z <= b.hi.z && b.lo.z <= a.hi.z;
}
template<class F> void cells(Box b, F visit) {
    for (int x = int(std::floor(b.lo.x/4)); x <= std::floor(b.hi.x/4); ++x)
        for (int z = int(std::floor(b.lo.z/4)); z <= std::floor(b.hi.z/4); ++z)
            visit(std::make_pair(x,z));
}
template<class Grid> std::set<Id> candidates(const Grid& grid, Box box) {
    std::set<Id> ids;
    cells(box,[&](auto key) {
        const auto it = grid.find(key);
        if (it != grid.end()) ids.insert(it->second.begin(), it->second.end());
    });
    return ids;
}
double reach(const Body& b) {
    double r = 0;
    for (auto c : b.shape) r = std::max(r,length(c.offset)+c.radius);
    return r;
}
Vec closest(Vec p, Box b) {
    return {std::clamp(p.x,b.lo.x,b.hi.x),std::clamp(p.z,b.lo.z,b.hi.z)};
}
struct Contact {
    double t = 2;
    Vec n;
    void take(double time, Vec normal) {
        if (time >= -eps && time <= 1 && time < t) {
            t = std::max(0.,time);
            n = normal;
        }
    }
};

// One leaf per source in ID order. The left subtree wins exact ties, just
// like the sequential scan. Updating a leaf also removes its old event.
template<class Event> class ContactTree {
    size_t base=1;
    std::vector<Event> tree;
    std::vector<unsigned char> queued;
    std::vector<std::vector<size_t>> incoming;
    std::vector<size_t> dirty;
    std::vector<size_t> parents;
    std::vector<unsigned char> marked, moving;
    std::vector<size_t> active;
    // Dense set of leaves whose relative motion may change after advancing.
    // slots use one-based indices so zero denotes a reusable miss.
    std::vector<size_t> frontier, slots;
    std::vector<size_t> offsets, reverse;
    size_t activeCount=0;
    void parent(size_t j) {
        if (j && !marked[j]) {
            marked[j]=true;
            parents.push_back(j);
        }
    }
    void merge(size_t i) {
        const auto& a=tree[2*i];
        const auto& b=tree[2*i+1];
        tree[i]=b.hit.t<a.hit.t ? b : a;
    }
    void enqueue(size_t i) {
        if (queued[i]) return;
        queued[i]=true;
        dirty.push_back(i);
    }
public:
    void reset(size_t count,bool compact) {
        base=1;
        while (base<count) base*=2;
        tree.assign(2*base,{});
        if (compact) offsets.assign(count+1,0);
        else {
            incoming.resize(count);
            for (auto& list:incoming) list.clear();
        }
        queued.assign(count,false);
        dirty.clear();
    }
    // Count reverse edges, then fill backwards. offsets becomes the start
    // of each target's contiguous incoming range, with a final sentinel.
    template<class Bodies> void build_reverse(const Bodies& bodies,const std::vector<size_t>& pairs) {
        for (auto j:pairs) ++offsets[j];
        for (size_t i=1;i<offsets.size();++i) offsets[i]+=offsets[i-1];
        reverse.resize(pairs.size());
        for (size_t i=bodies.size();i--;) {
            const auto& s=bodies[i];
            for (size_t k=s.begin;k<s.end;++k) reverse[--offsets[pairs[k]]]=i;
        }
    }
    void begin_frontier() {
        marked.assign(base,false);
        slots.assign(queued.size(),0);
        frontier.clear();
    }
    void track(size_t i,bool needed) {
        if (needed && !slots[i]) {
            frontier.push_back(i);
            slots[i]=frontier.size();
        } else if (!needed && slots[i]) {
            const auto last=frontier.back();
            frontier[slots[i]-1]=last;
            slots[last]=slots[i];
            frontier.pop_back();
            slots[i]=0;
        }
    }
    void invalidate_endpoint(size_t i) {
        enqueue(i);
        for (size_t k=offsets[i];k<offsets[i+1];++k) enqueue(reverse[k]);
    }
    // Reuse the reverse edges and deduplication flags for FIFO relaxation.
    void seed_queue() {
        clear_changes();
        for (size_t i=0;i<queued.size();++i) enqueue(i);
    }
    size_t consume(size_t k) {
        size_t i=dirty[k];
        queued[i]=false;
        return i;
    }
    void invalidate_frontier() {
        for (auto i:frontier) enqueue(i);
    }
    void dependency(size_t source,size_t target) {
        incoming[target].push_back(source);
    }
    void begin_slice() {
        marked.assign(base,false);
        moving.assign(queued.size(),false);
        active.assign(queued.size(),0);
        activeCount=0;
    }
    // Each leaf depends on its source and every possible target, including
    // previous misses. Only response endpoints can acquire new translation.
    void motion(size_t i,Vec delta) {
        const bool live=delta.x!=0 || delta.z!=0;
        if (bool(moving[i])==live) return;
        moving[i]=live;
        auto change=[&](size_t source) {
            auto& count=active[source];
            if (live) {
                if (count++==0) ++activeCount;
            } else if (--count==0) --activeCount;
        };
        change(i);
        for (auto j:incoming[i]) change(j);
    }
    // Use contiguous scans for dense coverage. For small sets the short
    // leaf-to-root paths cost less than collecting a queue of parents.
    bool dense(size_t count) const { return count*4>=queued.size()*3; }
    void invalidate_motion() {
        if (dense(activeCount)) {
            clear_changes();
            return;
        }
        for (size_t i=0;i<active.size();++i) if (active[i]) enqueue(i);
    }
    enum class Mode { Local, Batch, Rebuild };
    Mode plan(size_t pairs) const {
        const auto n=queued.size(), count=dirty.size();
        if (!count) return Mode::Rebuild;
        // Longer paths favor earlier parent coalescing. Expensive leaves
        // favor retaining the sparse traversal until coverage is very high.
        if (count<=(n>=1024 ? 6u : 8u)) return Mode::Local;
        const size_t eighths=pairs>=n*3 ? 7 : (n>=512 ? 6 : 5);
        return count*8>=n*eighths ? Mode::Rebuild : Mode::Batch;
    }
    Mode select(bool adaptive) {
        if (adaptive && dense(dirty.size())) clear_changes();
        if (dirty.empty()) return Mode::Rebuild;
        return adaptive && dirty.size()>8 ? Mode::Batch : Mode::Local;
    }
    template<class Search> Event update(Mode mode,Search search) {
        if (mode==Mode::Rebuild) {
            if (dirty.empty()) return earliest(search);
            // Dense traversal still retains every certified clean leaf.
            for (size_t i=0;i<queued.size();++i)
                if (queued[i]) tree[base+i]=search(i);
            for (size_t j=base-1;j;j--) merge(j);
            clear_changes();
            return tree[1];
        }
        for (auto i:dirty) {
            const auto leaf=base+i;
            auto next=search(i);
            // A miss replacing a miss cannot change any ancestor.
            if (!next.source && !tree[leaf].source) continue;
            tree[leaf]=next;
            if (mode==Mode::Local) {
                for (auto j=leaf/2;j;j/=2) merge(j);
            } else parent(leaf/2);
        }
        // Leaf parents enter first, so each level is complete before the
        // next is consumed. The same ancestor is never merged twice.
        for (size_t k=0;k<parents.size();++k) {
            const auto j=parents[k];
            marked[j]=false;
            merge(j);
            parent(j/2);
        }
        parents.clear();
        clear_changes();
        return tree[1];
    }
    void invalidate(size_t i) {
        // The lower ID owns the pair. Even a previous miss must be retested
        // when a push or a slide changes the higher ID's trajectory.
        enqueue(i);
        for (auto j:incoming[i]) enqueue(j);
    }
    void clear_changes() {
        for (auto i:dirty) queued[i]=false;
        dirty.clear();
    }
    const auto& changes() const { return dirty; }
    template<class Search> Event earliest(Search search) {
        if (dirty.empty()) {
            for (size_t i=0;i<queued.size();++i) tree[base+i]=search(i);
            for (size_t j=base-1;j;j--) merge(j);
        } else {
            for (auto i:dirty) {
                tree[base+i]=search(i);
                for (auto j=(base+i)/2;j;j/=2) merge(j);
            }
            clear_changes();
        }
        return tree[1];
    }
};

// Relative point against a disk. Existing overlaps may separate freely.
Contact disk(Vec p, Vec d, double r, bool query = false) {
    const double a = d.dot(d), b = p.dot(d), c = p.dot(p)-r*r;
    if (c <= 0 && query) return {0,{}};
    if (b >= 0 || a <= eps*eps) return {};
    const double disc = b*b-a*c;
    if (disc < 0) return {};
    const double t = c <= 0 ? 0 : c/(-b+std::sqrt(disc));
    const Vec v = p+d*t;
    if (t > 1 || (!query && v.dot(d) >= -eps*length(v))) return {};
    return {t,v*(1/std::max(eps,length(v)))};
}

// Rounded Minkowski boundary: four finite faces and four circular caps.
Contact rectangle(Vec p, Vec d, double r, Box box, bool query = false) {
    Vec v = p-closest(p,box);
    if (v.dot(v) <= r*r) {
        if (query) return {0,{}};
        if (length(v) < eps) {
            const double distances[] = {p.x-box.lo.x,box.hi.x-p.x,p.z-box.lo.z,box.hi.z-p.z};
            const Vec normals[] = {{-1,0},{1,0},{0,-1},{0,1}};
            v = normals[std::min_element(distances,distances+4)-distances];
        }
        if (v.dot(d) < -eps*length(v)) return {0,v*(1/length(v))};
        return {};
    }
    Contact best;
    for (double sign : {-1.,1.}) {
        if (sign*d.x < -eps) {
            const double t = ((sign<0 ? box.lo.x : box.hi.x)+sign*r-p.x)/d.x;
            const double z = p.z+t*d.z;
            if (z >= box.lo.z && z <= box.hi.z) best.take(t,{sign,0});
        }
        if (sign*d.z < -eps) {
            const double t = ((sign<0 ? box.lo.z : box.hi.z)+sign*r-p.z)/d.z;
            const double x = p.x+t*d.x;
            if (x >= box.lo.x && x <= box.hi.x) best.take(t,{0,sign});
        }
    }
    if (r > 0) for (double x : {box.lo.x,box.hi.x}) for (double z : {box.lo.z,box.hi.z}) {
        auto cap = disk(p-Vec{x,z},d,r,query);
        best.take(cap.t,cap.n);
    }
    return best;
}
}

void World::wall(Id id, Box box, Span vertical) {
    if (id <= 0 || bodies.count(id) || walls.count(id) || !(vertical.bottom < vertical.top) ||
        !(box.lo.x < box.hi.x && box.lo.z < box.hi.z)) throw std::invalid_argument("invalid wall");
    walls.emplace(id,box);
    spans.emplace(id,vertical);
    cells(box,[&](auto key){ fixed[key].push_back(id); });
}
bool World::remove_wall(Id id) {
    auto wall = walls.find(id);
    if (wall == walls.end()) return false;
    cells(wall->second,[&](auto key) {
        auto it = fixed.find(key);
        auto& ids = it->second;
        ids.erase(std::remove(ids.begin(),ids.end(),id),ids.end());
        if (ids.empty()) fixed.erase(it);
    });
    spans.erase(id);
    walls.erase(wall);
    return true;
}
void World::add(Id id, Body b) {
    if (id <= 0 || bodies.count(id) || walls.count(id) || b.shape.empty() || b.mass <= 0)
        throw std::invalid_argument("invalid body");
    for (auto c : b.shape) if (!(c.radius > 0)) throw std::invalid_argument("invalid circle");
    const auto box = bounds(b.pos,{},reach(b));
    bodies.emplace(id,std::move(b));
    cells(box,[&](auto key){
        if (mobile.heads.empty()) moving[key].push_back(id);
        else mobile.insert(key,id);
    });
}
std::set<Id> World::mobile_candidates(Box box) const {
    // Query the last published layout even if the flag has just changed.
    if (mobile.heads.empty()) return candidates(moving,box);
    std::set<Id> result;
    cells(box,[&](auto key){ mobile.visit(key,[&](Id id){ result.insert(id); }); });
    return result;
}
void World::index_bodies() {
    moving.clear();
    if (use_flat && use_islands) mobile.reset(bodies.size());
    else mobile.heads.clear();
    for (auto& [id,b] : bodies)
        if (id != actor) cells(bounds(b.pos,{},reach(b)),[&](auto key){
            if (mobile.heads.empty()) moving[key].push_back(id);
            else mobile.insert(key,id);
        });
}
// Between crossings of box faces the squared distance to the solid box
// is quadratic. Solve on each interval, including rounded edges and corners.
static double sphere_box(Point start, Point delta, double radius, Box box, Span span) {
    const double p[] = {start.p.x,start.y,start.p.z};
    const double d[] = {delta.p.x,delta.y,delta.p.z};
    const double lo[] = {box.lo.x,span.bottom,box.lo.z};
    const double hi[] = {box.hi.x,span.top,box.hi.z};
    double cuts[8] = {0,1};
    int n = 2;
    for (int j=0;j<3;++j) if (d[j]!=0) {
        for (double plane : {lo[j],hi[j]}) {
            const double t = (plane-p[j])/d[j];
            if (t>0 && t<1) cuts[n++] = t;
        }
    }
    std::sort(cuts,cuts+n);
    for (int i=1;i<n;++i) {
        const double t = cuts[i-1], width = cuts[i]-t;
        if (!width) continue;
        double a=0,b=0,c=-radius*radius;
        for (int j=0;j<3;++j) {
            const double mid = p[j]+d[j]*(t+width*.5);
            if (mid>=lo[j] && mid<=hi[j]) continue;
            const double offset = p[j]+d[j]*t-std::clamp(mid,lo[j],hi[j]);
            a += d[j]*d[j];
            b += d[j]*offset;
            c += offset*offset;
        }
        if (c<=1e-14) return t;
        if (b>=0) continue;
        const double disc = b*b-a*c;
        if (disc < -1e-14*a) continue;
        const double root = c/(-b+std::sqrt(std::max(0.,disc)));
        if (root<=width+1e-12) return std::min(t+root,cuts[i]);
    }
    return 2;
}

std::pair<Id,double> World::cast_static_3d(Point start, Point delta, double radius) const {
    Id id = 0;
    double time = 1;
    for (Id candidate : candidates(fixed,bounds(start.p,delta.p,radius+eps))) {
        const double t = sphere_box(start,delta,radius,walls.at(candidate),spans.at(candidate));
        if (t<time || (t==time && (!id || candidate<id))) {
            time = t;
            id = candidate;
        }
    }
    return {id,time};
}
Hit World::cast(Vec p, Vec d, double r, Id exclude, Span vertical, bool fixed_only) const {
    Hit best;
    auto take = [&](Id id, Contact hit) {
        if (id == exclude || hit.t > 1) return;
        if (!best.id || hit.t < best.time || (hit.t == best.time && id < best.id))
            best = {id,hit.t,hit.n,p+d*hit.t-hit.n*r};
    };
    // Visit short segments in ray order instead of scanning a diagonal AABB.
    const int count = std::max(1,int(std::ceil(length(d)/4)));
    const Vec stride = d*(1./count);
    std::set<Id> visited;
    for (int i = 0; i < count && i <= best.time*count; ++i) {
        const auto box = bounds(p+stride*i,stride,r+eps);
        for (Id id : candidates(fixed,box))
            if (visited.insert(id).second && vertical.overlaps(spans.at(id))) take(id,rectangle(p,d,r,walls.at(id),true));
        if (fixed_only) continue;
        for (Id id : mobile_candidates(box)) {
            if (!visited.insert(id).second || !vertical.overlaps(bodies.at(id).vertical)) continue;
            const auto& b = bodies.at(id);
            for (auto c : b.shape)
                take(id,disk(p-b.pos-rotate(c.offset,b.yaw),d,r+c.radius,true));
        }
    }
    return best;
}
std::vector<Id> World::nearby(Vec p, double r, Id exclude, Span vertical) const {
    std::set<Id> result;
    auto box = bounds(p,{},r);
    for (Id id : candidates(fixed,box))
        if (vertical.overlaps(spans.at(id)) && length(p-closest(p,walls.at(id))) <= r) result.insert(id);
    for (Id id : mobile_candidates(box)) {
        const auto& b = bodies.at(id);
        if (!vertical.overlaps(b.vertical)) continue;
        for (auto c : b.shape)
            if (length(p-b.pos-rotate(c.offset,b.yaw)) <= r+c.radius) result.insert(id);
    }
    result.erase(exclude);
    return {result.begin(),result.end()};
}

// The highest tread touching the footprint carries the chassis. Only
// published solids count, so a missing floor cannot snap a robot downstairs.
double World::support_top(Vec p,double radius,double ceiling) const {
    double floor=-INFINITY;
    for (Id key:candidates(fixed,bounds(p,{},radius))) {
        const double top=spans.at(key).top;
        if (top<=ceiling+1e-8 && top>floor &&
            length(p-closest(p,walls.at(key)))<radius-1e-7) floor=top;
    }
    return floor;
}

void World::prepare_step(Id id,Body& b,Vec& delta) {
    const double r=b.shape.front().radius, y=b.vertical.bottom;
    const double next=support_top(b.pos+delta,r,y+b.step_height);
    if (next<y-b.step_height-1e-8) { delta={}; return; }
    if (next<=y+1e-8 || support_top(b.pos,r,y)<y-1e-8) return;
    const double cap=b.vertical.top+next-y;
    // Check the vertical lift and the full raised sweep before enabling it.
    if (cast(b.pos,{},r,id,{b.vertical.top,cap}).id ||
        cast(b.pos,delta,r,id,{next,cap}).id) return;
    b.vertical={next,cap};
}

void World::settle_step(Id id,Body& b) {
    const double r=b.shape.front().radius, y=b.vertical.bottom;
    const double floor=support_top(b.pos,r,y);
    if (floor<y-1e-8 && floor>=y-b.step_height-1e-8 &&
        !cast(b.pos,{},r-1e-7,id,{floor,y}).id)
        b.vertical={floor,b.vertical.top+(floor-y)};
}

void World::drive(const std::map<Id,Motion*>& motors, const std::set<Id>& halted, Passenger* player) {
    std::map<Id,Move> moves;
    auto* guests = player ? player->guests : nullptr;
    const bool dense=use_flat && use_islands && !guests;
    auto sync = [](const Body& b, Motion& motor) {
        motor.pose.y = b.vertical.bottom;
        motor.pose.x = b.pos.x;
        motor.pose.z = b.pos.z;
        motor.pose.yaw = b.yaw;
    };
    // Both maps iterate by ID. Reserve slot zero for the temporary passenger.
    auto bodyIt=bodies.begin();
    size_t index=player ? 1 : 0, platformIndex=0;
    if (dense) work.motions.assign(bodies.size()+index,{});
    for (auto [id,motor] : motors) {
        if (dense) {
            while (bodyIt!=bodies.end() && bodyIt->first<id) { ++bodyIt; ++index; }
            if (bodyIt==bodies.end() || bodyIt->first!=id) throw std::out_of_range("missing motor body");
            if (player && id==player->platform) platformIndex=index;
        }
        auto& chassis=dense ? bodyIt->second : bodies.at(id);
        sync(chassis,*motor);
        const auto before = motor->state();
        motor->advance(halted.count(id) != 0);
        const auto& after = motor->state();
        auto& move=dense ? work.motions[index] : moves[id];
        move={{after.x-before.x,after.z-before.z},after.yaw-before.yaw};
        if (chassis.step_height>0) prepare_step(id,chassis,move.delta);
    }
    // Negative IDs are unavailable to externally registered bodies and walls.
    Vec offset, start;
    double heading = 0;
    if (player) {
        if (player->platform) {
            auto& base = bodies.at(player->platform);
            // A platform without a motor has zero displacement.
            Move stationary;
            auto& m = dense ? (platformIndex ? work.motions[platformIndex] : stationary)
                            : moves[player->platform];
            start = player->body.pos;
            offset = player->body.pos-base.pos;
            heading = base.yaw;
            const Vec ride = m.delta+rotate(offset,m.turn)-offset;
            if (player->body.mass > base.capacity ||
                cast(player->body.pos,ride,player->body.shape.front().radius,
                     player->platform,player->body.vertical).id) m = {};
            base.mass += player->body.mass;
        }
        bodies.emplace(actor,player->body);
        (dense ? work.motions[0] : moves[actor]) = player->motion;
    }
    if (guests) for (auto& [id,g]:*guests) {
        bodies.emplace(id,g.body);
        moves[id]=g.motion;
    }
    profile.mark(profile.drive);
    solve(moves,player ? player->platform : 0,dense);
    if (player) {
        player->body = bodies.at(actor);
        bodies.erase(actor);
        if (player->platform) {
            auto& base = bodies.at(player->platform);
            base.mass -= player->body.mass;
            auto& p = player->body;
            const Vec target = base.pos+rotate(offset,base.yaw-heading);
            const Vec ride = target - start;
            auto hit = cast(p.pos,ride,p.shape.front().radius,player->platform,p.vertical);
            player->carry = ride*hit.time;
            p.pos = p.pos+player->carry;
        }
    }
    if (guests) {
        for (auto& [id,g]:*guests) {
            g.body=bodies.at(id);
            bodies.erase(id);
        }
        index_bodies();
    }
    bodyIt=bodies.begin();
    for (auto [id,motor] : motors) {
        if (dense) while (bodyIt->first<id) ++bodyIt;
        auto& chassis=dense ? bodyIt->second : bodies.at(id);
        if (chassis.step_height>0) settle_step(id,chassis);
        sync(chassis,*motor);
    }
}

// Advance all bodies to the same earliest contact before changing their
// remaining displacements. Island candidates cover the full step, including pushes.
void World::step(std::map<Id,Move> moves,Id platform) {
    solve(moves,platform,false);
}
void World::solve(std::map<Id,Move>& moves,Id platform,bool denseMotion) {
    int slices = 1;
    size_t cursor=0;
    for (auto& [id,b] : bodies) {
        const auto turn = std::abs((denseMotion ? work.motions[cursor++] : moves[id]).turn);
        for (auto c : b.shape) {
            // Chord sagitta <= offset * angle^2 / 8, tolerance 0.01 mm.
            slices = std::max(slices,int(std::ceil(turn*std::sqrt(length(c.offset)/8e-5))));
        }
    }
    auto scale=[&](Move& m) {
        m.delta = m.delta*(1./slices);
        m.turn /= slices;
    };
    if (denseMotion) {
        if (slices>1) for (auto& m:work.motions) scale(m);
    } else for (auto& [id,m]:moves) scale(m);
    hits.clear();
    profile.mark(profile.response);
    struct Node {
        Id id;
        Body& body;
        Move motion;
        double radius, travel, push = 0;
        Box envelope;
        size_t local = 0;
        Node* parent = nullptr;
        std::vector<Node*> neighbors;
        std::vector<std::pair<Id,const Box*>> walls;
    };
    std::vector<Node> nodes;
    nodes.reserve(bodies.size()); // Stable addresses for the step.
    double longest = 0;
    for (auto& [id,b]:bodies) {
        const auto motion=denseMotion ? work.motions[nodes.size()] : moves.at(id);
        const double travel = length(motion.delta)*slices;
        nodes.push_back({id,b,motion,reach(b),travel});
        longest = std::max(longest,travel);
    }
    std::map<Id,std::vector<Node*>> groups;
    const bool flat=use_flat && use_islands;
    const size_t count=nodes.size();
    if (!use_islands) {
        for (auto& n:nodes) groups[0].push_back(&n);
    } else {
        if (flat) {
            work.parent.resize(count);
            work.first.assign(count,count);
            work.next.resize(count);
            work.grid.reset(count);
            for (size_t i=0;i<count;++i) work.parent[i]=i;
        }
        auto root=[&](Node* n) {
            if (flat) {
                auto& p=work.parent;
                size_t i=n-nodes.data();
                while (p[i]!=i) {
                    p[i]=p[p[i]];
                    i=p[i];
                }
                return nodes.data()+i;
            }
            while (n->parent!=n) {
                n->parent=n->parent->parent;
                n=n->parent;
            }
            return n;
        };
        auto join=[&](Node* a,Node* b) {
            auto* left=root(a);
            auto* right=root(b);
            if (flat) work.parent[left-nodes.data()]=right-nodes.data();
            else left->parent=right;
        };
        // The original global bound is only needed to discover possible drivers.
        // Append each pair once, in increasing ID order even across grid seams.
        std::map<std::pair<int,int>,std::vector<Node*>> grid;
        for (auto& n:nodes) {
            n.parent=&n;
            const double travel=pushing ? longest*std::sqrt(2.) : n.travel;
            n.envelope=bounds(n.body.pos,{},n.radius+travel+1e-8);
            cells(n.envelope,[&](auto key){
                auto pair=[&](Node* prev) {
                    auto& out=prev->neighbors;
                    if ((!out.empty() && out.back()==&n) ||
                        !overlaps(n.envelope,prev->envelope) ||
                        !n.body.vertical.overlaps(prev->body.vertical)) return;
                    out.push_back(&n);
                    if (pushing && prev->body.capacity>=n.body.mass)
                        n.push=std::max(n.push,prev->travel);
                    if (pushing && n.body.capacity>=prev->body.mass)
                        prev->push=std::max(prev->push,n.travel);
                };
                if (flat) {
                    work.grid.visit(key,[&](size_t index){ pair(&nodes[index]); });
                    work.grid.insert(key,size_t(&n-nodes.data()));
                } else {
                    auto& bucket=grid[key];
                    for (auto* prev:bucket) pair(prev);
                    bucket.push_back(&n);
                }
            });
        }
        // A slice starts with the body's own motion. At most one push replaces
        // its normal component, and a pushed body cannot drive another one.
        for (auto& n:nodes) {
            const double travel=std::hypot(n.travel,n.push);
            n.envelope=bounds(n.body.pos,{},n.radius+travel+1e-8);
            for (Id w:candidates(fixed,n.envelope)) {
                const auto& wall=walls.at(w);
                if (n.body.vertical.overlaps(spans.at(w)) && overlaps(n.envelope,wall))
                    n.walls.emplace_back(w,&wall);
            }
        }
        for (auto& n:nodes) {
            auto& out=n.neighbors;
            out.erase(std::remove_if(out.begin(),out.end(),[&](Node* j) {
                return !overlaps(n.envelope,j->envelope);
            }),out.end());
            for (auto* j:out) join(&n,j);
            if (platform && n.id==platform && nodes.front().id==actor)
                join(&nodes.front(),&n);
        }
        if (flat) {
            // Prepend backwards so both root and member order match the map.
            for (size_t i=count;i--;) {
                auto& head=work.first[root(&nodes[i])-nodes.data()];
                work.next[i]=head;
                head=i;
            }
        } else for (auto& n:nodes) groups[root(&n)->id].push_back(&n);
    }
    // Reuse the same dense working set across islands. Only the global
    // reference path needs ID lookups while searching for contacts.
    struct SolverBody {
        // Keep the fields touched at each positive TOI together.
        Vec pos;
        double yaw;
        Move rest;
        bool fresh=false;
        double radius;
        Id id;
        Node* node;
        Box swept;
        Vec chord;
        size_t begin, end;
        bool centered, pushed;
    };
    std::vector<SolverBody> state;
    std::vector<size_t> neighbors;
    std::map<Id,size_t> global_index;
    struct Event {
        Contact hit;
        SolverBody* source=nullptr;
        SolverBody* target=nullptr;
        Id other=0;
    };
    ContactTree<Event> events;
    std::map<std::pair<Id,Id>,int> frequencies;
    struct Correction {
        unsigned count=0;
        double turnFraction=1;
        Vec previous;
        double limit=0;
    };
    std::vector<Correction> corrections;
    profile.mark(profile.grouping);
    auto solveGroup=[&](const std::vector<Node*>& members) {
        if (profile.enabled) {
            ++profile.islands;
            profile.singles += members.size()==1;
            profile.largest = std::max(profile.largest,int(members.size()));
        }
        // A singleton with no static candidate has no possible contact.
        // Preserve per-slice rounding, including slices due to other islands.
        if (use_constraints && use_islands && members.size()==1 && members.front()->walls.empty()) {
            auto& node=*members.front();
            const Vec start=node.body.pos;
            for (int slice=0;slice<slices;++slice) {
                node.body.pos=node.body.pos+node.motion.delta;
                node.body.yaw+=node.motion.turn;
            }
            if (audit_contacts && node.id!=actor) profile.advanced+=length(node.body.pos-start);
            if (profile.enabled) {
                ++profile.free_islands;
                profile.passes+=slices;
                profile.visits+=slices;
            }
            return;
        }
        state.clear();
        state.reserve(members.size());
        neighbors.clear();
        for (auto* node:members) {
            node->local=state.size();
            if (!use_islands) global_index.emplace(node->id,node->local);
            const auto& b=node->body;
            state.push_back({b.pos,b.yaw,{},false,node->radius,node->id,node});
            state.back().centered=use_islands && b.shape.size()==1 &&
                b.shape[0].offset.x==0 && b.shape[0].offset.z==0;
        }
        for (auto* node:members) {
            auto& s=state[node->local];
            s.begin=neighbors.size();
            for (auto* j:node->neighbors) neighbors.push_back(j->local);
            s.end=neighbors.size();
        }
        const bool incremental=use_incremental && use_islands && state.size()>=32 &&
            std::all_of(state.begin(),state.end(),[](const auto& s){ return s.centered; });
        const bool compact=incremental && use_batch && use_frontier;
        if (incremental) {
            if (profile.enabled) ++profile.incremental_islands;
            events.reset(state.size(),compact);
            if (compact) events.build_reverse(state,neighbors);
            else for (const auto& s:state)
                for (size_t k=s.begin;k<s.end;++k)
                    events.dependency(s.node->local,neighbors[k]);
        }
        for (int slice = 0; slice < slices; ++slice) {
            // Bound the two rounding errors of (pos + delta) - pos.
            // At |pos|, |delta| <= 2^14 two equal translations differ by
            // less than eps in chord length, so disk() must reject the pair.
            auto small=[](Vec v){ return std::abs(v.x)<=16384 && std::abs(v.z)<=16384; };
            bool bounded=compact;
            for (auto& s:state) {
                s.rest=s.node->motion;
                s.fresh=false;
                if (bounded && !small(s.pos)) bounded=false;
                s.pushed=false;
            }
            auto advance = [&](double fraction) {
                for (auto& s:state) {
                    if (compact) {
                        if (!s.rest.delta.x && !s.rest.delta.z && !s.rest.turn) continue;
                        s.fresh=false;
                    }
                    s.pos = s.pos+s.rest.delta*fraction;
                    s.yaw += s.rest.turn*fraction;
                    s.rest.delta = s.rest.delta*(1-fraction);
                    s.rest.turn *= 1-fraction;
                    if (bounded && !small(s.pos)) bounded=false;
                }
            };
            // A new slice resets all motions, including after iteration exhaustion.
            if (incremental) events.clear_changes();
            const bool adaptive=incremental && use_batch;
            SolverBody *changedA=nullptr,*changedB=nullptr;
            Vec previousA,previousB;
            bool traveled=false,forceFull=false;
            if (compact) events.begin_frontier();
            else if (adaptive) {
                events.begin_slice();
                for (const auto& s:state) events.motion(s.node->local,s.rest.delta);
            }
            size_t workDone=0;
            bool finished=false;
            double remaining=1.;
            auto audit=[&](const SolverBody& a,const SolverBody* b,Id id,Vec n,
                           double va,double vb,double t) {
                if (!audit_contacts) return;
                if (t==0) ++profile.zero;
                const int count=++frequencies[{a.id,id}];
                if (count>1) ++profile.repeated;
                if (count>profile.peak) {
                    profile.peak=count;
                    profile.peakA=a.id;
                    profile.peakB=id;
                    // Demo runs at 60 Hz. Convert remaining displacement to m/s.
                    const double rate=remaining>0 ? 60.*slices/remaining : 0;
                    profile.beforeA=va*rate;
                    profile.beforeB=vb*rate;
                    profile.afterA=a.rest.delta.dot(n)*rate;
                    profile.afterB=b ? b->rest.delta.dot(n)*rate : 0;
                }
            };
            // The exact tree handles the beginning of each slice. Recheck
            // dependent pairs and walls after every remaining-path change.
            auto relax=[&] {
                events.seed_queue();
                corrections.assign(state.size(),{});
                if (profile.enabled) ++profile.propagated;
                auto commit=[&](size_t index,Vec old,Vec normal,bool stalled,bool pushed) {
                    auto& d=state[index].rest.delta;
                    if (!stalled && old.x==d.x && old.z==d.z) return;
                    auto& c=corrections[index];
                    // The current projection may close the preceding contact.
                    // Solve both supporting planes along the current tangent.
                    // Decline ill-conditioned or envelope-enlarging corrections.
                    if (use_constraints && !pushed && !stalled) {
                        const double deficit=c.limit-c.previous.dot(d);
                        const Vec tangent={-normal.z,normal.x};
                        const double cross=c.previous.dot(tangent);
                        if (deficit>eps && std::abs(cross)>1e-8) {
                            const auto candidate=d+tangent*(deficit/cross);
                            if (candidate.dot(candidate)<=old.dot(old) &&
                                candidate.dot(normal)>=d.dot(normal)-eps) {
                                d=candidate;
                                if (profile.enabled) ++profile.coupled;
                            }
                        }
                        c.previous=normal;
                        c.limit=std::min(0.,d.dot(normal));
                    } else if (pushed) {
                        c.previous={};
                        c.limit=0;
                    }
                    if (stalled || ++c.count>=32) {
                        if (profile.enabled && (d.x || d.z)) ++profile.stopped;
                        if (profile.enabled) profile.stopped_distance+=length(d);
                        d={};
                    }
                    events.invalidate_endpoint(index);
                };
                for (size_t q=0;q<events.changes().size();++q) {
                    const auto i=events.consume(q);
                    auto& a=state[i];
                    if (profile.enabled) {
                        ++profile.visits;
                        profile.neighbor_tests+=a.end-a.begin;
                    }
                    if (use_constraints) for (auto [id,wall]:a.node->walls) {
                        auto& d=a.rest.delta;
                        if (!d.x && !d.z) break;
                        if (profile.enabled) ++profile.wall_tests;
                        const auto h=rectangle(a.pos,a.pos+d-a.pos,a.radius,*wall);
                        if (h.t>=1) continue;
                        if (trace) hits.emplace_back(a.id,id);
                        if (profile.enabled) {
                            ++profile.contacts;
                            ++profile.wall_projections;
                        }
                        const auto old=d;
                        const double v=d.dot(h.n);
                        // The hit tangent supports the rounded rectangle,
                        // including its corner arcs. Keep the pre-hit travel.
                        d=d+h.n*(std::min(0.,v*h.t+4*eps)-v);
                        corrections[i].turnFraction=std::min(corrections[i].turnFraction,h.t);
                        commit(i,old,h.n,d.x==old.x && d.z==old.z,false);
                        audit(a,nullptr,id,h.n,v,0,h.t);
                    }
                    for (size_t k=a.begin;k<a.end;++k) {
                        const auto j=neighbors[k];
                        auto& b=state[j];
                        auto& da=a.rest.delta;
                        auto& db=b.rest.delta;
                        const Vec p=a.pos-b.pos;
                        const Vec d=(a.pos+da-a.pos)-(b.pos+db-b.pos);
                        const double r=a.radius+b.radius;
                        if (std::abs(p.x)>r+std::abs(d.x)+1e-8 ||
                            std::abs(p.z)>r+std::abs(d.z)+1e-8) continue;
                        if (profile.enabled) ++profile.body_tests;
                        const auto h=disk(p,d,r);
                        if (h.t>=1) continue;
                        if (trace) hits.emplace_back(a.id,b.id);
                        if (profile.enabled) {
                            ++profile.contacts;
                            ++profile.projections;
                        }
                        // Project the endpoint onto the separating plane at
                        // the start of the sweep. Tangential motion survives.
                        // Each normal component moves towards zero, keeping
                        // the original conservative pair envelopes valid.
                        const double distance=length(p);
                        const Vec n=p*(1./std::max(distance,eps));
                        const double va=da.dot(n),vb=db.dot(n);
                        const auto oldA=da,oldB=db;
                        bool pushA=false,pushB=false;
                        if (va<vb && use_constraints && pushing && !a.pushed && !b.pushed) {
                            // Transfer only the closure beyond the initial gap.
                            // A passive body may receive one push and may not
                            // drive another. Its new path is rechecked too.
                            const double gap=std::max(0.,distance-r-4*eps);
                            const double excess=std::max(0.,vb-va-gap);
                            if (excess>0 && va<0 && vb<=0 && a.node->body.capacity>=b.node->body.mass) {
                                db=db-n*excess;
                                pushB=b.pushed=true;
                            } else if (excess>0 && vb>0 && va>=0 && b.node->body.capacity>=a.node->body.mass) {
                                da=da+n*excess;
                                pushA=a.pushed=true;
                            }
                            if (profile.enabled && (pushA || pushB)) ++profile.transfers;
                        }
                        if (va<vb && !pushA && !pushB) {
                            const double shared=std::clamp(0.,va,vb);
                            const double ratio=std::clamp((distance-r-4*eps)/(vb-va),0.,1.);
                            da=da+n*((shared-va)*(1-ratio));
                            db=db+n*((shared-vb)*(1-ratio));
                        }
                        // Preserve rotation up to the earliest predicted
                        // impact. Repeated projections must not multiply it.
                        corrections[i].turnFraction=std::min(corrections[i].turnFraction,h.t);
                        corrections[j].turnFraction=std::min(corrections[j].turnFraction,h.t);
                        // Saturate only an oscillating endpoint, never the
                        // entire island. A stopped endpoint cannot regain
                        // motion here. Recheck every dependent sweep.
                        const bool stalled=da.x==oldA.x && da.z==oldA.z &&
                                           db.x==oldB.x && db.z==oldB.z;
                        commit(i,oldA,n,stalled,pushA);
                        commit(j,oldB,n*(-1.),stalled,pushB);
                        audit(a,&b,b.id,n,va,vb,h.t);
                    }
                }
                events.clear_changes();
                for (size_t i=0;i<state.size();++i)
                    state[i].rest.turn*=corrections[i].turnFraction;
                if (profile.enabled) profile.mark(profile.propagation);
                advance(1);
            };
            bool eligible=use_propagation && compact && (state.size()>=256 || (use_constraints && bodies.size()>=256));
            // A uniform or exactly opposed convoy can make many useful
            // positive advances. Only take the early shortcut for distinct
            // velocity classes. The repeated-event guard applies to both.
            bool diverse=false;
            if (eligible && state.size()>=256) {
                const auto v=state.front().rest.delta;
                for (const auto& s:state) {
                    const auto d=s.rest.delta;
                    auto smallDiff=[](Vec a){ return std::abs(a.x)<1e-8 && std::abs(a.z)<1e-8; };
                    if (!smallDiff(d-v) && !smallDiff(d+v)) { diverse=true; break; }
                }
            }
            // Unsupported shapes retain the original bounded solver.
            for (size_t iteration = 0; iteration < 8+4*bodies.size(); ++iteration) {
                // A jam can split off below the 32-body tree threshold.
                // Build reverse links only when the scan actually stalls.
                if (iteration==64 && state.size()<32 && use_constraints && use_propagation &&
                    use_islands && use_incremental && use_batch && use_frontier && bodies.size()>=256 &&
                    std::all_of(state.begin(),state.end(),[&](const SolverBody& s){
                        return s.centered && s.id!=actor && !s.node->body.creature && small(s.pos);
                    })) {
                    profile.mark(profile.response);
                    if (profile.enabled) ++profile.small_rescues;
                    events.reset(state.size(),true);
                    events.build_reverse(state,neighbors);
                    relax();
                    finished=true;
                    break;
                }
                if (eligible && bounded &&
                    ((diverse && workDone>6*state.size()) ||
                     iteration>=std::max(size_t{512},2*state.size()))) {
                    eligible=std::all_of(state.begin(),state.end(),[&](const SolverBody& s){
                        return use_constraints ? s.id!=actor && !s.node->body.creature :
                            s.node->walls.empty() && (!pushing || s.node->body.capacity==0);
                    });
                    if (eligible) {
                        profile.mark(profile.response);
                        relax();
                        finished=true;
                        break;
                    }
                }
                if (compact && changedA) {
                    // Responses often stop only one endpoint. The other
                    // endpoint and its incoming edges remain valid unless
                    // time advanced, in which case live leaves are queued.
                    auto touch=[&](SolverBody* s,Vec before) {
                        const auto d=s->rest.delta;
                        if (d.x==before.x && d.z==before.z) return;
                        s->fresh=false;
                        events.invalidate_endpoint(size_t(s-state.data()));
                    };
                    touch(changedA,previousA);
                    if (changedB) touch(changedB,previousB);
                    // A coordinate crossing invalidates the rounding proof.
                    if (forceFull) events.clear_changes();
                    else if (traveled) events.invalidate_frontier();
                    // An unchanged zero-time event may repeat up to the
                    // original iteration cap. Recheck its owner in that case.
                    else if (events.changes().empty())
                        events.invalidate_endpoint(size_t(changedA-state.data()));
                } else if (changedA) {
                    events.motion(changedA->node->local,changedA->rest.delta);
                    if (changedB) events.motion(changedB->node->local,changedB->rest.delta);
                }
                profile.mark(profile.response);
                using Mode=ContactTree<Event>::Mode;
                const auto mode=compact ? events.plan(neighbors.size()) :
                    incremental ? events.select(adaptive) : Mode::Rebuild;
                const bool partial=mode!=Mode::Rebuild;
                workDone+=events.changes().empty() ? state.size() : events.changes().size();
                if (profile.enabled) {
                    ++profile.passes;
                    const size_t visits=events.changes().empty() ? state.size() : events.changes().size();
                    profile.visits+=int(visits);
                    if (compact && traveled)
                        profile.reused_leaves+=int(state.size()-visits);
                    profile.local_updates += mode==Mode::Local;
                    profile.batch_updates += mode==Mode::Batch;
                    profile.tree_rebuilds += incremental && !partial;
                }
                Grid swept;
                auto refresh = [&](SolverBody& s) {
                    const double padding = use_islands ? 1e-8 : 0.;
                    s.swept=bounds(s.pos,s.rest.delta,s.radius+padding);
                    if (!use_islands) cells(s.swept,[&](auto key){ swept[key].push_back(s.id); });
                    // Preserve the rounding of the general path at large coordinates.
                    if (s.centered) s.chord=s.pos+s.rest.delta-s.pos;
                };
                if (!compact) {
                    if (partial) for (auto i:events.changes()) refresh(state[i]);
                    else for (auto& s:state) refresh(s);
                }
                profile.mark(profile.grid);
                auto search = [&](SolverBody& s,Event& best) {
                    const auto& node=*s.node;
                    auto consider = [&](Id id, SolverBody* body, Contact h) {
                        if (h.t < best.hit.t) best={h,&s,body,id};
                    };
                    auto test_circle = [&](Vec start, Vec d, double radius) {
                        auto test_body = [&](SolverBody& t) {
                            if (profile.enabled) ++profile.body_tests;
                            if (t.centered) {
                                consider(t.id,&t,disk(start-t.pos,d-t.chord,radius+t.radius));
                                return;
                            }
                            for (auto e:t.node->body.shape) {
                                const auto q=t.pos+rotate(e.offset,t.yaw);
                                const auto v=t.pos+t.rest.delta+rotate(e.offset,t.yaw+t.rest.turn)-q;
                                consider(t.id,&t,disk(start-q,d-v,radius+e.radius));
                            }
                        };
                        if (use_islands) {
                            if (profile.enabled) {
                                profile.wall_tests+=node.walls.size();
                                profile.neighbor_tests+=s.end-s.begin;
                            }
                            for (const auto& [w,wall]:node.walls) {
                                if (overlaps(s.swept,*wall))
                                    consider(w,nullptr,rectangle(start,d,radius,*wall));
                            }
                            for (size_t k=s.begin;k<s.end;++k) {
                                auto& t=state[neighbors[k]];
                                if (overlaps(s.swept,t.swept)) test_body(t);
                            }
                        } else {
                            for (Id w:candidates(fixed,s.swept)) if (node.body.vertical.overlaps(spans.at(w)))
                                consider(w,nullptr,rectangle(start,d,radius,walls.at(w)));
                            for (Id j:candidates(swept,s.swept)) if (j>s.id && node.body.vertical.overlaps(bodies.at(j).vertical))
                                test_body(state[global_index.at(j)]);
                        }
                    };
                    if (s.centered) {
                        test_circle(s.pos,s.chord,s.radius);
                    } else for (auto c:node.body.shape) {
                        const auto start=s.pos+rotate(c.offset,s.yaw);
                        const auto d=s.pos+s.rest.delta+rotate(c.offset,s.yaw+s.rest.turn)-start;
                        test_circle(start,d,c.radius);
                    }
                };
                Event best;
                if (!incremental) {
                    for (auto& s:state) search(s,best);
                } else {
                    auto leaf_search=[&](size_t i) {
                        Event leaf;
                        auto& s=state[i];
                        if (!compact) {
                            search(s,leaf);
                            return leaf;
                        }
                        auto ensure=[](SolverBody& b) {
                            if (b.fresh) return;
                            b.swept=bounds(b.pos,b.rest.delta,b.radius+1e-8);
                            b.chord=b.pos+b.rest.delta-b.pos;
                            b.fresh=true;
                        };
                        const auto delta=s.rest.delta;
                        const bool stationary=!delta.x && !delta.z;
                        bool live=!stationary && !s.node->walls.empty();
                        if (live) {
                            ensure(s);
                            for (auto [id,wall]:s.node->walls) {
                                if (!overlaps(s.swept,*wall)) continue;
                                auto h=rectangle(s.pos,s.chord,s.radius,*wall);
                                if (h.t<leaf.hit.t) leaf={h,&s,nullptr,id};
                            }
                        }
                        const bool uniform=stationary || (bounded && small(delta));
                        int skipped=0, tested=0;
                        for (size_t k=s.begin;k<s.end;++k) {
                            auto& t=state[neighbors[k]];
                            if (uniform && delta.x==t.rest.delta.x && delta.z==t.rest.delta.z) {
                                ++skipped;
                                continue;
                            }
                            live=true;
                            ensure(s);
                            ensure(t);
                            if (!overlaps(s.swept,t.swept)) continue;
                            ++tested;
                            auto h=disk(s.pos-t.pos,s.chord-t.chord,s.radius+t.radius);
                            if (h.t<leaf.hit.t) leaf={h,&s,&t,t.id};
                        }
                        if (profile.enabled) {
                            profile.wall_tests+=stationary ? 0 : s.node->walls.size();
                            profile.neighbor_tests+=s.end-s.begin;
                            profile.body_tests+=tested;
                            profile.uniform_pairs+=skipped;
                        }
                        events.track(i,live);
                        return leaf;
                    };
                    best=adaptive ? events.update(mode,leaf_search) : events.earliest(leaf_search);
                }
                const auto& [first,source,target,other]=best;
                if (profile.enabled) {
                    auto& bucket=!incremental ? profile.search_scan :
                        (mode==Mode::Batch ? profile.search_batch :
                         mode==Mode::Local ? profile.search_local : profile.search_bulk);
                    const auto before=bucket;
                    profile.mark(bucket);
                    profile.search+=bucket-before;
                }
                if (!source || first.t >= 1) {
                    advance(1);
                    finished=true;
                    break;
                }
                if (profile.enabled) ++profile.contacts;
                if (trace) hits.emplace_back(source->id,other);
                if (!compact && incremental) {
                    events.invalidate(source->node->local);
                    if (target) events.invalidate(target->node->local);
                    if (adaptive) {
                        changedA=source;
                        changedB=target;
                        if (first.t>0) events.invalidate_motion();
                    } else if (first.t>0) {
                        // Relative TOIs depend on rounded endpoints. A moving
                        // circle needs a new chord even without a response.
                        for (const auto& s:state) {
                            if (s.rest.delta.x!=0 || s.rest.delta.z!=0)
                                events.invalidate(s.node->local);
                            // A bulk rebuild is cheaper than many tree updates.
                            if (events.changes().size()>state.size()/8) {
                                events.clear_changes();
                                break;
                            }
                        }
                    }
                }
                if (profile.enabled && first.t>0) ++profile.time_advances;
                const bool wasBounded=bounded;
                if (!incremental || first.t>0) advance(first.t);
                if (compact) {
                    traveled=first.t>0;
                    forceFull=wasBounded && !bounded;
                    changedA=source;
                    changedB=target;
                    previousA=source->rest.delta;
                    if (target) previousB=target->rest.delta;
                }
                if (audit_contacts) remaining*=1-first.t;
                const auto n0=first.n;
                const double preA=audit_contacts ? source->rest.delta.dot(n0) : 0;
                const double preB=audit_contacts && target ? target->rest.delta.dot(n0) : 0;
                auto respond=[&] {
                    auto& ma = source->rest;
                    Vec n = first.n;
                    ma.turn = 0;
                    double va = ma.delta.dot(n);
                    if (!target) {
                        if (va < 0) ma.delta = ma.delta-n*va;
                        return;
                    }
                    auto& mb = target->rest;
                    mb.turn = 0;
                    double vb = mb.delta.dot(n);
                    if (va >= vb) return;
                    // Opposed robots both stop. A passive target receives at most
                    // one transfer per slice and cannot propagate it to a third body.
                    auto transfer = [&](SolverBody& driver, SolverBody& passive, double speed) {
                        if (!pushing || driver.pushed || passive.pushed ||
                            driver.node->body.capacity < passive.node->body.mass) return false;
                        auto& a=driver.node->body;
                        auto& b=passive.node->body;
                        if (a.creature && b.creature) return false;
                        if ((a.creature || b.creature) && va<0 && vb>0 &&
                            a.capacity-b.mass<=b.capacity-a.mass) return false;
                        a.did_push=true;
                        passive.pushed=true;
                        if (profile.enabled) ++profile.transfers;
                        auto& d = passive.rest.delta;
                        d = d+n*(speed-d.dot(n));
                        return true;
                    };
                    const bool player = source->id==actor || other==actor ||
                        source->node->body.creature || target->node->body.creature;
                    if (va < 0 && (vb <= 0 || player) && transfer(*source,*target,va)) return;
                    if (vb > 0 && (va >= 0 || player) && transfer(*target,*source,vb)) return;
                    const double shared = std::clamp(0.,va,vb);
                    ma.delta = ma.delta+n*(shared-va);
                    mb.delta = mb.delta+n*(shared-vb);
                };
                respond();
                audit(*source,target,other,n0,preA,preB,first.t);
            }
            if (!finished && profile.enabled) {
                ++profile.capped;
                for (const auto& s:state) profile.discarded+=length(s.rest.delta);
            }
        }
        for (auto* node:members) {
            const auto& s=state[node->local];
            if (audit_contacts && s.id!=actor) {
                profile.advanced+=length(s.pos-node->body.pos);
                if (s.centered) for (auto [id,wall]:node->walls)
                    profile.wall_penetration=std::max(profile.wall_penetration,
                        s.radius-length(s.pos-closest(s.pos,*wall)));
                if (s.centered) for (size_t k=s.begin;k<s.end;++k) {
                    const auto& b=state[neighbors[k]];
                    if (b.centered) profile.penetration=std::max(profile.penetration,
                        s.radius+b.radius-length(s.pos-b.pos));
                }
            }
            node->body.pos=s.pos;
            node->body.yaw=s.yaw;
        }
    };
    if (flat) {
        std::vector<Node*> members;
        for (auto head:work.first) {
            if (head==count) continue;
            members.clear();
            for (auto i=head;i!=count;i=work.next[i]) members.push_back(&nodes[i]);
            solveGroup(members);
        }
    } else for (const auto& group:groups) solveGroup(group.second);
    profile.mark(profile.response);
    index_bodies();
    profile.mark(profile.index);
}
}
