#include "cache.hpp"
#include "layout.hpp"
#include <chrono>
#include <future>
#include <iostream>
#include <stdexcept>
using namespace bot;
using namespace std::chrono_literals;
void check(bool value) { if(!value) throw std::runtime_error("geometry check failed"); }
int main() {
    {
        World w;
        GeometryCache c(w);
        Building a{30,{{-1,-1},{1,1}},2}, b{31,{{6,-1},{8,1}},2};
        check(c.publish({0,0},{a,b}) && c.publish({1,0},{a,b}));
        const auto initial=c.stats();
        Building moved{30,{{2,-1},{4,1}},5};
        check(!c.edit({{moved,{{0,0}},{{0,0}}}}));
        check(c.references(30)==2 && w.cast({0,0},{0,0}).id==30);
        check(c.edit({{moved,{{0,0},{1,0}},{{1,0},{2,0}}}}));
        check(!w.cast({0,0},{0,0}).id && w.cast({3,0},{0,0},0,0,{3,4}).id==30);
        check(c.references(30)==1 && c.references(31)==2 && initial.loads==c.stats().loads);
        check(c.edit({{a,{{1,0},{2,0}},{{0,0},{1,0}}}}));
        check(c.stats().bytes==initial.bytes && c.references(30)==2);
        check(c.missing({{{2,0},{3,0}}},1,65536)==std::vector<Cell>{{3,0}});
        for (int i=0;i<32;++i) c.trim(8,4,65536,true,true);
        check(c.missing({{{2,0},{3,0}}},1,65536)==std::vector<Cell>{{2,0}});
        check(c.edit({{a,{{0,0},{1,0}},{}},{b,{{0,0},{1,0}},{}}}));
        check(!c.references(30) && !c.references(31) && c.stats().cells==2);
        c.trim(0,0,0);
        check(c.stats().bytes==0);
    }
    {
        World w;
        GeometryCache c(w);
        c.prepare({{{0,0},{2,0}}});
        for (int i=0;i<3;++i) check(c.publish({i,0},{}));
        const auto bytes=c.stats().bytes;
        c.trim(1,0,bytes,true,true);
        check(c.stats().cells==3);
        // An uncommitted replacement plan cannot displace the working set.
        c.prepare({{{3,0},{4,0}}});
        check(c.publish({3,0},{}));
        c.trim(1,0,65536,true);
        check(c.keys()==std::vector<Cell>{{0,0},{1,0},{2,0}});
        check(!c.publish({4,0},{{7,{{0,0},{2,2}},3}},bytes+bytes/3));
        check(c.stats().bytes==bytes && !c.references(7) && !w.cast({-1,1},{4,0}).id);
        check(c.missing({{{2,0},{4,0}}},1,65536)==std::vector<Cell>{{3,0}});
        c.trim(1,0,bytes/3,true);
        check(c.stats().bytes<=bytes/3);
        check(c.publish({3,0},{}) && c.publish({4,0},{}));
        c.trim(1,0,bytes,true,true);
        check(c.keys()==std::vector<Cell>{{3,0},{4,0}});
        check(c.release({3,0},true));
        check(!c.prepare({{{3,0},{4,0}}}).cold_path.empty());
    }
    {
        World isolated;
        GeometryCache c(isolated);
        std::vector<CellRange> ranges{{{0,0},{1,0}},{{0,0},{0,0}}};
        auto batch=c.prepare(ranges);
        check(!batch.reused && batch.requests==3 && batch.unique==2);
        check(batch.cold_path==std::vector<Cell>{{1,0},{0,0}});
        check(c.publish({0,0},{}) && c.publish({1,0},{}));
        auto warm=c.prepare(ranges);
        check(warm.reused && warm.cold_path.empty());
        c.trim(1,1,65536);
        check(c.keys()==std::vector<Cell>{{0,0}});
        auto retry=c.prepare(ranges);
        check(retry.reused && retry.cold_path==batch.cold_path);
        check(!c.prepare({}).reused);
    }
    Layout layout;
    check(layout.generate(42));
    check(layout.cities.size()==layout.roads.size()+1 && layout.starter>=0);
    Road road{{-50,0},{50,0},10};
    check(road.touches({{5,4},{6,8}}) && !road.touches({{5,6},{6,8}}));
    World world;
    GeometryCache cache(world);
    Building b{1,{{-1,-1},{1,1}},2};
    check(cache.publish({0,0},{b}) && cache.publish({1,0},{b}));
    b.height=4;
    check(!cache.publish({2,0},{b}) && cache.references(1)==2);
    check(cache.release({0,0}));
    std::promise<void> entered;
    std::future<bool> release;
    {
        auto guard=cache.read();
        release=std::async(std::launch::async,[&] {
            entered.set_value();
            return cache.release({1,0});
        });
        entered.get_future().wait();
        check(release.wait_for(10ms)==std::future_status::timeout);
        check(world.cast({-2,0},{4,0}).id==1);
    }
    check(release.get() && !world.cast({-2,0},{4,0}).id);
    for (int side:{8000,64000}) {
        std::vector<double> times;
        Generation config;
        if (side==64000) {
            config.side=64000;
            config.counts[0]={64,64}; config.counts[1]={224,224}; config.counts[2]={320,320};
            config.spacing.high=24000;
        }
        auto init=std::chrono::steady_clock::now();
        check(layout.generate(42,config));
        auto cold=std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-init).count();
        auto center=layout.cities.at(layout.starter).center;
        auto before=cache.stats();
        for(int repeat=0;repeat<2;repeat++) for(int index=0;index<side/64;index++) {
            int x=repeat ? side/64-index-1 : index;
            auto start=std::chrono::steady_clock::now();
            Vec lo{double(x*64-side/2),std::floor((center.z+side/2)/64)*64-side/2};
            if(!cache.touch({x,0})) {
                std::vector<Building> data;
                for(auto& lot:layout.buildings({lo,lo+Vec{64,64}}))
                    data.push_back({lot.id(),lot.rect,lot.height});
                check(cache.publish({x,0},data));
            }
            world.nearby(lo+Vec{32,32},10);
            cache.trim(32,24,65536);
            times.push_back(std::chrono::duration<double,std::micro>(std::chrono::steady_clock::now()-start).count());
        }
        auto stats=cache.stats();
        std::sort(times.begin(),times.end());
        std::cout<<side<<" m traversal p95/p99 us "<<times[times.size()*95/100]<<"/"
                 <<times[times.size()*99/100]<<", cold ms "<<cold<<", loads "<<stats.loads-before.loads<<", hits "<<stats.hits-before.hits
                 <<", evictions "<<stats.evictions-before.evictions<<", cells "<<stats.cells<<", peak payload "<<stats.peak<<"\n";
        check(stats.cells<=32);
        cache.trim(0,0,0);
        check(cache.stats().bytes==0);
    }
}
