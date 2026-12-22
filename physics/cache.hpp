#pragma once
#include "world.hpp"
#include <algorithm>
#include <limits>
#include <mutex>
#include <shared_mutex>

namespace bot {
using Cell=std::pair<int,int>;
using CellRange=std::pair<Cell,Cell>; // Inclusive lower and upper cells.
struct Building { Id id; Box rect; double height; double bottom=0; };
class GeometryCache {
    struct Entry {
        std::vector<Id> ids;
        uint64_t last;
        bool pinned=false;
    };
    struct Shared { Building value; size_t refs=0; };
    World& world;
    mutable std::shared_mutex mutex;
    std::map<Cell,Entry> cells;
    std::map<Id,Shared> objects;
    // Spatial coverage only. Entries can be edited or evicted independently.
    std::vector<CellRange> coverage;
    std::vector<Cell> required;
    // Only a successful tick promotes its coverage to a retention priority.
    std::set<Cell> working;
    struct Recent { uint64_t tick; bool frequent; };
    std::map<Cell,Recent> recent;
    uint64_t steps=0;
    bool pendingCoverage=false;
    size_t requests=0;
    uint64_t clock=0;
    size_t bytes=0, peak=0, hits=0, loads=0, evictions=0;
    bool drop(Cell key,bool invalidate);
public:
    explicit GeometryCache(World& w):world(w){}
    using Read=std::shared_lock<std::shared_mutex>;
    Read read() const { return Read(mutex); }
    auto write() { return std::unique_lock<std::shared_mutex>(mutex); }
    bool touch(Cell key);
    struct Batch {
        std::vector<Cell> cold_path;
        size_t requests, unique;
        bool reused;
    };
    Batch prepare(std::vector<CellRange> ranges);
    struct Edit { Building value; std::vector<Cell> before,after; };
    bool edit(const std::vector<Edit>& edits);
    bool publish(Cell key,const std::vector<Building>& data,
                 size_t limit=std::numeric_limits<size_t>::max());
    std::vector<Cell> missing(const std::vector<CellRange>& ahead,size_t count,size_t budget) const;
    bool release(Cell key,bool invalidate=false);
    void protect(const std::set<Cell>& keys);
    void trim(size_t high,size_t low,size_t budget,bool adaptive=false,bool commit=false);
    struct Stats { size_t cells,objects,bytes,peak,hits,loads,evictions,pinned; };
    Stats stats() const;
    size_t references(Id id) const;
    std::vector<Cell> keys() const;
    std::vector<Building> buildings() const;
};
}
