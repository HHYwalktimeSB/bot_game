#include "cache.hpp"
#include <cmath>
#include <stdexcept>
#include <tuple>

namespace bot {
bool GeometryCache::touch(Cell key) {
    auto lock=write();
    auto i=cells.find(key);
    if (i==cells.end()) return false;
    i->second.last=++clock;
    ++hits;
    return true;
}
GeometryCache::Batch GeometryCache::prepare(std::vector<CellRange> ranges) {
    auto lock=write();
    const bool reused=ranges==coverage;
    if (!reused) {
        required.clear();
        requests=0;
        std::set<Cell> seen;
        // Keep the last touch of each key, so LRU order matches the old
        // ID-ordered scans, including the player's final neighborhood.
        for (auto it=ranges.rbegin(); it!=ranges.rend(); ++it) {
            const auto& [lo,hi]=*it;
            for (int x=hi.first; x>=lo.first; --x)
                for (int z=hi.second; z>=lo.second; --z) {
                    ++requests;
                    if (seen.emplace(x,z).second) required.emplace_back(x,z);
                }
        }
        std::reverse(required.begin(),required.end());
        coverage=std::move(ranges);
        pendingCoverage=true;
    }
    // Never cache a successful residency check. On a miss the main thread
    // touches and publishes in the same order, after we release this lock.
    for (auto key:required)
        if (!cells.count(key)) return {required,requests,required.size(),reused};
    for (auto key:required) cells.at(key).last=++clock;
    hits+=required.size();
    return {{},requests,required.size(),reused};
}
std::vector<Cell> GeometryCache::missing(const std::vector<CellRange>& ahead,size_t count,size_t budget) const {
    auto lock=read();
    std::vector<Cell> result;
    if (!count || bytes>=budget || budget-bytes<sizeof(Entry)) return result;
    std::set<Cell> seen;
    for (const auto& [lo,hi]:ahead)
        for (int x=lo.first;x<=hi.first;++x)
            for (int z=lo.second;z<=hi.second;++z) {
                Cell key{x,z};
                auto it=recent.find(key);
                if (it!=recent.end() && it->second.frequent && steps-it->second.tick<32) continue;
                if (!cells.count(key) && !working.count(key) && seen.insert(key).second) {
                    result.push_back(key);
                    if (result.size()==count) return result;
                }
            }
    return result;
}
bool GeometryCache::edit(const std::vector<Edit>& edits) {
    auto lock=write();
    // Validate the complete revision before changing any shared wall. Only
    // loaded pieces hold references; a future load reads the durable overlay.
    std::map<Cell,std::map<Id,bool>> delta;
    std::set<Id> ids;
    for (const auto& e:edits) {
        const auto& b=e.value;
        if (b.id<=0 || !ids.insert(b.id).second) return false;
        if (!e.after.empty() && (!(b.height>0) || !std::isfinite(b.bottom) || !std::isfinite(b.bottom+b.height) || !(b.bottom+b.height>b.bottom) ||
            !(b.rect.lo.x<b.rect.hi.x && b.rect.lo.z<b.rect.hi.z))) return false;
        if (!objects.count(b.id) && world.occupied(b.id)) return false;
        for (auto key:e.before) delta[key][b.id]=false;
        for (auto key:e.after) delta[key][b.id]=true;
    }
    std::map<Id,size_t> oldRefs,newRefs;
    for (const auto& [key,changes]:delta) {
        auto cell=cells.find(key);
        if (cell==cells.end()) continue;
        const auto& list=cell->second.ids;
        for (auto [id,keep]:changes) {
            if (std::binary_search(list.begin(),list.end(),id)) ++oldRefs[id];
            if (keep) ++newRefs[id];
        }
    }
    for (Id id:ids) {
        auto it=objects.find(id);
        if (oldRefs[id]!=(it==objects.end()?0:it->second.refs)) return false;
    }
    for (const auto& e:edits) {
        const auto& b=e.value;
        auto it=objects.find(b.id);
        const size_t refs=newRefs[b.id];
        if (it!=objects.end()) {
            const auto& old=it->second.value;
            if (refs && old.bottom==b.bottom && old.height==b.height && old.rect.lo.x==b.rect.lo.x &&
                old.rect.lo.z==b.rect.lo.z && old.rect.hi.x==b.rect.hi.x && old.rect.hi.z==b.rect.hi.z) {
                it->second.refs=refs;
                continue;
            }
            world.remove_wall(b.id);
            objects.erase(it);
            bytes-=sizeof(Shared);
        }
        if (refs) {
            world.wall(b.id,b.rect,{b.bottom,b.bottom+b.height});
            objects.emplace(b.id,Shared{b,refs});
            bytes+=sizeof(Shared);
        }
    }
    for (const auto& [key,changes]:delta) {
        auto last=recent.find(key);
        const bool frequent=last!=recent.end() && steps-last->second.tick<32;
        recent[key]={steps,frequent};
        auto cell=cells.find(key);
        if (cell==cells.end()) continue;
        auto& list=cell->second.ids;
        for (auto [id,keep]:changes) {
            auto pos=std::lower_bound(list.begin(),list.end(),id);
            bool present=pos!=list.end() && *pos==id;
            if (keep && !present) { list.insert(pos,id); bytes+=sizeof(Id); }
            if (!keep && present) { list.erase(pos); bytes-=sizeof(Id); }
        }
    }
    peak=std::max(peak,bytes);
    return true;
}
bool GeometryCache::publish(Cell key,const std::vector<Building>& data,size_t limit) {
    auto lock=write();
    if (cells.count(key)) return false;
    std::set<Id> ids;
    size_t cost=sizeof(Entry);
    for (auto& b:data) {
        auto r=b.rect;
        if (b.id<=0 || !(b.height>0) || !std::isfinite(b.bottom) || !std::isfinite(b.bottom+b.height) || !(b.bottom+b.height>b.bottom) ||
            !(r.lo.x<r.hi.x && r.lo.z<r.hi.z) || !ids.insert(b.id).second) return false;
        auto i=objects.find(b.id);
        cost+=sizeof(Id)+(i==objects.end() ? sizeof(Shared) : 0);
        if (i==objects.end()) continue;
        const auto& old=i->second.value;
        if (old.bottom!=b.bottom || old.height!=b.height || old.rect.lo.x!=r.lo.x || old.rect.lo.z!=r.lo.z ||
            old.rect.hi.x!=r.hi.x || old.rect.hi.z!=r.hi.z) return false;
    }
    // Speculative loads must fit before any world geometry is mutated.
    if (bytes>limit || cost>limit-bytes) return false;
    std::vector<Id> added;
    try {
        for (auto& b:data) if (!objects.count(b.id)) {
            world.wall(b.id,b.rect,{b.bottom,b.bottom+b.height});
            added.push_back(b.id);
        }
    } catch (const std::invalid_argument&) {
        for (auto id:added) world.remove_wall(id);
        return false;
    }
    for (auto& b:data) ++objects.try_emplace(b.id,Shared{b}).first->second.refs;
    cells.emplace(key,Entry{{ids.begin(),ids.end()},++clock});
    bytes+=cost;
    peak=std::max(peak,bytes);
    ++loads;
    return true;
}
bool GeometryCache::drop(Cell key,bool invalidate) {
    auto i=cells.find(key);
    if (i==cells.end() || (i->second.pinned && !invalidate)) return false;
    for (auto id:i->second.ids) {
        if (--objects.at(id).refs==0) {
            world.remove_wall(id);
            objects.erase(id);
            bytes-=sizeof(Shared);
        }
    }
    bytes-=sizeof(Entry)+i->second.ids.size()*sizeof(Id);
    cells.erase(i);
    ++evictions;
    return true;
}
bool GeometryCache::release(Cell key,bool invalidate) {
    auto lock=write();
    return drop(key,invalidate);
}
void GeometryCache::protect(const std::set<Cell>& keys) {
    auto lock=write();
    for (auto& [k,e]:cells) e.pinned=keys.count(k)!=0;
}
void GeometryCache::trim(size_t high,size_t low,size_t budget,bool adaptive,bool commit) {
    auto lock=write();
    if (commit && ++steps%32==0) {
        for (auto it=recent.begin();it!=recent.end();)
            if (steps-it->second.tick>=32) it=recent.erase(it);
            else ++it;
    }
    if (commit && pendingCoverage) {
        working.clear();
        working.insert(required.begin(),required.end());
        pendingCoverage=false;
    }
    low=std::min(low,high);
    if (adaptive && !working.empty()) {
        const size_t margin=std::min<size_t>(32,high/4);
        high=std::max(high,working.size()+margin);
        low=std::max(low,working.size()+margin/2);
    }
    if (cells.size()<=high && bytes<=budget) return;
    std::vector<std::tuple<bool,uint64_t,Cell>> order;
    for (auto& [k,e]:cells) if (!e.pinned) order.emplace_back(adaptive && working.count(k),e.last,k);
    std::sort(order.begin(),order.end());
    for (auto& [needed,t,k]:order) {
        // Sacrifice working cells only under byte pressure. Hard player
        // pins retain their pre-existing semantics even at zero budget.
        if (needed && bytes<=budget) break;
        if (cells.size()<=low && bytes<=budget-budget/4) break;
        drop(k,false);
    }
}
GeometryCache::Stats GeometryCache::stats() const {
    auto lock=read();
    size_t pinned=0;
    for (auto& [k,e]:cells) pinned+=e.pinned;
    return {cells.size(),objects.size(),bytes,peak,hits,loads,evictions,pinned};
}
size_t GeometryCache::references(Id id) const {
    auto lock=read();
    auto i=objects.find(id);
    return i==objects.end()?0:i->second.refs;
}
std::vector<Cell> GeometryCache::keys() const {
    auto lock=read();
    std::vector<Cell> result;
    for (auto& [key,e]:cells) result.push_back(key);
    return result;
}
std::vector<Building> GeometryCache::buildings() const {
    auto lock=read();
    std::vector<Building> result;
    for (auto& [id,e]:objects) result.push_back(e.value);
    return result;
}
}
