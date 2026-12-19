#include "world.hpp"
#include "motion.hpp"
#include <chrono>
#include <cmath>
#include <iostream>
#include <random>
#include <stdexcept>

using namespace bot;
void check(bool ok, const char* msg) {
    if (!ok) throw std::runtime_error(msg);
}
bool near(double a, double b) { return std::abs(a-b) < 1e-7; }
Body car(double x, double z = 0) {
    return {{x,z},0,1,2,{{{},.5}}};
}
void camera_casts() {
    World w;
    w.wall(8,{{2,0},{2.01,1}},{1,3});
    auto cast = [&](Point p,Point d,double r) { return w.cast_static_3d(p,d,r); };
    check(near(cast({{0,.5},2},{{4,0},0},0).second,.5),"thin wall ray");
    check(near(cast({{0,.5},2},{{4,0},0},.2).second,.45),"camera sphere");
    check(!cast({{0,-.15},.85},{{4,0},0},.2).first,"rounded corner clearance");
    check(near(cast({{0,-.12},2},{{4,0},0},.2).second,.46),"edge grazing");
    check(near(cast({{2,.5},0},{{0,0},4},.2).second,.2),"vertical cast");
    check(!cast({{0,.5},0},{{4,0},1},.2).first,"slanted underpass");
    check(cast({{2,.5},2},{},.2).second==0,"inside wall");
    w.wall(3,{{1,0},{1.1,1}},{1,3});
    check(cast({{0,.5},2},{{4,0},0},.2).first==3,"closest wall");
}
void geometry() {
    World w;
    w.wall(9,{{64,-8},{64.001,8}});
    w.add(1,car(0));
    auto h = w.cast({0,0},{100,0},0,1);
    check(h.id == 9 && near(h.time,.64) && h.normal.x == -1,"seam ray");
    check(w.cast({0,0},{100,0}).time == 0,"inside");
    w.step({{1,{{100,4}}}});
    check(near(w.body(1).pos.x,63.5) && near(w.body(1).pos.z,4),"thin wall slide");
    check(w.nearby({64,4},1) == std::vector<Id>{1,9},"dedup");
    World corner;
    corner.wall(2,{{1,1},{3,3}});
    corner.add(1,car(0));
    corner.step({{1,{{2,2}}}});
    check(near(corner.body(1).pos.x,1-.5/std::sqrt(2.)),"rounded corner");
    World inside;
    inside.wall(3,{{0,-1},{1,1}});
    inside.add(1,car(-.3));
    inside.step({{1,{{1,0}}}});
    check(near(inside.body(1).pos.x,-.3),"overlap inward");
    inside.step({{1,{{-1,0}}}});
    check(near(inside.body(1).pos.x,-1.3),"overlap escape");
    World head;
    head.add(2,car(70)); head.add(1,car(58));
    head.step({{1,{{24,0}}},{2,{{-24,0}}}});
    check(near(head.body(1).pos.x,63.5) && near(head.body(2).pos.x,64.5),"head on");
    World spin;
    auto truck = car(0);
    truck.shape = {{{2,0},.2},{{-2,0},.2}};
    spin.add(1,truck);
    spin.wall(2,{{-.1,-2.1},{.1,-1.9}});
    spin.step({{1,{{},3.14159265}}});
    check(spin.body(1).yaw > 1.3 && spin.body(1).yaw < 1.5,"turn sweep");
    check(spin.nearby({0,0},3,2).size() == 1,"compound query");
    for (double gap : {.9,1.1}) {
        World door;
        door.add(1,car(0));
        door.wall(2,{{2,gap/2},{3,5}});
        door.wall(3,{{2,-5},{3,-gap/2}});
        door.step({{1,{{5,0}}}});
        check((door.body(1).pos.x > 4) == (gap > 1),"door");
    }
}
void compare_step(World&,World&,const std::map<Id,Move>&,int);
void workspace_reuse() {
    World w(true);
    w.trace=true;
    for (int i=0;i<96;++i)
        w.add(i+1,car(-8+i%8,-4+i/8+(i>=48 ? 10000 : 0)));
    auto ref=w;
    ref.use_flat=false;
    std::mt19937 rng(317);
    for (int tick=0;tick<24;++tick) {
        w.use_flat=tick%5!=3;
        if (tick==6) for (World* a:{&w,&ref}) a->add(97,car(-12,-4));
        std::map<Id,Move> moves;
        for (int i=1;i<=96;++i)
            moves[i]={{(int(rng()%7)-3)*.02,(int(rng()%7)-3)*.02}};
        auto a=w.cast({-16,-4},{20,0}), b=ref.cast({-16,-4},{20,0});
        check(a.id==b.id && a.time==b.time,"cast after index switch");
        check(w.nearby({-6,-3},8)==ref.nearby({-6,-3},8),"flat index neighbors");
        compare_step(w,ref,moves,tick>=6 ? 97 : 96);
    }
    // Gaps in the motor map include a stationary passenger platform.
    Passenger a,b;
    a.platform=2;
    a.body=car(12);
    b=a;
    Motion m,n;
    m.command(60,55);
    n.command(60,55);
    w.use_flat=true;
    for (int i=0;i<10;++i) {
        w.drive({{94,&m}},{},&a);
        ref.drive({{94,&n}},{},&b);
        check(w.hits==ref.hits && a.body.pos.x==b.body.pos.x && a.body.pos.z==b.body.pos.z &&
              m.state().x==n.state().x && m.state().z==n.state().z,"sparse motors");
    }
}
void drive_pair() {
    World world;
    auto front = car(0,-4);
    front.yaw = 3.141592653589793;
    world.add(1,car(0));
    world.add(2,front);
    Motion first, second;
    first.command(72,72);
    second.command(72,72);
    for (int i = 0; i < 240; ++i) world.drive({{1,&first},{2,&second}});
    check(first.state().tick == 240 && second.state().tick == 240,"synchronized ticks");
    check(near(first.state().z,-1.5) && near(second.state().z,-2.5),"motor collision");
    world.drive({{1,&first},{2,&second}},{1});
    check(first.state().left == 0 && second.state().left > 0,"selective debug stop");

    World gates;
    gates.wall(1,{{-65,-65},{-63,-63}});
    gates.wall(2,{{-65,-65},{-63,-63}});
    check(gates.cast({0,0},{-128,-128}).id == 1,"equal time");
    check(gates.remove_wall(1) && gates.cast({0,0},{-128,-128}).id == 2,"remove first");
    check(gates.remove_wall(2) && gates.nearby({-64,-64},5).empty(),"remove across cells");

    World blocked(true);
    blocked.add(1,car(0));
    blocked.add(2,car(1));
    blocked.wall(3,{{1.5,-1},{2,1}});
    blocked.step({{1,{{3,0}}}});
    check(near(blocked.body(1).pos.x,0) && near(blocked.body(2).pos.x,1),"flush against wall");
}

