#pragma once
#include "world.hpp"
#include <array>

namespace bot {
struct Range { int low, high; };
struct Generation {
    double side=8000, fringe=150, min_share=.05, max_share=.15;
    int attempts=8;
    Range spacing{1000,3000};
    Range counts[3]={{1,1},{3,4},{4,6}};
    Range diameters[3]={{800,1200},{400,700},{150,300}};
    int airport_x=6, airport_z=2, mine_x=3, mine_z=3;
    double width=10, clearance=2, primary_share=.45;
};
struct Lot {
    int city,x,z,kind,turn,damage;
    Box rect;
    Vec center,entrance;
    double height;
    Id id() const;
};
struct Site { int x,z,w,h; Lot building; };
struct City {
    int tier, parent;
    Vec center;
    double radius;
    std::vector<Site> sites;
};
struct Road { Vec a,b; double width; bool touches(Box) const; };
struct Layout {
    Generation cfg;
    Id seed;
    std::vector<City> cities;
    std::vector<Road> roads;
    int starter=-1;
    double share=0;
    bool generate(Id value, const Generation& settings={});
    bool lot(int city,int x,int z,Lot& result) const;
    std::vector<Lot> buildings(Box area) const;
    std::vector<Road> streets(int city) const;
    static double elevation(int x,int z,Id seed);
private:
    void reserve(int city,int kind,int w,int h);
};
}
