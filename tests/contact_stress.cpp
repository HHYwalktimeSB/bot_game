#include "world.hpp"
#include <algorithm>
#include <cmath>
#include <iostream>
#include <stdexcept>

using namespace bot;

// Single-disc robots with different push capacities. Keep this fixture
// separate from the game's compound heavy chassis and VM measurements.
int main() {
    constexpr int width=32, rows=32, ticks=120;
    for (bool modern:{false,true}) {
        World w(true);
        w.use_constraints=modern;
        w.audit_contacts=true;
        for (int z=0;z<rows;++z) for (int x=0;x<width;++x) {
            Body b{{1.61*x,1.61*z}};
            b.mass=30;
            b.capacity=z%4==1 ? 60 : 0;
            w.add(z*width+x+1,b);
        }
        w.wall(2000,{{-2,-1},{52,-.81}});
        w.wall(2001,{{-2,rows*1.61-.8},{52,rows*1.61}});
        for (int z=4;z<rows;z+=4)
            w.wall(2100+z,{{-1,1.61*z-.808},{52,1.61*z-.802}});
        double worst=0,advance=0,loss=0;
        long long transfers=0,clips=0,stops=0,caps=0,contacts=0;
        for (int t=0;t<ticks;++t) {
            std::map<Id,Move> moves;
            for (int z=0;z<rows;++z) for (int x=0;x<width;++x) {
                const double speed=z%4==1 ? .032 : .013+.001*(x%5);
                moves[z*width+x+1]={{(x%3-1)*.001,(z%4<2 ? -1 : 1)*speed}};
            }
            auto& p=w.profile;
            p={};
            p.enabled=true;
            p.last=StepProfile::Clock::now();
            w.step(std::move(moves));
            worst=std::max({worst,p.wall_penetration,p.penetration});
            transfers+=p.transfers;
            clips+=p.wall_projections;
            stops+=p.stopped;
            caps+=p.capped;
            contacts+=p.contacts;
            advance+=p.advanced;
            loss+=p.discarded+p.stopped_distance;
        }
        std::cout<<"modern="<<modern<<" contacts="<<contacts<<" pushes="<<transfers
                 <<" wall_projections="<<clips<<" stops="<<stops<<" caps="<<caps
                 <<" advanced="<<advance<<" loss="<<loss<<" overlap="<<worst<<std::endl;
        if (modern && (!transfers || !clips || caps || worst>1e-7 || !std::isfinite(advance)))
            return 1;
    }
}
