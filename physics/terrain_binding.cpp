#include "fleet.hpp"
#include "cache.hpp"
#include "controller.hpp"
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/godot.hpp>
#include <algorithm>
#include <cmath>
#include <limits>
#include <stdexcept>

using namespace godot;

class TerrainSpace : public RefCounted {
    GDCLASS(TerrainSpace, RefCounted)
    bot::World world;
    bot::GeometryCache cache{world};
    bot::Terrain terrain{world};
    bot::Walker player;
    bot::Controller controller;
    bot::Fleet fleet{world};
    bool active = false;

    static bot::Point point(Vector3 v) { return {{v.x,v.z},v.y}; }
    static bot::Box box(Rect2 r) {
        return {{r.position.x,r.position.y},{r.get_end().x,r.get_end().y}};
    }

public:
    bool configure_vm(int64_t workers,bool jit,bool fast) {
        auto guard=cache.write();
        return workers>=0 && workers<=64 && fleet.configure_vm(unsigned(workers),jit,fast);
    }
    Dictionary vm_stats() const {
        auto guard=cache.read();
        const auto [total,native]=fleet.instruction_counts();
        Dictionary result;
        result["workers"]=int(fleet.workers());
        result["instructions"]=int64_t(total);
        result["native_instructions"]=int64_t(native);
        return result;
    }
    String add_program(int64_t id,const PackedByteArray& bytes,Vector2 home,bool collecting,double bottom,double radius,double step_height) {
        auto guard=cache.write();
        if (bytes.is_empty() || bytes.size()>1048576 || !home.is_finite()) return "Invalid robot program or position";
        try {
            fleet.add(id,{bytes.ptr(),bytes.ptr()+bytes.size()},{home.x,home.y},collecting,bottom,radius,step_height);
        } catch (const std::exception& e) { return String::utf8(e.what()); }
        return {};
    }
    bool load_yard(int layout) {
        auto guard=cache.write();
        try { fleet.yard(layout); return true; }
        catch (const std::exception&) { return false; }
    }
    bool add_resource(int64_t id,Rect2 rect,double height,int kind,double kg,double bottom) {
        auto guard=cache.write();
        if (!rect.is_finite() || !rect.has_area() || kind<=0 || kind>255 || !(kg>0)) return false;
        try { fleet.box(id,box(rect),height,kind,kg,bottom); return true; }
        catch (const std::exception&) { return false; }
    }
    Array yard_shapes() const {
        auto guard=cache.read();
        Array rows;
        for (const auto& [id,b]:fleet.shapes()) {
            Dictionary row;
            row["id"]=id;
            row["rect"]=Rect2(b.rect.lo.x,b.rect.lo.z,b.rect.hi.x-b.rect.lo.x,b.rect.hi.z-b.rect.lo.z);
            row["height"]=b.height;
            row["bottom"]=b.bottom;
            auto it=fleet.resources().find(id);
            row["resource"]=it!=fleet.resources().end();
            row["visible"]=it==fleet.resources().end() || it->second.available;
            rows.append(row);
        }
        return rows;
    }
    bool radio(int64_t id,int left,int right) {
        auto guard=cache.write();
        try { fleet.input(id,left,right); return true; }
        catch (const std::out_of_range&) { return false; }
    }
    bool sensor_noise(int64_t id,int64_t seed) {
        auto guard=cache.write();
        return seed>=0 && seed<=UINT32_MAX && fleet.sensor_noise(id,uint32_t(seed));
    }
    Dictionary localization(int64_t id) const {
        auto guard=cache.read();
        Dictionary row;
        try {
            const auto p=fleet.localization(id);
            row["x"]=p.x; row["y"]=p.y; row["z"]=p.z; row["yaw"]=p.yaw;
        } catch (const std::out_of_range&) {}
        return row;
    }
    PackedByteArray resource_frame(int64_t id) const {
        auto guard=cache.read();
        const auto bytes=fleet.resource_frame(id);
        PackedByteArray frame;
        if (!bytes.empty()) {
            frame.resize(bytes.size());
            std::copy(bytes.begin(),bytes.end(),frame.ptrw());
        }
        return frame;
    }
    void step_programs() {
        auto guard=cache.write();
        fleet.advance();
    }
    PackedVector2Array program_positions() const {
        auto guard=cache.read();
        const auto positions=fleet.positions();
        PackedVector2Array result;
        result.resize(positions.size());
        auto* out=result.ptrw();
        for (const auto& p:positions) *out++=Vector2(p.x,p.z);
        return result;
    }
    Dictionary prepare_cells(const PackedVector2Array& positions,double side,int64_t size_m,
                             bool include_player,Vector2 player_pos) {
        Dictionary result;
        result["status"]="Failed";
        if (!std::isfinite(side) || side<=0 || size_m<=0 ||
            side/size_m>=std::numeric_limits<int>::max()) return result;
        // Match CityGeometry.ensure_area's Vector2 precision, half-open world
        // edges and inclusive high cell, including at negative coordinates.
        const Vector2 offset=Vector2(1,1)*side/2;
        if (!offset.is_finite()) return result;
        std::vector<bot::CellRange> ranges;
        ranges.reserve(positions.size()+include_player);
        const auto* points=positions.ptr();
        for (int64_t i=0;i<positions.size()+include_player;++i) {
            const bool player_area=i==positions.size();
            const auto p=player_area ? player_pos : points[i];
            if (!p.is_finite()) return result;
            // Robot device range plus motion/footprint, or player sweep.
            const auto area=Rect2(p,Vector2()).grow(player_area ? 5 : 13);
            const auto end=area.get_end();
            if (area.position.x < -offset.x || area.position.y < -offset.y ||
                end.x>=offset.x || end.y>=offset.y) {
                result["status"]="OutOfBounds";
                return result;
            }
            const Vector2i lo(((area.position+offset)/size_m).floor());
            const Vector2i hi(((end+offset)/size_m).floor());
            ranges.emplace_back(bot::Cell{lo.x,lo.y},bot::Cell{hi.x,hi.y});
        }
        auto batch=cache.prepare(std::move(ranges));
        Array cold;
        for (auto [x,z]:batch.cold_path) cold.append(Vector2i(x,z));
        result["status"]="Ready";
        result["cells"]=cold;
        result["requests"]=int64_t(batch.requests);
        result["unique"]=int64_t(batch.unique);
        result["reused"]=batch.reused;
        return result;
    }
    // Sample every four committed ticks and project 32 ticks ahead. Only
    // newly crossed cell edges can add work. Predictions never gate a tick.
    Array ahead_cells(const PackedVector2Array& current,const PackedVector2Array& previous,
                      double side,int64_t size_m,int64_t limit,int64_t budget) const {
        Array result;
        if (current.size()!=previous.size() || limit<=0 || budget<=0 ||
            !std::isfinite(side) || side<=0 || size_m<=0 || side/size_m>1e8) return result;
        const Vector2 offset=Vector2(1,1)*side/2;
        if (!offset.is_finite()) return result;
        std::vector<bot::CellRange> ahead;
        auto* now=current.ptr();
        auto* old=previous.ptr();
        for (int64_t i=0;i<current.size();++i) {
            if (now[i]==old[i] || !now[i].is_finite() || !old[i].is_finite()) continue;
            const auto delta=((now[i]-old[i])*8).limit_length(2);
            const auto area=Rect2(now[i],Vector2()).grow(13);
            const auto end=area.get_end();
            if (area.position.x < -offset.x || area.position.y < -offset.y ||
                end.x>=offset.x || end.y>=offset.y || !delta.is_finite()) continue;
            const auto lo=((area.position+offset)/size_m).floor();
            const auto hi=((end+offset)/size_m).floor();
            const auto a=((area.position+delta+offset)/size_m).floor();
            const auto b=((end+delta+offset)/size_m).floor();
            if (a.x>=lo.x && a.y>=lo.y && b.x<=hi.x && b.y<=hi.y) continue;
            const int last=int(std::ceil(side/size_m))-1;
            ahead.emplace_back(bot::Cell{std::max(0,int(a.x)),std::max(0,int(a.y))},
                               bot::Cell{std::min(last,int(b.x)),std::min(last,int(b.y))});
        }
        if (!ahead.empty())
            for (auto [x,z]:cache.missing(ahead,limit,budget)) result.append(Vector2i(x,z));
        return result;
    }
    Array snapshots() const {
        auto guard=cache.read();
        Array rows;
        for (const auto& r:fleet.snapshots()) {
            Dictionary d;
            d["id"]=r.id; d["tick"]=int64_t(r.pose.tick);
            d["x"]=r.pose.x; d["y"]=r.pose.y; d["z"]=r.pose.z; d["yaw"]=r.pose.yaw;
            d["left"]=r.pose.left; d["right"]=r.pose.right;
            d["grip"]=r.grip; d["reason"]=r.reason; d["held"]=r.held;
            d["delivered"]=r.delivered; d["status"]=r.status;
            d["action"]=r.action; d["track"]=r.track;
            d["finished"]=r.finished; d["error"]=String::utf8(r.error.c_str());
            rows.append(d);
        }
        return rows;
    }
    bool touch(Vector2i cell) { return cache.touch({cell.x,cell.y}); }
    bool edit_cells(Array batch) {
        std::vector<bot::GeometryCache::Edit> edits;
        edits.reserve(batch.size());
        auto copy=[](Array cells,std::vector<bot::Cell>& out) {
            for (int i=0;i<cells.size();++i) {
                Vector2i c=cells[i];
                out.emplace_back(c.x,c.y);
            }
        };
        for (int i=0;i<batch.size();++i) {
            Dictionary change=batch[i];
            bot::GeometryCache::Edit e{};
            e.value.id=int64_t(change["stable_id"]);
            copy(change["before"],e.before);
            copy(change["after"],e.after);
            if (!e.after.empty()) {
                Dictionary plan=change["plan"];
                e.value.rect=box(plan["footprint"]);
                e.value.height=plan.get("part_height",Vector3(plan["size"]).y);
                e.value.bottom=plan.get("bottom",0.);
            }
            edits.push_back(std::move(e));
        }
        return cache.edit(edits);
    }
    bool publish_cell(Vector2i cell,Array plans,int64_t limit) {
        std::vector<bot::Building> data;
        for (int i=0;i<plans.size();i++) {
            Dictionary b=plans[i];
            data.push_back({int64_t(b["stable_id"]),box(b["footprint"]),
                            double(b.get("part_height",Vector3(b["size"]).y)),double(b.get("bottom",0.))});
        }
        return cache.publish({cell.x,cell.y},data,limit<0 ? std::numeric_limits<size_t>::max() : size_t(limit));
    }
    bool release_cell(Vector2i cell,bool force) { return cache.release({cell.x,cell.y},force); }
    void protect(Array cells) {
        std::set<bot::Cell> keys;
        for (int i=0;i<cells.size();i++) { Vector2i c=cells[i]; keys.emplace(c.x,c.y); }
        cache.protect(keys);
    }
    void trim(int64_t high,int64_t low,int64_t bytes,bool adaptive,bool commit) {
        cache.trim(std::max<int64_t>(0,high),std::max<int64_t>(0,low),
                   std::max<int64_t>(0,bytes),adaptive,commit);
    }
    Array cached_cells() const {
        Array result;
        for (auto [x,z]:cache.keys()) result.append(Vector2i(x,z));
        return result;
    }
    Dictionary cache_stats() const {
        auto s=cache.stats();
        Dictionary d;
        d["cells"]=int64_t(s.cells); d["objects"]=int64_t(s.objects);
        d["bytes"]=int64_t(s.bytes); d["peak"]=int64_t(s.peak);
        d["hits"]=int64_t(s.hits); d["loads"]=int64_t(s.loads);
        d["evictions"]=int64_t(s.evictions); d["pinned"]=int64_t(s.pinned);
        return d;
    }
    Dictionary cache_objects() const {
        Dictionary result;
        for (auto& b:cache.buildings()) {
            Dictionary item;
            item["rect"]=Rect2(b.rect.lo.x,b.rect.lo.z,b.rect.hi.x-b.rect.lo.x,b.rect.hi.z-b.rect.lo.z);
            item["height"]=b.height;
            if (b.bottom!=0) item["bottom"]=b.bottom;
            item["refs"]=int64_t(cache.references(b.id));
            result[b.id]=item;
        }
        return result;
    }
    bool add_wall(int64_t id, Rect2 r, double bottom, double top) {
        auto guard=cache.write();
        if (!r.is_finite() || !r.has_area()) return false;
        try { world.wall(id,box(r),{bottom,top}); }
        catch (const std::invalid_argument&) { return false; }
        return true;
    }
    bool remove_wall(int64_t id) { auto guard=cache.write(); return world.remove_wall(id); }
    bool add_tile(Vector2i key, const PackedFloat64Array& data) {
        auto guard=cache.write();
        bot::Terrain::Tile h;
        if (data.size()!=int64_t(h.size())) return false;
        std::copy_n(data.ptr(),h.size(),h.begin());
        return terrain.tile(key.x,key.y,h);
    }
    Dictionary sample(Vector2 p) const {
        Dictionary result;
        auto guard=cache.read();
        auto h = terrain.sample({p.x,p.y});
        if (h) {
            result["height"] = h->y;
            result["slope"] = h->slope;
            result["tick"] = int64_t(fleet.time());
        result["stamina"] = controller.stamina;
        result["load"] = controller.load;
        result["height"] = player.ability.height;
        result["footstep"] = controller.footstep;
        result["depth"] = terrain.depth({{p.x,p.y},h->y});
        }
        return result;
    }
    void add_water(int64_t id, Rect2 r, double level) { auto guard=cache.write(); terrain.water(id,{box(r),level}); }
    bool add_ladder(int64_t id, Vector3 base, Vector3 exit) {
        auto guard=cache.write();
        return terrain.ladder(id,{point(base),point(exit)});
    }
    bool spawn(Vector3 feet, Dictionary config) {
        auto guard=cache.write();
        bot::Ability cfg;
        cfg.radius = config.get("radius",cfg.radius);
        cfg.height = config.get("height",cfg.height);
        cfg.gravity = config.get("gravity",cfg.gravity);
        cfg.jump = config.get("jump",cfg.jump);
        cfg.climb = config.get("climb",cfg.climb);
        cfg.vault = config.get("vault",cfg.vault);
        cfg.max_slope = config.get("max_slope",cfg.max_slope);
        cfg.step_height = config.get("step_height",cfg.step_height);
        if (!feet.is_finite() || !terrain.spawn(player,point(feet),cfg)) return false;
        controller = {};
        controller.standing = cfg.height;
        active = true;
        return true;
    }
    bool configure_robot(int64_t id,bool heavy) {
        auto guard=cache.write();
        return bot::Controller::configure(world,id,heavy);
    }
    bool robot_at(Vector3 p, double radius) const {
        if (!p.is_finite() || p.length_squared()>1e14 || !(radius>=0 && radius<=8)) return false;
        auto guard=cache.read();
        for (auto id:world.nearby({p.x,p.z},radius,0,{p.y,p.y+.8}))
            if (world.is_mobile(id)) return true;
        return false;
    }
    bool advance_world(Dictionary input) {
        auto guard=cache.write();
        Vector2 axis=input.get("move",Vector2());
        if (!active || !axis.is_finite()) return false;
        axis=axis.limit_length();
        world.use_islands = !bool(input.get("_global",false));
        world.use_incremental = !bool(input.get("_sequential",false));
        world.use_batch = !bool(input.get("_legacy_ccd",false));
        world.use_flat = !bool(input.get("_grid316",false));
        world.use_frontier = !bool(input.get("_ccd315",false));
        world.use_propagation = world.use_flat && !bool(input.get("_ccd317",false));
        world.use_constraints = world.use_propagation && !bool(input.get("_ccd318",false));
        world.audit_contacts = bool(input.get("_audit_contacts",false));
        world.trace = bool(input.get("_trace",false));
        world.profile = {};
        world.profile.enabled = bool(input.get("_profile",false));
        if (world.profile.enabled) world.profile.last = bot::StepProfile::Clock::now();
        Array rows=input.get("creatures",Array());
        // Physical participants are bounded separately from stable population IDs.
        if (rows.size()>256) return false;
        bot::Guests guests;
        constexpr bot::Id base=bot::Id{1}<<59;
        for (int i=0;i<rows.size();++i) {
            Dictionary row=rows[i];
            int64_t id=row.get("id",0);
            Vector2 origin=row.get("origin",Vector2());
            Vector3 end=row.get("feet",Vector3());
            Vector2 delta=Vector2(end.x,end.z)-origin;
            double mass=row.get("mass",50.), capacity=row.get("capacity",90.);
            if (id<1 || id>2147483647 || world.occupied(base+id) || guests.count(base+id) ||
                !origin.is_finite() || !end.is_finite() || end.length_squared()>1e14 ||
                delta.length_squared()>1 || !(mass>0 && mass<=1e6 && capacity>=0 && capacity<=1e6))
                return false;
            auto& g=guests[base+id];
            g.body.creature=true;
            // Keep sub-float motion across sustained contacts at large city coordinates.
            Vector2 residual=row.get("residual",Vector2());
            // At +/-32 km each float axis can round by 0.9765625 mm.
            if (!residual.is_finite() || std::abs(residual.x)>.001 || std::abs(residual.y)>.001) return false;
            g.body.pos={double(origin.x)+residual.x,double(origin.y)+residual.y};
            g.body.mass=mass;
            g.body.capacity=capacity;
            // Leave a millimetre of clearance after Godot rounds city coordinates.
            g.body.shape={{{},.401}};
            // Recover the millimetre-aligned tread height after the Vector3
            // float round trip (e.g. 0.48f would collide with its own support).
            const double mm=std::round(double(end.y)*1000.)/1000.;
            const double y=std::abs(mm-end.y)<1e-6 ? mm : double(end.y);
            g.body.vertical={y,y+.8};
            g.motion.delta={delta.x,delta.y};
        }
        if (!controller.advance(world,terrain,fleet,player,{{axis.x,axis.y},
            double(input.get("pack",0.)),double(input.get("climb",0.)),
            bool(input.get("jump",false)),bool(input.get("sprint",false)),
            bool(input.get("crouch",false)),bool(input.get("terminal",false)),
            bool(input.get("vault",false)),bool(input.get("shove",false))},
            guests.empty()?nullptr:&guests)) return false;
        for (int i=0;i<rows.size();++i) {
            Dictionary row=rows[i];
            auto p=guests.at(base+int64_t(row["id"])).body.pos;
            Vector2 result(p.x,p.z);
            row["resolved"]=result;
            row["residual"]=Vector2(p.x-result.x,p.z-result.y);
        }
        return true;
    }
    Dictionary step_profile() const {
        auto guard=cache.read();
        const auto& p=world.profile;
        Dictionary d;
        if (!p.enabled) return d;
        d["grouping"]=p.grouping;
        d["capped"]=p.capped;
        d["discarded"]=p.discarded;
        d["propagated"]=p.propagated;
        d["projections"]=p.projections;
        d["stopped"]=p.stopped;
        d["stopped_distance"]=p.stopped_distance;
        d["propagation"]=p.propagation;
        d["small_rescues"]=p.small_rescues;
        d["free_islands"]=p.free_islands;
        d["coupled"]=p.coupled;
        d["wall_projections"]=p.wall_projections;
        d["transfers"]=p.transfers;
        if (world.audit_contacts) {
            d["advanced"]=p.advanced;
            d["wall_penetration"]=p.wall_penetration;
            d["penetration"]=p.penetration;
            d["zero"]=p.zero;
            d["repeated"]=p.repeated;
            d["peak"]=p.peak;
            d["peak_a"]=p.peakA;
            d["peak_b"]=p.peakB;
            d["va"]=p.beforeA;
            d["vb"]=p.beforeB;
            d["va_after"]=p.afterA;
            d["vb_after"]=p.afterB;
        }
        d["islands"]=p.islands;
        d["singles"]=p.singles;
        d["largest"]=p.largest;
        d["visits"]=p.visits;
        d["controller"]=p.controller;
        d["vm"]=p.vm;
        d["sensors"]=p.sensors;
        d["drive"]=p.drive;
        d["grid"]=p.grid;
        d["search"]=p.search;
        d["search_batch"]=p.search_batch;
        d["batch_updates"]=p.batch_updates;
        d["tree_rebuilds"]=p.tree_rebuilds;
        d["reused_leaves"]=p.reused_leaves;
        d["uniform_pairs"]=p.uniform_pairs;
        d["vm_batch"]=p.vm_batch;
        d["vm_owner_wait"]=p.vm_owner_wait;
        d["vm_join"]=p.vm_join;
        d["vm_start_max"]=p.vm_start_max;
        d["vm_tail_mean"]=p.vm_tail_mean;
        d["vm_span_mean"]=p.vm_span_mean;
        d["search_bulk"]=p.search_bulk;
        d["search_local"]=p.search_local;
        d["search_scan"]=p.search_scan;
        d["neighbor_tests"]=p.neighbor_tests;
        d["body_tests"]=p.body_tests;
        d["wall_tests"]=p.wall_tests;
        d["response"]=p.response;
        d["index"]=p.index;
        d["tools"]=p.tools;
        d["passes"]=p.passes;
        d["contacts"]=p.contacts;
        d["incremental_islands"]=p.incremental_islands;
        d["local_updates"]=p.local_updates;
        d["time_advances"]=p.time_advances;
        return d;
    }
    Dictionary state() const {
        Dictionary result;
        auto guard=cache.read();
        if (!active) return result;
        const auto& f = player.feet;
        result["feet"] = Vector3(f.p.x,f.y,f.p.z);
        if (world.trace) {
            auto hits=world.hits;
            std::sort(hits.begin(),hits.end());
            PackedInt64Array pairs;
            for (auto [a,b]:hits) { pairs.append(a); pairs.append(b); }
            result["pairs"]=pairs;
            result["x"]=f.p.x;
            result["z"]=f.p.z;
        }
        result["support"] = player.support;
        result["mode"] = int(player.mode);
        result["velocity_y"] = player.velocity;
        result["tick"] = int64_t(fleet.time());
        result["stamina"] = controller.stamina;
        result["load"] = controller.load;
        result["height"] = player.ability.height;
        result["footstep"] = controller.footstep;
        result["depth"] = terrain.depth(f);
        return result;
    }
    bool tick(Vector2 velocity, double climb) {
        auto guard=cache.write();
        return active && velocity.is_finite() && terrain.tick(player,{velocity.x,velocity.y},climb);
    }
    bool jump() { auto guard=cache.write(); return active && terrain.jump(player); }
    bool vault(Vector2 dir) { auto guard=cache.write(); return active && terrain.vault(player,{dir.x,dir.y}); }
    bool attach(int64_t id) { auto guard=cache.write(); return active && terrain.attach(player,id); }
    void detach() { auto guard=cache.write(); if (player.mode==bot::Mode::Ladder) terrain.detach(player); }
    Dictionary cast_static_3d(Vector3 origin, Vector3 delta, double radius) const {
        Dictionary result;
        if (!origin.is_finite() || !delta.is_finite() || !std::isfinite(radius) ||
            radius<0 || radius>64 || origin.length_squared()>1e14 || delta.length_squared()>4096)
            return result;
        auto guard=cache.read();
        auto [id,t] = world.cast_static_3d(point(origin),point(delta),radius);
        result["id"]=id;
        result["time"]=t;
        return result;
    }
    Dictionary cast(Vector2 origin, Vector2 delta, double radius, int64_t exclude,
                    double bottom, double top) const {
        Dictionary result;
        auto guard=cache.read();
        auto h = world.cast({origin.x,origin.y},{delta.x,delta.y},radius,exclude,{bottom,top});
        if (h.id) {
            result["id"] = h.id;
            result["time"] = h.time;
            result["point"] = Vector2(h.point.x,h.point.z);
            result["normal"] = Vector2(h.normal.x,h.normal.z);
        }
        return result;
    }
    PackedInt64Array nearby(Vector2 point, double radius, int64_t exclude) const {
        PackedInt64Array result;
        auto guard=cache.read();
        for (auto id : world.nearby({point.x,point.y},radius,exclude)) result.append(id);
        return result;
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("program_positions"),&TerrainSpace::program_positions);
        ClassDB::bind_method(D_METHOD("prepare_cells","positions","side","size_m","include_player","player_pos"),&TerrainSpace::prepare_cells);
        ClassDB::bind_method(D_METHOD("configure_vm","workers","jit","fast"),&TerrainSpace::configure_vm,DEFVAL(true));
        ClassDB::bind_method(D_METHOD("vm_stats"),&TerrainSpace::vm_stats);
        ClassDB::bind_method(D_METHOD("step_profile"),&TerrainSpace::step_profile);
        ClassDB::bind_method(D_METHOD("advance_world","input"),&TerrainSpace::advance_world);
        ClassDB::bind_method(D_METHOD("configure_robot","id","heavy"),&TerrainSpace::configure_robot);
        ClassDB::bind_method(D_METHOD("yard_shapes"),&TerrainSpace::yard_shapes);
        ClassDB::bind_method(D_METHOD("robot_at","feet","radius"),&TerrainSpace::robot_at);
        ClassDB::bind_method(D_METHOD("snapshots"),&TerrainSpace::snapshots);
        ClassDB::bind_method(D_METHOD("sensor_noise","id","seed"),&TerrainSpace::sensor_noise);
        ClassDB::bind_method(D_METHOD("localization","id"),&TerrainSpace::localization);
        ClassDB::bind_method(D_METHOD("resource_frame","id"),&TerrainSpace::resource_frame);
        ClassDB::bind_method(D_METHOD("step_programs"),&TerrainSpace::step_programs);
        ClassDB::bind_method(D_METHOD("add_resource","id","rect","height","kind","kg","bottom"),&TerrainSpace::add_resource,DEFVAL(0.));
        ClassDB::bind_method(D_METHOD("radio","id","left","right"),&TerrainSpace::radio);
        ClassDB::bind_method(D_METHOD("load_yard","layout"),&TerrainSpace::load_yard);
        ClassDB::bind_method(D_METHOD("add_program","id","bytes","home","collecting","bottom","radius","step_height"),&TerrainSpace::add_program,DEFVAL(0.),DEFVAL(.8),DEFVAL(0.));
        ClassDB::bind_method(D_METHOD("cached_cells"),&TerrainSpace::cached_cells);
        ClassDB::bind_method(D_METHOD("cache_objects"),&TerrainSpace::cache_objects);
        ClassDB::bind_method(D_METHOD("cache_stats"),&TerrainSpace::cache_stats);
        ClassDB::bind_method(D_METHOD("trim","high","low","bytes","adaptive","commit"),&TerrainSpace::trim,DEFVAL(false),DEFVAL(false));
        ClassDB::bind_method(D_METHOD("ahead_cells","current","previous","side","size_m","limit","budget"),&TerrainSpace::ahead_cells);
        ClassDB::bind_method(D_METHOD("protect","cells"),&TerrainSpace::protect);
        ClassDB::bind_method(D_METHOD("release_cell","cell","force"),&TerrainSpace::release_cell);
        ClassDB::bind_method(D_METHOD("publish_cell","cell","plans","limit"),&TerrainSpace::publish_cell,DEFVAL(-1));
        ClassDB::bind_method(D_METHOD("touch","cell"),&TerrainSpace::touch);
        ClassDB::bind_method(D_METHOD("edit_cells","batch"),&TerrainSpace::edit_cells);
        ClassDB::bind_method(D_METHOD("add_wall","id","area","bottom","top"),&TerrainSpace::add_wall);
        ClassDB::bind_method(D_METHOD("remove_wall","id"),&TerrainSpace::remove_wall);
        ClassDB::bind_method(D_METHOD("add_tile","key","heights"),&TerrainSpace::add_tile);
        ClassDB::bind_method(D_METHOD("sample","point"),&TerrainSpace::sample);
        ClassDB::bind_method(D_METHOD("add_water","id","area","level"),&TerrainSpace::add_water);
        ClassDB::bind_method(D_METHOD("add_ladder","id","base","exit"),&TerrainSpace::add_ladder);
        ClassDB::bind_method(D_METHOD("spawn","feet","config"),&TerrainSpace::spawn,DEFVAL(Dictionary()));
        ClassDB::bind_method(D_METHOD("state"),&TerrainSpace::state);
        ClassDB::bind_method(D_METHOD("tick","velocity","climb"),&TerrainSpace::tick,DEFVAL(0.));
        ClassDB::bind_method(D_METHOD("jump"),&TerrainSpace::jump);
        ClassDB::bind_method(D_METHOD("vault","direction"),&TerrainSpace::vault);
        ClassDB::bind_method(D_METHOD("attach","id"),&TerrainSpace::attach);
        ClassDB::bind_method(D_METHOD("detach"),&TerrainSpace::detach);
        ClassDB::bind_method(D_METHOD("cast_static_3d","origin","delta","radius"),&TerrainSpace::cast_static_3d);
        ClassDB::bind_method(D_METHOD("cast","origin","delta","radius","exclude","bottom","top"),
                             &TerrainSpace::cast,DEFVAL(-1e9),DEFVAL(1e9));
        ClassDB::bind_method(D_METHOD("nearby","point","radius","exclude"),&TerrainSpace::nearby);
    }
};

void register_terrain_space() { GDREGISTER_CLASS(TerrainSpace); }