void push(bool enabled, bool reverse) {
    for (int mode = 0; mode < 5; ++mode) {
        World w(enabled);
        auto b = car(1);
        if (mode == 1) b.mass = 3;
        b.shape.push_back({{},.5});
        if (reverse) w.add(2,b);
        w.add(1,car(0));
        if (!reverse) w.add(2,b);
        if (mode == 2) w.wall(4,{{2,-1},{3,1}});
        if (mode >= 3) w.add(3,car(2));
        std::map<Id,Move> moves{{1,{{2,0}}}};
        if (mode == 4) moves[3] = {{-2,0}};
        w.step(moves);
        const double travel = !enabled ? 0 : mode == 0 ? 2 : mode == 2 ? .5 : 0;
        check(near(w.body(1).pos.x,travel) && near(w.body(2).pos.x,1+travel),"push distance");
        if (mode >= 3) check(near(w.body(3).pos.x,2),"chain");
    }
}
void island_candidates() {
    for (bool enabled:{false,true}) {
        World w(enabled);
        w.profile.enabled=true;
        w.profile.last=StepProfile::Clock::now();
        w.add(1,car(0));
        w.add(2,car(1.1));
        w.add(3,car(100));
        w.step({{3,{{10,0}}}});
        check(w.profile.singles==3,"distant driver must not join stationary cars");
    }
    // The stationary target crosses a grid seam and reaches a blocker outside
    // its original cells. An unrelated eccentric rotor forces multiple slices.
    for (bool wall:{false,true}) for (Id driver:{1,2}) {
        World w(true);
        w.trace=true;
        w.add(driver,car(0));
        w.add(3-driver,car(1));
        if (wall) w.wall(3,{{5,-1},{6,1}});
        else w.add(3,car(5.5));
        auto rotor=car(0,20);
        rotor.shape.front().offset={1,0};
        w.add(4,rotor);
        auto reference=w;
        reference.use_islands=false;
        std::map<Id,Move> moves{{driver,{{5,0}}},{4,{{},.04}}};
        w.step(moves);
        reference.step(moves);
        check(!w.hits.empty() && w.hits==reference.hits,"pushed blocker contact order");
        check(near(w.body(3-driver).pos.x,4.5) &&
              near(w.body(driver).pos.x,reference.body(driver).pos.x),"pushed blocker position");
    }
}
void mixed_circle_paths() {
    // Run both pair orientations with sparse IDs and a separate, smaller island.
    // The single eccentric circle must follow the same rotation path as a compound.
    constexpr Id high = (Id{1} << 40) + 7;
    for (bool reverse:{false,true}) for (bool compound:{false,true}) {
        const Id disk=reverse ? high : 11;
        const Id rotor=reverse ? 11 : high;
        World w;
        w.trace=true;
        w.add(2,car(-20));
        w.add(disk,car(1000000.125));
        auto b=car(1000002.125);
        b.shape.front().offset={-.5,0};
        if (compound) b.shape.push_back({{.5,0},.4});
        w.add(rotor,b);
        auto reference=w;
        reference.use_islands=false;
        const std::map<Id,Move> moves{
            {disk,{{1.25,0},.35}}, {rotor,{{-.25,0},.04}}, {2,{{0,.5},.75}}
        };
        w.step(moves);
        reference.step(moves);
        check(!w.hits.empty() && w.hits==reference.hits,"mixed circle contact order");
        for (Id id:{Id{2},disk,rotor}) {
            const auto& a=w.body(id);
            const auto& r=reference.body(id);
            check(a.pos.x==r.pos.x && a.pos.z==r.pos.z && a.yaw==r.yaw,"mixed circle pose");
        }
    }
}
// Unlike the sorted Godot traces, this also checks the exact order of ties.
void compare_step(World& fast, World& reference, const std::map<Id,Move>& moves, int count) {
    fast.profile={};
    fast.profile.enabled=true;
    fast.profile.last=StepProfile::Clock::now();
    fast.step(moves);
    reference.step(moves);
    if (fast.hits!=reference.hits)
        std::cerr<<"n="<<count<<" hits "<<fast.hits.size()<<" vs "<<reference.hits.size()
                 <<" propagated="<<fast.profile.propagated<<"\n";
    check(fast.hits==reference.hits,"incremental CCD event order");
    for (Id id=1;id<=count;++id) {
        const auto& a=fast.body(id);
        const auto& b=reference.body(id);
        check(a.pos.x==b.pos.x && a.pos.z==b.pos.z && a.yaw==b.yaw,
              "incremental CCD pose");
    }
}

