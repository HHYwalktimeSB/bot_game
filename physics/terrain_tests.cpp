#include "terrain.hpp"
#include <cmath>
#include <iostream>
#include <stdexcept>
using namespace bot;
void check(bool value, const char* title) {
    if (!value) throw std::runtime_error(title);
}
bool near(double a,double b) { return std::abs(a-b)<1e-6; }
void bridge() {
    World w;
    Terrain t(w);
    Walker a;
    w.wall(10,{{-2,-2},{2,2}},{2.2,2.5});
    check(t.spawn(a,{{},0}) && t.jump(a) && !t.jump(a),"jump");
    double high = 0;
    for (int i=0;i<90;i++) {
        t.tick(a);
        high = std::max(high,a.feet.y);
    }
    check(near(high,.45) && a.support==-1,"head clearance");
    check(t.spawn(a,{{-4,0},0}),"start");
    for (int i=0;i<160;i++) t.tick(a,{3,0});
    check(near(a.feet.p.x,4) && a.support==-1,"underpass");
    check(t.spawn(a,{{},5}),"fall");
    for (int i=0;i<60;i++) t.tick(a);
    check(a.support==10 && near(a.feet.y,2.5),"bridge landing");
    for (int i=0;i<50;i++) t.tick(a,{3,0});
    check(a.mode==Mode::Air && a.feet.y<2.5,"edge");
    for (int i=0;i<60;i++) t.tick(a);
    check(a.support==-1,"ground after drop");
    check(t.spawn(a,{{},.2}),"below bridge");
    t.tick(a);
    check(a.feet.y<.2,"no snap");
    Body low{{-4,0}}, upper{{0,0}};
    upper.vertical = {2.5,3.5};
    w.add(1,low); w.add(2,upper);
    w.step({{1,{{8,0}}}});
    check(near(w.body(1).pos.x,4),"separate levels");
    w.step({{2,{{1,0}}}});
    check(near(w.body(2).pos.x,1),"drive on bridge");
    check(!w.cast({-5,0},{10,0},.1,0,{1.1,2.1}).id &&
          w.cast({-5,0},{10,0},.1,0,{2.1,2.4}).id==10,"drone clearance");
}
void actions() {
    World w;
    Terrain t(w);
    Walker a;
    w.wall(2,{{.5,-1},{1,1}},{0,1});
    check(t.spawn(a,{{},0}),"spawn");
    w.wall(3,{{1.2,-1},{2,1}},{0,.25});
    check(!t.vault(a,{1,0}),"blocked landing");
    w.remove_wall(3);
    w.wall(3,{{-.5,-1},{1,1}},{2.1,3});
    check(!t.vault(a,{1,0}),"blocked overhead");
    w.remove_wall(3);
    check(t.vault(a,{1,0}),"vault");
    for (int i=0;i<70;i++) t.tick(a);
    check(a.support==-1 && a.feet.p.x>1.32,"land beyond");
    check(t.spawn(a,{{},0}) && t.vault(a,{1,0}),"second vault");
    for (int i=0;i<18;i++) t.tick(a);
    w.wall(4,{{1.2,-1},{2,1}},{0,3});
    for (int i=0;i<60;i++) t.tick(a);
    check(a.feet.p.x<=.88 && a.mode==Mode::Ground,"interrupted");
    w.remove_wall(4);
    check(t.ladder(7,{{{},0},{{.75,0},1}}),"ladder");
    check(t.spawn(a,{{},0}) && t.attach(a,7),"attach");
    w.wall(5,{{.5,-1},{2,1}},{2,4});
    for (int i=0;i<40;i++) t.tick(a,{},1);
    check(a.mode==Mode::Ladder && a.feet.p.x==0,"blocked exit");
    t.detach(a);
    for (int i=0;i<40;i++) t.tick(a);
    check(a.support==-1 && t.attach(a,7),"detach and fall");
    w.remove_wall(5);
    for (int i=0;i<40;i++) t.tick(a,{},1);
    check(a.support==2 && a.feet.y==1,"ladder exit");
    check(t.attach(a,7),"top entry");
    for (int i=0;i<40;i++) t.tick(a,{},-1);
    check(a.support==-1 && near(a.feet.y,0),"ladder descent");
    Ability creature;
    creature.jump=creature.climb=creature.vault=0;
    check(t.spawn(a,{{},0},creature) && !t.jump(a) && !t.vault(a,{1,0}) && !t.attach(a,7),"capability");
}
void heights() {
    World w;
    Terrain t(w);
    Terrain::Tile h{};
    for (int i=0;i<289;i++) h[i]=(i%17-16)*.5;
    check(t.tile(-1,0,h),"negative");
    Walker a;
    check(t.spawn(a,{{-.125,1},-.015625}),"seam spawn");
    check(!t.tick(a,{12,0}) && a.feet.p.x==-.125,"missing data");
    check(!t.tile(0,0,h),"seam mismatch");
    for (auto& y:h) y+=8;
    check(t.tile(0,0,h) && t.tick(a,{12,0}),"seam retry");
    check(near(a.feet.y,.075/8) && near(t.sample(a.feet.p)->slope,.125),"height");
    Terrain steep(w,{-32,-32});
    for (int i=0;i<289;i++) h[i]=(i%17)*8;
    check(steep.tile(0,0,h),"steep terrain");
    Walker climber;
    check(steep.spawn(climber,{{0,0},64}),"offset height");
    steep.tick(climber,{6,0});
    check(near(climber.feet.p.x,0),"slope limit");
    t.water(1,{{{-5,0},{5,3}},1});
    check(near(t.depth(a.feet),1-a.feet.y) && t.depth({{0,1},2})==0,"river");
}
void steps() {
    World w;
    Terrain t(w);
    Walker a;
    w.wall(1,{{1,-1},{2,1}},{0,.16});
    w.wall(2,{{2,-1},{3,1}},{0,.36});
    auto walk = [&](Ability cfg, bool joint = false) {
        check(t.spawn(a,{{},0},cfg),"step spawn");
        a.joint = joint;
        for (int i=0;i<60;++i) check(t.tick(a,{3,0}),"step tick");
    };
    Ability cfg;
    walk(cfg);
    check(a.feet.p.x<.69 && a.support==-1,"stepping opt-in");
    cfg.step_height=.18;
    walk(cfg);
    check(a.support==1 && near(a.feet.y,.16) && a.feet.p.x<1.69,"step height limit");
    walk(cfg,true);
    check(a.support==1 && near(a.feet.y,.16) && a.feet.p.x<1.69,"joint step height limit");
    w.wall(3,{{0,-1},{1.5,1}},{1.85,2});
    walk(cfg);
    check(a.feet.p.x<.69 && a.support==-1,"step headroom");
    walk(cfg,true);
    check(a.feet.p.x<.69 && a.support==-1,"joint step headroom");
}
int main() {
    bridge(); actions(); heights(); steps();
    std::cout << "Terrain and player checks passed\n";
}

