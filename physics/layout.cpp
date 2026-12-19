#include "layout.hpp"
#include <algorithm>
#include <cmath>
#include <limits>

namespace bot {
namespace {
// v1 compatibility: Godot PCG32, Variant array hashes and single-precision positions.
struct Random {
    uint64_t state=0;
    uint32_t next() {
        auto s=state;
        state=s*6364136223846793005ULL+2885390081777926815ULL;
        uint32_t x=uint32_t(((s>>18)^s)>>27), n=uint32_t(s>>59);
        return (x>>n)|(x<<((-n)&31));
    }
    explicit Random(uint64_t seed) { next(); state+=seed; next(); }
    int range(int lo,int hi) {
        if (lo==hi) return lo;
        uint32_t n=hi-lo+1, x;
        do { x=next(); } while (x<(-n)%n);
        return lo+int(x%n);
    }
    float unit() {
        auto n=next();
        if (!n) return 0;
        int exponent=-32;
        while (!(n&0x80000000u)) { n<<=1; --exponent; }
        return std::ldexp(float(next()|0x80000001u),exponent);
    }
    float coord(float limit) { return unit()*(2*limit)-limit; }
};
uint32_t mix(uint32_t x,uint32_t h=0x7f07c65) {
    x*=0xcc9e2d51u;
    h^=((x<<15)|(x>>17))*0x1b873593u;
    return ((h<<13)|(h>>19))*5+0xe6546b64u;
}
uint32_t finish(uint32_t h) {
    h=(h^(h>>16))*0x85ebca6bu;
    h=(h^(h>>13))*0xc2b2ae35u;
    return h^(h>>16);
}
uint32_t number(uint64_t x) {
    x=(~x)+(x<<18); x=(x^(x>>31))*21; x=(x^(x>>11))*65;
    return uint32_t(x^(x>>22));
}
uint32_t key(Id seed,int city,uint32_t item) {
    return finish(mix(item,mix(number(city),mix(number(seed),mix(28)))));
}
Vec fp(Vec p) { return {float(p.x),float(p.z)}; }
Vec gate(const City& c,Vec target) {
    auto d=fp(target-c.center);
    float len=std::sqrt(float(d.x)*float(d.x)+float(d.z)*float(d.z));
    auto p=fp(fp(d*(1./len))*(c.radius-1));
    return fp(c.center+Vec{std::trunc(p.x/32)*32,std::trunc(p.z/32)*32});
}
bool intersects(Box a,Box b) {
    return a.lo.x<b.hi.x && a.hi.x>b.lo.x && a.lo.z<b.hi.z && a.hi.z>b.lo.z;
}
bool blocked(const Layout& l,Box box) {
    Vec pad{l.cfg.clearance,l.cfg.clearance};
    for (const auto& road:l.roads) if (road.touches({box.lo-pad,box.hi+pad})) return true;
    return false;
}
}
Id Lot::id() const {
    return (Id(1)<<60)|(Id(city)<<40)|(Id(x&0xfffff)<<20)|(z&0xfffff);
}
bool Road::touches(Box bnd) const {
    Vec axis=b-a;
    double len=std::hypot(axis.x,axis.z);
    if (!len) return false;
    Vec u=axis*(1/len), v{-u.z,u.x}, d=(a+b-bnd.lo-bnd.hi)*.5, size=(bnd.hi-bnd.lo)*.5;
    for (Vec n:{Vec{1,0},Vec{0,1},u,v}) {
        double radius=std::abs(n.x)*size.x+std::abs(n.z)*size.z+
            (len*std::abs(n.dot(u))+width*std::abs(n.dot(v)))*.5;
        if (std::abs(d.dot(n))>=radius) return false;
    }
    return true;
}

bool Layout::generate(Id value,const Generation& settings) {
    cfg=settings;
    seed=value;
    Random rng(seed);
    cities.clear(); roads.clear(); starter=-1;
    if (!(cfg.side>0 && cfg.width>0 && cfg.clearance>=0 && cfg.primary_share>=0 && cfg.primary_share<=1 &&
          cfg.airport_x>=2 && cfg.airport_z>=2 && cfg.mine_x>=2 && cfg.mine_z>=2)) return false;
    for (int attempt=0;attempt<cfg.attempts;attempt++) {
        cities.clear();
        double area=0;
        bool failed=false;
        for (int k=0;k<3 && !failed;k++) {
            auto count=cfg.counts[k], diam=cfg.diameters[k];
            if (count.low<0 || count.low>count.high || diam.low<=0 || diam.low>diam.high) return false;
            int n=rng.range(count.low,count.high);
            for (int i=0;i<n && !failed;i++) {
                double r=rng.range(diam.low,diam.high)*.5, outer=r+cfg.fringe;
                float limit=float(cfg.side*.5-outer);
                failed=true;
                for (int trial=0;trial<128;trial++) {
                    Vec p{rng.coord(limit),rng.coord(limit)};
                    double nearest=std::numeric_limits<double>::infinity();
                    int parent=-1;
                    for (int j=0;j<int(cities.size());j++) {
                        auto& c=cities[j];
                        auto d=fp(p-c.center);
                        double dist=std::sqrt(float(d.x)*float(d.x)+float(d.z)*float(d.z));
                        if (dist<std::max(double(cfg.spacing.low),outer+c.radius+cfg.fringe)) {
                            nearest=-1; break;
                        }
                        if (dist<nearest) { nearest=dist; parent=j; }
                    }
                    if (limit<0 || nearest<0 || (parent>=0 && nearest>cfg.spacing.high)) continue;
                    cities.push_back({k,parent,p,r,{}});
                    area+=3.141592653589793*outer*outer;
                    failed=false; break;
                }
            }
        }
        share=area/(cfg.side*cfg.side);
        if (failed || share<cfg.min_share || share>cfg.max_share) continue;
        for (int i=0;i<int(cities.size());i++) {
            auto& c=cities[i];
            if (c.tier==2 && (starter<0 || cities[starter].radius<c.radius)) starter=i;
            if (c.parent>=0) {
                auto& p=cities[c.parent];
                roads.push_back({gate(p,c.center),gate(c,p.center),cfg.width});
            }
        }
        for (int i=0;i<int(cities.size());i++) {
            int tier=cities[i].tier;
            if (tier==0) reserve(i,4,cfg.airport_x,cfg.airport_z);
            if (tier==0 || (tier==1 && ((seed+i)&1)==0)) reserve(i,5,cfg.mine_x,cfg.mine_z);
        }
        return starter>=0;
    }
    return false;
}
void Layout::reserve(int i,int kind,int w,int h) {
    auto& c=cities[i];
    // String hashes for airport and mine from the v1 Chinese type table.
    Random rng(key(seed,i,kind==4?6754297:6895966));
    int n=int(c.radius/32);
    std::vector<std::pair<int,int>> options;
    for (int x=-n;x<=n-w;x++) for (int z=-n;z<=n-h;z++) {
        if ((x<0 && x+w>0)||(z<0 && z+h>0)) continue;
        if (32*std::hypot(std::max(-x,x+w),std::max(-z,z+h))+6>c.radius) continue;
        bool used=false;
        for (auto& s:c.sites)
            used|=x<s.x+s.w && x+w>s.x && z<s.z+s.h && z+h>s.z;
        if (!used) options.emplace_back(x,z);
    }
    while (!options.empty()) {
        int index=rng.range(0,int(options.size())-1);
        auto [x,z]=options[index];
        options.erase(options.begin()+index);
        Vec lo=fp(c.center+Vec{x*32.,z*32.}), hi=fp(lo+Vec{w*32.,h*32.});
        if (blocked(*this,{lo,hi})) continue;
        Vec start=fp(fp(lo+Vec{5,5})+fp({4,(h*32-10)*.62}));
        Vec center=fp(start+Vec{18,8});
        c.sites.push_back({x,z,w,h,{i,x,z,kind,0,0,{start,fp(start+Vec{36,16})},center,{center.x,hi.z},9}});
        return;
    }
}
bool Layout::lot(int i,int x,int z,Lot& out) const {
    if (i<0 || i>=int(cities.size())) return false;
    auto& c=cities[i];
    for (auto& s:c.sites) if (x>=s.x && x<s.x+s.w && z>=s.z && z<s.z+s.h) return false;
    Vec center{x*32.+16,z*32.+16};
    if (std::hypot(std::abs(center.x)+16,std::abs(center.z)+16)>c.radius) return false;
    Random rng(key(seed,i,finish(mix(z,mix(x)))));
    int k=rng.unit()<cfg.primary_share ? int((seed+i)&3) : rng.range(0,3);
    int turn=rng.range(0,3), damage=rng.range(0,2);
    constexpr Vec fronts[]={{0,1},{1,0},{0,-1},{-1,0}};
    constexpr double widths[]={18,12,14,12}, depths[]={12,8,10,12}, heights[]={6,4,6,10};
    Vec front=fronts[turn], door=center+front*16;
    Vec origin=fp(c.center+door-front*(5+depths[k]*.5));
    Vec half{widths[k]*.5,depths[k]*.5};
    if (turn%2) std::swap(half.x,half.z);
    Vec lo=fp(origin-half);
    Box rect{lo,fp(lo+half*2)};
    if (blocked(*this,rect)) return false;
    out={i,x,z,k,turn,damage,rect,origin,fp(c.center+door),heights[k]};
    return true;
}
std::vector<Lot> Layout::buildings(Box area) const {
    std::vector<Lot> result;
    for (int i=0;i<int(cities.size());i++) {
        auto& c=cities[i];
        Vec r{c.radius,c.radius};
        if (!intersects({c.center-r,c.center+r},area)) continue;
        for (auto& s:c.sites) if (intersects(s.building.rect,area)) result.push_back(s.building);
        auto lo=(area.lo-c.center)*(1./32), hi=(area.hi-c.center)*(1./32);
        int n=int(c.radius/32);
        for(int x=std::max(-n,int(std::floor(lo.x)));x<=std::min(n,int(std::floor(hi.x)));x++)
            for(int z=std::max(-n,int(std::floor(lo.z)));z<=std::min(n,int(std::floor(hi.z)));z++) {
                Lot b;
                if (lot(i,x,z,b) && intersects(b.rect,area)) result.push_back(b);
            }
    }
    return result;
}
double Layout::elevation(int x,int z,Id seed) {
    if (x>=1 && x<=3) return -1;
    double d=std::max({0.,std::abs(z*4.)-8,std::abs(x*4.)-20});
    return std::min(.1*d,2.)*std::sin(x*.73+z*.51+double(seed));
}
}
namespace bot {
std::vector<Road> Layout::streets(int i) const {
    std::vector<Road> result;
    const auto& c=cities.at(i);
    int n=int(c.radius/32);
    for (int line=-n;line<=n;line++) {
        double d=line*32., len=std::sqrt(c.radius*c.radius-d*d);
        if (len<1) continue;
        for (bool vertical:{true,false}) {
            std::vector<std::pair<double,double>> runs{{-len,len}};
            for (auto& s:c.sites) {
                double other=(vertical?s.x:s.z)*32.;
                if (d<=other || d>=other+32*(vertical?s.w:s.h)) continue;
                double lo=32*(vertical?s.z:s.x),hi=lo+32*(vertical?s.h:s.w);
                std::vector<std::pair<double,double>> next;
                for (auto [a,b]:runs) {
                    if (a<lo) next.emplace_back(a,std::min(b,lo));
                    if (b>hi) next.emplace_back(std::max(a,hi),b);
                }
                runs=std::move(next);
            }
            auto point=[&](double v){ return fp(c.center+fp(vertical?Vec{d,v}:Vec{v,d})); };
            for (auto [a,b]:runs) result.push_back({point(a),point(b),6});
        }
    }
    return result;
}
}
