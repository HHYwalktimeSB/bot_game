#include "layout.hpp"
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/godot.hpp>
using namespace godot;

class WorldGenerator : public RefCounted {
    GDCLASS(WorldGenerator,RefCounted)
    bot::Layout layout;
    static Vector2 vec(bot::Vec p) { return Vector2(p.x,p.z); }
    static Dictionary building(const bot::Lot& b) {
        Dictionary d;
        d["id"]=Vector3i(b.city,b.x,b.z);
        d["kind_index"]=b.kind;
        d["origin"]=Vector3(b.center.x,0,b.center.z);
        d["entrance"]=Vector3(b.entrance.x,0,b.entrance.z);
        d["turns"]=b.turn;
        d["damage"]=b.damage;
        auto size=vec(b.rect.hi)-vec(b.rect.lo);
        d["footprint"]=Rect2(vec(b.rect.lo),size);
        d["size"]=b.turn%2?Vector3(size.y,b.height,size.x):Vector3(size.x,b.height,size.y);
        return d;
    }
public:
    Dictionary generate(int64_t seed, Dictionary config) {
        bot::Generation g;
        g.side=config["side"]; g.fringe=config["fringe"]; g.attempts=config["attempts"];
        Vector2 band=config["band"];
        g.min_share=band.x; g.max_share=band.y;
        Vector2i spacing=config["spacing"];
        g.spacing={spacing.x,spacing.y};
        Vector2i airport=config["airport"], mine=config["mine"];
        g.airport_x=airport.x; g.airport_z=airport.y; g.mine_x=mine.x; g.mine_z=mine.y;
        g.width=config["width"]; g.clearance=config["clearance"]; g.primary_share=config["share"];
        Array counts=config["counts"],diameters=config["diameters"];
        if (counts.size()!=3 || diameters.size()!=3) return {};
        for (int i=0;i<3;i++) {
            Vector2i n=counts[i], d=diameters[i];
            g.counts[i]={n.x,n.y}; g.diameters[i]={d.x,d.y};
        }
        if (!layout.generate(seed,g)) return {};
        Array cities,roads;
        Dictionary links,result;
        for (int i=0;i<int(layout.cities.size());i++) {
            auto& c=layout.cities[i];
            Dictionary city;
            city["tier"]=c.tier==0?"large":c.tier==1?"medium":"small";
            city["pos"]=vec(c.center);
            city["radius"]=c.radius;
            city["outer"]=c.radius+g.fringe;
            cities.append(city);
            if (c.parent>=0) {
                Vector2i edge(c.parent,i);
                auto& r=layout.roads[i-1];
                roads.append(edge);
                links[edge]=Array::make(vec(r.a),vec(r.b));
            }
        }
        result["side"]=g.side; result["area"]=layout.share; result["starter"]=layout.starter;
        result["cities"]=cities; result["roads"]=roads; result["links"]=links;
        return result;
    }
    Array sites(int i) const {
        Array output;
        if (i<0 || i>=int(layout.cities.size())) return output;
        for (auto& s:layout.cities[i].sites) {
            Dictionary site;
            site["lots"]=Rect2i(s.x,s.z,s.w,s.h);
            site["structure"]=building(s.building);
            output.append(site);
        }
        return output;
    }
    Array streets(int i) const {
        Array output;
        if (i>=0 && i<int(layout.cities.size()))
            for (auto& r:layout.streets(i)) output.append(Array::make(vec(r.a),vec(r.b)));
        return output;
    }
    Dictionary lot(int i,Vector2i cell) const {
        bot::Lot b;
        return layout.lot(i,cell.x,cell.y,b)?building(b):Dictionary{};
    }
    Array buildings(Rect2 rect) const {
        Array output;
        for (auto& b:layout.buildings({{rect.position.x,rect.position.y},{rect.get_end().x,rect.get_end().y}}))
            output.append(building(b));
        return output;
    }
    bool road_intersects(int i,Rect2 r) const {
        return i>=0 && i<int(layout.roads.size()) && layout.roads[i].touches(
            {{r.position.x,r.position.y},{r.get_end().x,r.get_end().y}});
    }
    static double elevation(int x,int z,int64_t seed) { return bot::Layout::elevation(x,z,seed); }
protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("generate","seed","config"),&WorldGenerator::generate);
        ClassDB::bind_method(D_METHOD("sites","city"),&WorldGenerator::sites);
        ClassDB::bind_method(D_METHOD("streets","city"),&WorldGenerator::streets);
        ClassDB::bind_method(D_METHOD("lot","city","cell"),&WorldGenerator::lot);
        ClassDB::bind_method(D_METHOD("buildings","rect"),&WorldGenerator::buildings);
        ClassDB::bind_method(D_METHOD("road_intersects","index","rect"),&WorldGenerator::road_intersects);
        ClassDB::bind_static_method("WorldGenerator",D_METHOD("elevation","x","z","seed"),&WorldGenerator::elevation);
    }
};
void register_generator() { GDREGISTER_CLASS(WorldGenerator); }