void split_jam() {
    World w;
    w.add(1,car(0));
    for (int i:{2,3}) w.add(i,car((i==2 ? -1. : 1.)*.99999949,.001));
    for (int i=4;i<=256;++i) w.add(i,car(i*4.,100));
    auto old=w;
    old.use_constraints=false;
    w.profile.enabled=old.profile.enabled=true;
    const std::map<Id,Move> moves={{1,{{0,.01}}}};
    old.step(moves);
    w.step(moves);
    check(old.profile.capped && !w.profile.capped && w.profile.small_rescues==1,
          "detached three-body jam");
}
void projected_contacts() {
    // Different TOIs for independent opposing pairs in one connected island.
    // The last body must finish its unblocked tangential motion.
    World w;
    w.trace=w.audit_contacts=true;
    std::map<Id,Move> moves;
    for (int i=0;i<321;++i) {
        w.add(i+1,car(i*1.01));
        moves[i+1]={{(i%2 ? -1. : 1.)*(.03+i*.00001),0}};
    }
    moves[321]={{0,.04}};
    auto old=w, replay=w;
    old.use_propagation=false;
    compare_step(w,replay,moves,321);
    old.step(moves);
    check(w.profile.propagated && w.profile.projections && !w.profile.capped &&
          w.profile.penetration<1e-9,"projected contact separation");
    check(near(w.body(321).pos.z,.04),"unblocked motion survives propagation");
    for (Id i=1;i<=321;++i)
        check(near(w.body(i).pos.x,old.body(i).pos.x),"head-on displacement");
    // M3.18 keeps its original wall fallback.
    World blocked;
    for (int i=0;i<321;++i) blocked.add(i+1,car(i*1.01));
    blocked.wall(500,{{-.51,-1},{-.5,1}});
    blocked.use_constraints=false;
    auto reference=blocked;
    reference.use_propagation=false;
    compare_step(blocked,reference,moves,321);
    check(!blocked.profile.propagated,"wall fallback");

    // Late push into a thin wall after the heterogeneous queue takes over.
    // Leave a 1 cm gap for the passive disc. The driver's tangent is free.
    for (bool reverse:{false,true}) {
        World line(true);
        line.trace=line.audit_contacts=true;
        auto commands=moves;
        for (int i=0;i<320;++i) {
            auto body=car(i*1.01);
            body.capacity=0;
            line.add(i+1,body);
        }
        const int driver=reverse ? 322 : 321, passive=643-driver;
        line.add(driver,car(323.2));
        line.add(passive,car(324.22));
        line.wall(600,{{324.73,-1},{324.74,1}});
        commands[driver]={{.04,.02}};
        commands[passive]={};
        auto replay=line;
        compare_step(line,replay,commands,322);
        check(line.profile.transfers==1 && line.profile.wall_projections &&
              !line.profile.capped && !line.profile.stopped,"mixed constraint propagation");
        check(line.profile.penetration<1e-8 && line.profile.wall_penetration<1e-8 &&
              near(line.body(passive).pos.x,324.23) && line.body(driver).pos.z>.019,
              "passive wall clearance and driver tangent");
    }
}
void incremental_contacts() {
    // Sparse random motion in one crowded island exercises noncontiguous
    // batches, new push targets, and repeated positive TOIs in a single step.
    for (bool push:{false,true}) {
        World w(push);
        w.trace=true;
        for (int i=0;i<143;++i)
            w.add(i+1,car(1000000.+i%13,i/13));
        w.wall(500,{{999999.,-1},{999999.5,12}});
        auto ref=w;
        ref.use_incremental=false;
        std::mt19937 rng(314);
        int batches=0;
        for (int tick=0;tick<40;++tick) {
            std::map<Id,Move> moves;
            for (int i=1;i<=143;++i) if (rng()%5==0)
                moves[i]={{(int(rng()%21)-10)*.01,(int(rng()%21)-10)*.01}};
            compare_step(w,ref,moves,143);
            batches+=w.profile.batch_updates;
        }
        check(batches>0,"scattered batches");
    }
    // After the first positive wall TOI the active front covers a fraction
    // of a non-power-of-two island. Zero-time contacts then propagate.
    for (int moving:{4,8,9,24,48,49,65}) for (bool reverse:{false,true}) {
        World w;
        w.trace=true;
        std::map<Id,Move> moves;
        for (int i=0;i<65;++i) {
            Id id=reverse ? 65-i : i+1;
            w.add(id,car(i));
            if (i<moving) moves[id]={{-.125,0}};
        }
        w.wall(100,{{-1,-1},{-.5625,1}});
        auto ref=w,legacy=w,fast=w;
        w.use_frontier=false;
        ref.use_incremental=false;
        legacy.use_batch=false;
        auto ref2=ref,ref3=ref;
        compare_step(fast,ref3,moves,65);
        compare_step(w,ref,moves,65);
        compare_step(legacy,ref2,moves,65);
        check(!legacy.profile.batch_updates,"legacy tree");
        const int affected=moving+(reverse && moving<65);
        check(w.profile.tree_rebuilds==(affected>=49 ? 2 : 1),"dense rebuild threshold");
        check(w.profile.batch_updates==int(affected>8 && affected<49),"batch threshold");
        check(w.profile.local_updates && w.hits.size()==size_t(moving),"front propagation");
    }
    // Different speeds keep the whole moving front live. The 65-leaf
    // sparse island rebuilds at 5/8 coverage, preserving clean leaves.
    for (int moving:{8,9,40,41,60}) {
        World w;
        w.trace=true;
        std::map<Id,Move> moves;
        for (int i=0;i<65;++i) {
            w.add(i+1,car(i));
            if (i<moving) moves[i+1]={{-.125+i*.0001,0}};
        }
        w.wall(100,{{-1,-1},{-.5625,1}});
        auto ref=w;
        ref.use_incremental=false;
        compare_step(w,ref,moves,65);
        check((w.profile.tree_rebuilds>1)==(moving>=41),"adaptive coverage threshold");
        check(w.profile.reused_leaves>=65-moving,"retain stationary leaves");
    }
    // Many equal deltas split into different trajectories at a wall or a
    // push. Include stationary targets and turns across successive slices.
    for (bool push:{false,true}) {
        World w(push);
        w.trace=true;
        for (int i=0;i<144;++i)
            w.add(i+1,car(-8123.1+(i%12)*1.005,7000.3+(i/12)*1.005));
        w.wall(150,{{-8124.,6999.},{-8123.65,7013.}});
        auto ref=w;
        ref.use_incremental=false;
        std::mt19937 rng(316);
        int skips=0;
        for (int tick=0;tick<24;++tick) {
            std::map<Id,Move> moves;
            for (int i=1;i<=144;++i) {
                const Vec common={tick%3==2 ? .10 : -.10,.025};
                if (rng()%5) moves[i]={common,.003};
                else if (rng()%2) moves[i]={{.07,-.09},-.001};
            }
            compare_step(w,ref,moves,144);
            skips+=w.profile.uniform_pairs;
        }
        check(skips>0,"co-moving group splits");
    }
    // Crossing the rounding guard must invalidate previously uniform leaves.
    for (double origin:{0.,16383.95,1.e7}) {
        World w;
        w.trace=true;
        std::map<Id,Move> moves;
        for (int i=0;i<129;++i) {
            w.add(i+1,car(origin+i-128));
            moves[i+1]={{.25,0},.01};
        }
        w.wall(150,{{origin+.625,-1},{origin+1.,1}});
        auto ref=w;
        ref.use_incremental=false;
        compare_step(w,ref,moves,129);
        check(w.hits.size()==129,"uniform wall propagation");
        if (!origin) check(w.profile.uniform_pairs>=128,"uniform chord reuse");
        if (origin>1.e6) check(w.profile.tree_rebuilds>=2,"large coordinate fallback");
    }
    // A non-power-of-two island with two opposing streams. The first collision
    // changes a higher-ID neighbor and creates a chain of previously absent hits.
    for (bool reverse:{false,true}) for (bool compound:{false,true}) {
        World w;
        w.trace=true;
        std::map<Id,Move> moves;
        for (int i=0;i<65;++i) {
            const Id id=reverse ? 65-i : i+1;
            auto b=car(i);
            if (compound && i==10) b.shape.push_back({{0,.1},.2});
            w.add(id,b);
            moves[id]={{i<32 ? .125 : -.125,0},.02};
        }
        auto ref=w;
        ref.use_incremental=false;
        compare_step(w,ref,moves,65);
        check(w.hits.size()==64,"opposing streams");
        if (compound) check(!w.profile.incremental_islands,"compound fallback");
        else check(w.profile.incremental_islands==1 && w.profile.local_updates==64 &&
                   w.profile.visits<65*5,"simultaneous contacts must stay local");
    }
    // A sparse moving front reaches a push target after positive travel.
    // A remote rotor forces multiple slices and the target is blocked by a wall.
    for (bool reverse:{false,true}) {
        World w(true);
        w.trace=true;
        for (int i=0;i<65;++i)
            w.add(reverse ? 65-i : i+1,i==0 ? car(-.0625) : car(1,i-1));
        w.wall(100,{{1.5,-.4},{1.75,.4}});
        auto rotor=car(-20,20);
        rotor.shape.front().offset={1,0};
        w.add(66,rotor);
        auto ref=w;
        ref.use_incremental=false;
        const Id driver=reverse ? 65 : 1;
        compare_step(w,ref,{{driver,{{1,0}}},{66,{{},.025}}},66);
        check(w.profile.incremental_islands && w.profile.time_advances &&
              w.profile.local_updates && w.hits.size()>=2,"positive TOI and push");
    }
    // Multiple independent islands share the working buffers. Include wall hits,
    // simultaneous contacts, turns and a different motion field every tick.
    for (bool push:{false,true}) {
        World w(push);
        w.trace=true;
        for (int i=0;i<128;++i)
            w.add(i+1,car(1000000.+(i%8),i/8+(i>=64 ? 10 : 0)));
        w.wall(130,{{999999.,-1},{999999.5,30}});
        w.wall(131,{{1000007.5,-1},{1000008.,30}});
        auto ref=w;
        ref.use_incremental=false;
        std::mt19937 rng(39);
        auto component=[&] { return (int(rng()%17)-8)*.0125; };
        int updates=0;
        for (int tick=0;tick<60;++tick) {
            std::map<Id,Move> moves;
            for (int i=1;i<=128;++i)
                moves[i]={{component(),component()},component()};
            compare_step(w,ref,moves,128);
            updates+=w.profile.local_updates;
            if (!tick) check(w.profile.incremental_islands==2,"two incremental islands");
        }
        check(updates>0,"mixed local and full searches");
    }
}
int main() try {
    split_jam();
    projected_contacts();
    incremental_contacts();
    workspace_reuse();
    mixed_circle_paths();
    island_candidates();
    camera_casts();
    geometry();
    drive_pair();
    for (bool enabled : {false,true}) {
        push(enabled,false);
        push(enabled,true);
        World dense(enabled);
        std::map<Id,Move> moves;
        for (int i = 0; i < 32; ++i) {
            dense.add(i+1,car(i%4,i/4));
            if (i%4 == 0) moves[i+1] = {{.01,0}};
        }
        auto start = std::chrono::steady_clock::now();
        for (int i = 0; i < 100; ++i) dense.step(moves);
        auto elapsed = std::chrono::steady_clock::now()-start;
        std::cout << "push=" << enabled << " 32 bodies, 100 steps: "
                  << std::chrono::duration<double,std::milli>(elapsed).count() << " ms\n";
    }
} catch (const std::exception& e) {
    std::cerr << e.what() << '\n';
    return 1;
}
